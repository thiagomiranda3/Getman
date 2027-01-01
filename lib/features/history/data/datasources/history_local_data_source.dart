// History writes: appends happen via SendRequestUseCase; since D3 the UI can
// also delete one entry, clear all, and restore deleted snapshots (undo,
// signature-duplicates skipped). Dedup is by request signature
// (HttpRequestConfig's method+url+body plus
// bodyType/graphqlVariables/bodyFilePath/formFields and scripts). Header
// differences alone do not create a second signature. addToHistory uses a
// hash-to-keys index, rebuilt on length drift, to avoid scanning the box.
// Trim follows send time after Undo, including after restart.
// watch() exposes Box.watch(). All mutations share
// one failure-resilient queue: dedup/delete/add/trim and undo cannot interleave.

import 'package:collection/collection.dart';
import 'package:getman/core/error/exceptions.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/features/history/data/models/request_config_model.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';

abstract class HistoryLocalDataSource {
  Future<List<HttpRequestConfig>> getHistory();
  Future<void> addToHistory(HttpRequestConfig config, int limit);

  /// Deletes the record whose model `id` equals [id]. No-op if absent.
  ///
  /// `id` is unique across the box: every stored row is minted a fresh id
  /// at write time by `HistoryRepositoryImpl.addToHistory` (never the
  /// source entity's id — a resent tab would otherwise share its id across
  /// every row), so at most one record can ever match. restoreToHistory is
  /// the one path that reinstates a caller-supplied id verbatim (an UNDO
  /// must reinsert the exact deleted record).
  Future<void> deleteFromHistory(String id);

  /// A null scope clears every record, including unwatched rows.
  Future<void> clearHistory({Set<String>? ids});

  /// Re-inserts previously deleted records (an UNDO). Any config whose
  /// request signature already exists in the box is skipped — the live
  /// entry is newer than the undo snapshot.
  Future<void> restoreToHistory(List<HttpRequestConfig> configs);

  Stream<void> watch();
}

class HistoryLocalDataSourceImpl implements HistoryLocalDataSource {
  Box<HttpRequestConfig> _box() =>
      Hive.box<HttpRequestConfig>(HiveBoxes.history);

  Future<void> _writeTail = Future<void>.value();

  /// Serialize whole read/modify/write operations, not individual Hive calls.
  /// The returned future still reports a failure to its caller; the queue
  /// recovers and invalidates its index so subsequent writes remain usable.
  Future<void> _serializeWrite(Future<void> Function() write) {
    final result = _writeTail.then((_) => write());
    _writeTail = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        _invalidateIndex();
      },
    );
    return result;
  }

  // Signature index: HttpRequestConfig.hashCode (the full request signature —
  // method/url/body plus bodyType/graphqlVariables/bodyFilePath/formFields) →
  // list of box keys with that hash. Built lazily on first addToHistory call;
  // rebuilt if box length drifts (e.g. external deletes or box replacements
  // between sessions).
  Map<int, List<dynamic>>? _signatureIndex;
  int _indexedKeyCount = 0;

  // Undo can append older sends. Replacing an earlier result in place
  // can also move it to the end of the list. Keep a separate order only
  // when insertion order is insufficient. Reconstruct it on
  // reopen, using the same stable ordering as the history list.
  Set<dynamic>? _trimOrder;

  void _invalidateIndex() {
    _signatureIndex = null;
    _trimOrder = null;
    _indexedKeyCount = 0;
  }

  static int _compare(DateTime? a, DateTime? b) {
    if (a == null) return b == null ? 0 : -1;
    if (b == null) return 1;
    return a.compareTo(b);
  }

  void _buildIndex(Box<HttpRequestConfig> box) {
    _signatureIndex = {};
    _indexedKeyCount = 0;
    final entries = box.toMap().entries;
    DateTime? previous;
    var sort = false;
    for (final entry in entries) {
      final hash = entry.value.hashCode;
      (_signatureIndex![hash] ??= []).add(entry.key);
      _indexedKeyCount++;
      if (_compare(previous, entry.value.sentAt) > 0) sort = true;
      previous = entry.value.sentAt;
    }
    _trimOrder = null;
    if (sort) {
      final ordered = entries.toList();
      mergeSort(
        ordered,
        compare: (a, b) => _compare(a.value.sentAt, b.value.sentAt),
      );
      _trimOrder = {for (final entry in ordered) entry.key};
    }
  }

  void _ensureIndex(Box<HttpRequestConfig> box) {
    if (_signatureIndex == null) {
      _buildIndex(box);
      return;
    }
    // Defensive resync: if something mutated the box outside our tracking,
    // rebuild.
    if (_indexedKeyCount != box.length) {
      _buildIndex(box);
    }
  }

  void _indexRemoveKey(int hash, dynamic key) {
    final keys = _signatureIndex?[hash];
    if (keys == null) return;
    keys.remove(key);
    _trimOrder?.remove(key);
    if (keys.isEmpty) _signatureIndex!.remove(hash);
    _indexedKeyCount--;
  }

  void _indexAddKey(int hash, dynamic key) {
    (_signatureIndex![hash] ??= []).add(key);
    _trimOrder?.add(key);
    _indexedKeyCount++;
  }

  @override
  Future<List<HttpRequestConfig>> getHistory() async {
    try {
      await _writeTail;
      final box = _box();
      final order = _trimOrder;
      if (order == null) return box.values.toList();
      if (order.length == box.length) {
        final rows = [for (final key in order) ?box.get(key)];
        if (rows.length == box.length) return rows;
      }
      // A box replaced outside this queue can have the same size and new
      // keys. Never hide those entries behind an obsolete ordering index.
      _invalidateIndex();
      return box.values.toList();
    } catch (e) {
      throw PersistenceException('Failed to read history', cause: e);
    }
  }

  @override
  Future<void> addToHistory(HttpRequestConfig config, int limit) =>
      _serializeWrite(() async {
        try {
          final box = _box();
          _ensureIndex(box);

          // An in-place replacement is a single Hive write. A failed
          // serialization must leave the previous result recoverable.
          final candidates = _signatureIndex![config.hashCode];
          final duplicate = candidates?.firstWhereOrNull(
            (key) => box.get(key) == config,
          );
          if (duplicate == null) {
            final newKey = await box.add(config);
            _indexAddKey(config.hashCode, newKey);
          } else {
            await box.put(duplicate, config);
            (_trimOrder ??= box.keys.toSet())
              ..remove(duplicate)
              ..add(duplicate);
          }

          if (box.length > limit) {
            final oldest = _trimOrder ?? box.keys;
            final keys = oldest.take(box.length - limit).toList();
            for (final key in keys) {
              final item = box.get(key);
              if (item != null) _indexRemoveKey(item.hashCode, key);
            }
            await box.deleteAll(keys);
          }
        } catch (e) {
          throw PersistenceException('Failed to add to history', cause: e);
        }
      });

  @override
  Future<void> deleteFromHistory(String id) => _serializeWrite(() async {
    try {
      final box = _box();
      for (final entry in box.toMap().entries) {
        if (entry.value.id == id) {
          // Keep the lazily-built signature index consistent; if it hasn't
          // been built yet there is nothing to maintain (it rebuilds from
          // the box on first use).
          if (_signatureIndex != null) {
            _indexRemoveKey(entry.value.hashCode, entry.key);
          }
          await box.delete(entry.key);
          return;
        }
      }
    } catch (e) {
      throw PersistenceException('Failed to delete history entry', cause: e);
    }
  });

  @override
  Future<void> clearHistory({Set<String>? ids}) => _serializeWrite(() async {
    try {
      final box = _box();
      if (ids == null) {
        await box.clear();
      } else {
        final keys = [
          for (final entry in box.toMap().entries)
            if (ids.contains(entry.value.id)) entry.key,
        ];
        if (keys.isEmpty) return;
        await box.deleteAll(keys);
      }
      _invalidateIndex();
    } catch (e) {
      throw PersistenceException('Failed to clear history', cause: e);
    }
  });

  @override
  Future<void> restoreToHistory(List<HttpRequestConfig> configs) =>
      _serializeWrite(() async {
        try {
          final box = _box();
          _ensureIndex(box);
          final missing = <HttpRequestConfig>{};
          for (final config in configs) {
            // Signature-duplicate guard (same hash-then-equality pattern as
            // addToHistory's dedup): if the user re-sent the request after
            // deleting it, UNDO must not create a second copy.
            final candidates = _signatureIndex![config.hashCode] ?? const [];
            final duplicate = candidates.any((key) {
              final existing = box.get(key);
              return existing != null && existing == config;
            });
            if (!duplicate) missing.add(config);
          }
          if (missing.isEmpty) return;
          await box.addAll(missing);
          _invalidateIndex();
        } catch (e) {
          throw PersistenceException(
            'Failed to restore history entries',
            cause: e,
          );
        }
      });

  @override
  Stream<void> watch() => _box().watch().map((_) {});
}
