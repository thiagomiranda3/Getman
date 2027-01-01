// Exercise the real native isolate or browser Worker as well as the
// supported local fallback. No network or system clipboard is needed.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/processing/projection_session.dart';
import 'package:getman/core/processing/projection_worker.dart';
import 'package:getman/core/processing/projection_worker_io.dart'
    if (dart.library.js_interop) 'package:getman/core/processing/projection_worker_web.dart'
    as platform;
import 'package:getman/core/utils/json_path.dart';

final class _HeldWorker extends ProjectionWorker {
  final requests = <(String, int?)>[];
  int stops = 0;

  @override
  void send(String path, int? caret) => requests.add((path, caret));

  @override
  void stop() => stops++;
}

String _body() => jsonEncode({
  'orders': [
    {'id': 12, 'city': 'Mogi', 'open': true},
    {'id': null, 'item.id': '🚀'},
    {'status': 'waiting'},
  ],
  'keys': {'__proto__': 'ok', 'a"b': 0, 'a b': 3, '*': 5, '🦦': '😃'},
  'rows': List.filled(1100, 1),
  'huge': 'ü' * (130 * 1024),
});

void main() {
  const path = r'$.orders[*].id';
  const prefix = r'$.orders[*].';
  final source = _body();

  test('worker and local snapshot agree through interleaved edits', () async {
    final worker = platform.openProjectionWorker(source);
    addTearDown(worker.dispose);
    final document = JsonProjectionDocument(source);
    final inputs = <(String, int?)>[
      (prefix, prefix.length),
      (path, null),
      (r'$.keys.', 7),
      (r'$.keys["__proto__"]', null),
      (r'$.keys["*"]', null),
      (r'$.keys.*', null),
      (r'$.orders[1]["item.id"]', null),
      (r'$.rows[*]', null),
      (r'$.huge', null),
      (r'$.orders[', null),
      (r'$.notHere', null),
      (r'$.orders[*].ciTest.foo', prefix.length + 2),
      (r'$' + '.a' * 129, null),
      ('x' * 4097, null),
      (path, null),
    ];
    final replies = await Future.wait([
      for (final (query, caret) in inputs) worker.query(query, caret),
    ]);
    expect(worker.closed, isFalse, reason: 'the actual worker must answer');
    for (var i = 0; i < inputs.length; i++) {
      final (query, caret) = inputs[i];
      final expected = evaluateProjection(document, query, caret);
      final actual = replies[i]!;
      expect(actual.result, expected.result, reason: 'result $i');
      expect(actual.keys, expected.keys, reason: 'suggestions $i');
    }
    expect(replies[1]!.result!.output, '[12,\nnull]');
    expect(replies[7]!.result!.count, 1000);
    expect(replies[7]!.result!.limited, isTrue);
    expect(replies[8]!.result!.count, 0);
    expect(replies[8]!.result!.limited, isTrue);
    expect(replies[9]!.result, isNull);
    expect(replies[10]!.result!.output, '[]');
  });

  test('one worker serves both suggestions and results until close', () async {
    var starts = 0;
    late ProjectionWorker active;
    final session = ProjectionSession(
      source,
      open: (body) {
        expect(body, same(source));
        starts++;
        return active = platform.openProjectionWorker(body);
      },
    );
    addTearDown(session.dispose);
    expect(starts, 0);
    final choices = await session.suggest(prefix, prefix.length);
    expect(choices.map((item) => item.key), [
      'id',
      'city',
      'open',
      'item.id',
      'status',
    ]);
    expect(await session.project('items['), isNull);
    expect((await session.project(path))?.output, '[12,\nnull]');
    expect(starts, 1);
    expect(active.closed, isFalse);
    session.dispose();
    expect(active.closed, isTrue);
    expect(await session.project(path), isNull);
    expect(await session.suggest(prefix, prefix.length), isEmpty);
    expect(starts, 1);
  });

  test('closing during startup settles all work without a new parse', () async {
    final worker = _HeldWorker();
    final session = ProjectionSession(source, open: (_) => worker);
    final keys = session.suggest(prefix, prefix.length);
    final result = session.project(path);
    expect(worker.requests, [(prefix, prefix.length), (path, null)]);
    session
      ..dispose()
      ..dispose();
    expect(await keys, isEmpty);
    expect(await result, isNull);
    expect(worker.stops, 1);
    worker.receive(emptyProjection);
  });

  test('even an immediate real termination releases request waiters', () async {
    final worker = platform.openProjectionWorker(source);
    final request = worker.query(path, null);
    worker.dispose();
    expect(await request, isNull);
    expect(await worker.query(prefix, prefix.length), isNull);
  });

  test('a stopped worker falls back once for all pending callers', () async {
    final worker = _HeldWorker();
    var starts = 0;
    final session = ProjectionSession(
      source,
      open: (_) {
        starts++;
        return worker;
      },
    );
    addTearDown(session.dispose);
    final keys = session.suggest(prefix, prefix.length);
    final result = session.project(path);
    worker.dispose();
    expect(await keys, isNotEmpty);
    expect((await result)?.output, '[12,\nnull]');
    expect((await session.project(path))?.output, '[12,\nnull]');
    expect(starts, 1);
    expect(worker.stops, 1);
  });

  test('worker creation failure preserves invalid and valid lookups', () async {
    var attempts = 0;
    final session = ProjectionSession(
      source,
      open: (_) {
        attempts++;
        throw UnsupportedError('not available');
      },
    );
    addTearDown(session.dispose);
    expect(await session.project('orders[wrong]'), isNull);
    expect(await session.suggest(prefix, prefix.length), isNotEmpty);
    expect((await session.project(path))?.output, '[12,\nnull]');
    expect(attempts, 1);
  });

  test('a mid-sized response avoids browser startup cost', () async {
    final body = jsonEncode({'data': 'a' * 95000, 'id': 4});
    var opens = 0;
    final session = ProjectionSession(
      body,
      open: (source) {
        opens++;
        return platform.openProjectionWorker(source);
      },
    );
    addTearDown(session.dispose);
    expect((await session.project('id'))?.output, '[4]');
    expect(
      opens,
      const bool.fromEnvironment('dart.library.js_interop') ? 0 : 1,
    );
  });

  test('small and oversized bodies never start workers', () async {
    var opened = 0;
    ProjectionSession create(String text) {
      final session = ProjectionSession(
        text,
        open: (_) {
          opened++;
          return _HeldWorker();
        },
      );
      addTearDown(session.dispose);
      return session;
    }

    final malformed = create('not JSON');
    final scalar = create('null');
    final large = create(' ' * (JsonProjectionDocument.maxLength + 1));
    for (var i = 0; i < 2; i++) {
      expect(await malformed.suggest(prefix, prefix.length), isEmpty);
      expect(await malformed.project(r'$'), isNull);
      expect((await scalar.project(r'$'))?.output, '[null]');
      expect((await large.project(r'$'))?.limited, isTrue);
      expect(await large.suggest(prefix, prefix.length), isEmpty);
    }
    expect(opened, 0);
  });
}
