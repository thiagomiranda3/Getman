// Browser-only workspace search probe. Compile as described in README.md.
// The tick measures an opportunity to service input, not presentation time.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/collections/domain/logic/workspace_search.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_search_job_web.dart';
import 'package:web/web.dart' as web;

const _tabs = 64;
const int _units = 256 * 1024;

String _tail(int tab, int response) =>
    tab % 4 == 0 && response == 2 ? 'last receipt' : 'unknown';

WorkspaceQuery _input() {
  const letters = 'ÁbKÇΣß😀';
  final segment = letters * (_units ~/ letters.length);
  return (
    text: 'in:tab status:2xx "last receipt"',
    savedOnly: false,
    tags: const {},
    roots: const [],
    history: const [],
    tabs: [
      for (var i = 0; i < _tabs; i++)
        (
          tabId: 'tab$i',
          collectionName: 'Order $i',
          collectionNodeId: null,
          config: HttpRequestConfigEntity(
            id: 'r$i',
            url: 'https://example.invalid/$i',
          ),
          statusCode: 200,
          responses: [
            for (var r = 0; r < 3; r++)
              (
                headers: const <String, String>{},
                body:
                    '{"i":$i,"r":$r,"content":"$segment",'
                    '"tail":"${_tail(i, r)}"}',
              ),
          ],
        ),
    ],
  );
}

double _now() => web.window.performance.now();

Future<Map<String, Object>> _measure(
  WorkspaceQuery query, {
  required bool sliced,
}) async {
  await Future<void>.delayed(const Duration(milliseconds: 12));
  final firstTick = Completer<double>();
  var longest = 0.0;
  final start = _now();
  var last = start;
  final heartbeat = Timer.periodic(Duration.zero, (timer) {
    final tick = _now();
    longest = math.max(longest, tick - last);
    last = tick;
    if (!firstTick.isCompleted) firstTick.complete(tick - start);
  });
  try {
    final hits = sliced
        ? await runWorkspaceSearch(query, current: () => true)
        : searchWorkspace(query);
    final done = _now();
    longest = math.max(longest, done - last);
    if (hits == null || hits.length != _tabs ~/ 4) {
      throw StateError('Missing matches');
    }
    for (final (index, hit) in hits.indexed) {
      if (hit.id != 'tab${index * 4}') {
        throw StateError('Unexpected result order');
      }
    }
    final delay = await firstTick.future;
    return {
      'sliced': sliced,
      'queryMs': done - start,
      'firstTickMs': delay,
      'largestGapMs': longest,
    };
  } finally {
    heartbeat.cancel();
  }
}

Future<void> main() async {
  try {
    final input = _input();
    final samples = <Map<String, Object>>[];
    for (var n = -2; n < 7; n++) {
      for (final sliced in [n.isEven, n.isOdd]) {
        final sample = await _measure(input, sliced: sliced);
        if (n >= 0) samples.add(sample);
      }
    }
    web.document.body!.textContent = jsonEncode(samples);
    web.document.title = 'done';
  } on Object catch (error) {
    web.document.body!.textContent = error.toString();
    web.document.title = 'error';
  }
}
