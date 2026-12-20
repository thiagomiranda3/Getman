// Paired timings for the existing Dart path and desktop Rust including FFI,
// worker startup, transfer and controller data preparation. No network or UI.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:getman/core/processing/engine.dart';
import 'package:getman/core/utils/fuzzy_matcher.dart';
import 'package:getman/core/utils/json_utils.dart';
import 'package:getman/core/utils/large_response_text.dart';
import 'package:getman/core/utils/line_diff.dart';
import 'package:getman/core/utils/plain_text_find.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart';
import 'package:re_editor/re_editor.dart';

String _pretty(String input) => JsonUtils.formatChecked(input);
List<int> _rank(List<String> labels) => FuzzyMatcher.filter(
  'req',
  Iterable<int>.generate(labels.length),
  (i) => labels[i],
);
List<DiffLine> _diff((String, String) input) =>
    LineDiff.diffText(input.$1, input.$2);
Future<List<DiffLine>> _nativeDiff((String, String) input) =>
    LineDiff.compare(input.$1, input.$2);

Future<Map<String, List<int>>> measureDocuments() async {
  final json = jsonEncode([
    for (var i = 0; i < 40000; i++)
      {'id': i, 'user': 'User $i', 'active': true},
  ]);
  final pretty = await compute(_pretty, json);
  final labels = [for (var i = 0; i < 50000; i++) 'Request $i'];
  final changes = ('alpha\n' * 900, 'beta\n' * 900);
  final samples = <String, List<int>>{};
  Future<void> pair(
    String name,
    Future<Object?> Function() dart,
    Future<Object?> Function() rust,
    int round,
  ) async {
    Future<Object?> run(String impl, Future<Object?> Function() work) async {
      final clock = Stopwatch()..start();
      final result = await work();
      clock.stop();
      (samples['${name}_${impl}_us'] ??= []).add(clock.elapsedMicroseconds);
      return result;
    }

    final first = round.isEven
        ? await run('dart', dart)
        : await run('core', rust);
    final second = round.isEven
        ? await run('core', rust)
        : await run('dart', dart);
    if (first == null || second == null || !_equal(first, second)) {
      throw StateError(name);
    }
  }

  for (var i = 0; i < 9; i++) {
    await pair(
      'json',
      () => compute(_pretty, json),
      () => processDocument<String>(DocumentTask.pretty, json),
      i,
    );
    await pair(
      'lines',
      () => pretty.codeLinesAsync,
      () => indexCodeLines(pretty),
      i,
    );
    await pair(
      'chunks',
      () => compute(responseTextChunkEnds, pretty),
      () => processDocument<List<int>>(DocumentTask.chunks, pretty),
      i,
    );
    await pair(
      'find',
      () => compute(
        findMatchOffsets,
        PlainTextFindArgs(haystack: json, query: 'User 399'),
      ),
      () => processDocument<List<int>>(DocumentTask.find, json, 'User 399'),
      i,
    );
    await pair(
      'rank',
      () => compute(_rank, labels),
      () => processDocument<List<int>>(DocumentTask.rank, '', 'req', labels),
      i,
    );
    await pair(
      'diff',
      () => compute(_diff, changes),
      () => compute(_nativeDiff, changes),
      i,
    );
  }
  return samples;
}

bool _equal(Object a, Object b) {
  if (a is List && b is List) return listEquals(a, b);
  if (a is CodeLines && b is CodeLines) {
    return a.length == b.length && a[256] == b[256] && a.last == b.last;
  }
  return a == b;
}
