// One request editor's local JSON field counts. Keep the initial document
// as a baseline, debounce edits, and commit only complete comparisons.
// No widget, controller or focus dependency survives a tab closing.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:getman/features/tabs/domain/logic/json_field_extractor.dart';
import 'package:getman/features/tabs/presentation/bloc/body_field_dictionary_cubit.dart';

class BodyFieldLearning {
  new(this._dictionary, String initial) {
    if (initial.length > _maxLength) return;
    if (initial.length <= _directLength) {
      _observed = extractJsonFieldCounts(initial);
    } else {
      // Merely opening or reading a large document needs no dictionary work.
      _initial = initial;
    }
  }

  static const int _maxLength = 1024 * 1024;
  static const int _directLength = 64 * 1024;

  final BodyFieldDictionaryCubit _dictionary;
  FutureOr<Map<String, int>> _observed = <String, int>{};
  String? _initial;
  String? _pending;
  Timer? _timer;
  int _revision = 0;
  bool _running = false;
  bool _cancelled = false;

  bool _current([int? revision]) =>
      !_cancelled &&
      !_dictionary.isClosed &&
      (revision == null || revision == _revision);

  void edit(String text) {
    if (!_current()) return;
    _revision++;
    _timer?.cancel();
    _pending = text.length > _maxLength ? null : text;
    if (_pending == null) return;
    // All later edits share this baseline, even if they arrive while it is
    // still being counted. Keep at most one newer snapshot during the wait.
    if (_initial case final initial?) {
      _initial = null;
      _observed = _count(initial);
    }
    _timer = Timer(const Duration(milliseconds: 200), flush);
  }

  /// A replacement controller or mode owns a different initial snapshot.
  void cancel() {
    _cancelled = true;
    _pending = null;
    _timer?.cancel();
  }

  /// Closing an editor should finish the latest edit exactly once. Changing
  /// tabs can hide the editor without closing it, so do not depend on tickers.
  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_running || _pending == null || !_current()) return;
    unawaited(_drain());
  }

  Future<void> _drain() async {
    _running = true;
    try {
      final seed = _observed;
      var previous = seed is Map<String, int> ? seed : await seed;
      _observed = previous;
      while (_current() && _timer == null && _pending != null) {
        final revision = _revision;
        final scan = _count(_pending!, revision);
        _pending = null;
        final next = scan is Map<String, int> ? scan : await scan;
        if (!_current(revision)) continue;

        // A body containing many distinct keys can also make the comparison
        // expensive. Do not update the session baseline partway through it.
        final changes = JsonFieldChanges(previous, next);
        final entries = previous.length + next.length;
        if (entries > 4096) {
          await _inFrames(changes.advance, 512, revision);
          if (!_current(revision)) continue;
        } else {
          changes.advance(entries + 1);
        }
        previous = changes.counts;
        _observed = previous;
        if (changes.additions.isNotEmpty) {
          // The repository serializes writes. Waiting for a slow receipt
          // here could coalesce two already-debounced edits into one.
          unawaited(_dictionary.recordUsage(changes.additions));
        }
      }
    } finally {
      _running = false;
    }
  }

  FutureOr<Map<String, int>> _count(String text, [int? revision]) {
    if (text.length <= _directLength) return extractJsonFieldCounts(text);
    if (!kIsWeb) return compute(extractJsonFieldCounts, text);
    return _countInFrames(text, revision);
  }

  Future<Map<String, int>> _countInFrames(String text, int? revision) async {
    final scan = JsonFieldScan(text);
    await _inFrames(scan.advance, 4096, revision);
    return scan.counts;
  }

  Future<void> _inFrames(
    bool Function(int) advance,
    int units,
    int? revision,
  ) async {
    const budget = Duration(milliseconds: 2);
    final binding = WidgetsBinding.instance;
    while (_current(revision)) {
      binding.ensureVisualUpdate();
      await binding.endOfFrame;
      if (!_current(revision)) return;
      final watch = Stopwatch()..start();
      for (var step = 0; step < 32; step++) {
        if (advance(units)) return;
        if (watch.elapsedMicroseconds >= budget.inMicroseconds) break;
      }
    }
  }
}
