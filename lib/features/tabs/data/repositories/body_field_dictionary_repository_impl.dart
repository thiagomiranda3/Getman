// Hive primitive-int persistence for locally learned JSON field names.
// No adapter/typeId: each key is a name and its value is the usage count.
// Writes serialize across editors, retain the 2,000 most-used names (lexical
// ties), reject empty/over-255-UTF-8-byte names and cap counts at one billion.
// Rank a paste in bounded batches, yielding on web. Only changed records are
// written or evicted, after ranking completes and within the same operation.
// Failed writes leave the last successful snapshot available and do not poison
// the queue; request values are never accepted or persisted by this API.
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/tabs/domain/entities/body_field_entry.dart';
import 'package:getman/features/tabs/domain/logic/body_field_dictionary_limits.dart';
import 'package:getman/features/tabs/domain/repositories/body_field_dictionary_repository.dart';
import 'package:hive_ce/hive.dart';

class BodyFieldDictionaryRepositoryImpl
    implements BodyFieldDictionaryRepository {
  new(this._box) {
    final stored = _box.toMap();
    final entries = [
      for (final entry in stored.entries)
        if (entry.key is String &&
            isLearnableBodyFieldName(entry.key as String) &&
            entry.value > 0)
          BodyFieldEntry(
            name: entry.key as String,
            usageCount: entry.value.clamp(1, _maxCount),
          ),
    ];
    _rank(entries);
    _entries = List.unmodifiable(entries.take(_maxEntries));
    _counts = {for (final entry in _entries) entry.name: entry.usageCount};
    // A previous session may have closed between writing and evicting.
    // Reconcile on the next update, even when every new name is discarded.
    _needsReconciliation =
        stored.length != _counts.length ||
        stored.values.any((count) => count > _maxCount);
  }

  static const _maxEntries = 2000;
  static const _maxCount = 1000000000;

  final Box<int> _box;
  late Map<String, int> _counts;
  late List<BodyFieldEntry> _entries;
  late bool _needsReconciliation;
  Future<void> _pending = Future.value();

  @override
  List<BodyFieldEntry> get entries => _entries;

  @override
  Future<void> recordUsage(Map<String, int> increments) {
    final snapshot = Map<String, int>.of(increments);
    final operation = _pending.then((_) => _record(snapshot));
    // Attach recovery immediately, while returning the original failure to
    // its caller. Subsequent edits must still be able to save after an error.
    _pending = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
    return operation;
  }

  Future<void> _record(Map<String, int> increments) async {
    var ranked = await _merge(increments);
    if (ranked == null) {
      if (!_needsReconciliation) return;
      ranked = _entries;
    }
    final retained = {for (final entry in ranked) entry.name: entry.usageCount};
    try {
      // Compare against durable values. A previous delete may have failed
      // after the matching put succeeded, leaving the box ahead of memory.
      final stored = _box.toMap();
      final updates = {
        for (final entry in retained.entries)
          if (stored[entry.key] != entry.value) entry.key: entry.value,
      };
      final removed = stored.keys
          .where((key) => !retained.containsKey(key))
          .toList();
      if (kIsWeb && updates.length >= _maxEntries ~/ 2) {
        await Future<void>.delayed(Duration.zero);
      }
      if (updates.isNotEmpty) await _box.putAll(updates);
      if (removed.isNotEmpty) await _box.deleteAll(removed);
      _counts = retained;
      _entries = ranked;
      _needsReconciliation = false;
    } on Object catch (error) {
      _needsReconciliation = true;
      throw PersistenceFailure('Could not save JSON field dictionary: $error');
    }
  }

  // Apply existing counts first, even when their increments come last in a
  // large paste. Otherwise an early eviction could lose their prior counts.
  Future<List<BodyFieldEntry>?> _merge(Map<String, int> increments) async {
    final split = kIsWeb && increments.length > _maxEntries;
    if (split) await Future<void>.delayed(Duration.zero);
    final watch = split ? (Stopwatch()..start()) : null;
    var best = <BodyFieldEntry>[];
    var changed = false;
    for (final entry in _entries) {
      final amount = (increments[entry.name] ?? 0).clamp(0, _maxCount);
      final count = (entry.usageCount + amount).clamp(1, _maxCount);
      if (count == entry.usageCount) {
        best.add(entry);
      } else {
        changed = true;
        best.add(entry.copyWith(usageCount: count));
      }
    }

    if (changed) _rank(best);
    var batch = <BodyFieldEntry>[];
    // Native ranking runs on the storage isolate. In the browser return to
    // the event loop between slices, still inside this one queued operation.
    var visited = 0;
    for (final entry in increments.entries) {
      if (watch != null &&
          ++visited % 256 == 0 &&
          (watch.elapsedMicroseconds >= 3000 || visited == 8192)) {
        await Future<void>.delayed(Duration.zero);
        watch.reset();
        visited = 0;
      }
      if (entry.value <= 0 || _counts.containsKey(entry.key)) continue;
      final candidate = BodyFieldEntry(
        name: entry.key,
        usageCount: entry.value.clamp(1, _maxCount),
      );
      if (best.length == _maxEntries && _bestFirst(candidate, best.last) >= 0) {
        continue;
      }
      if (!isLearnableBodyFieldName(entry.key)) continue;
      batch.add(candidate);
      changed = true;
      if (batch.length == _maxEntries) {
        best = _survivors(best, batch);
        batch = [];
      }
    }
    if (!changed) return null;
    return List.unmodifiable(_survivors(best, batch));
  }

  // Only the next batch needs sorting. Merge with the already ranked list
  // until the dictionary is full. Later batches can only raise the cutoff.
  static List<BodyFieldEntry> _survivors(
    List<BodyFieldEntry> best,
    List<BodyFieldEntry> batch,
  ) {
    if (batch.isEmpty) return best;
    _rank(batch);
    if (best.isEmpty ||
        (batch.length == _maxEntries &&
            _bestFirst(batch.last, best.first) < 0)) {
      return batch;
    }
    var i = 0;
    var j = 0;
    final merged = <BodyFieldEntry>[];
    while (merged.length < _maxEntries &&
        (i < best.length || j < batch.length)) {
      if (i == best.length ||
          j < batch.length && _bestFirst(batch[j], best[i]) < 0) {
        merged.add(batch[j++]);
      } else {
        merged.add(best[i++]);
      }
    }
    return merged;
  }

  static int _bestFirst(BodyFieldEntry a, BodyFieldEntry b) {
    final frequency = b.usageCount.compareTo(a.usageCount);
    return frequency != 0 ? frequency : a.name.compareTo(b.name);
  }

  static void _rank(List<BodyFieldEntry> entries) {
    // Exported objects often already have keys in lexical order. Equal
    // counts make those batches ordered in one direction or the other.
    if (entries.isSorted(_bestFirst)) return;
    if (entries.isSorted((a, b) => _bestFirst(b, a))) {
      entries.reverseRange(0, entries.length);
    } else {
      entries.sort(_bestFirst);
    }
  }
}
