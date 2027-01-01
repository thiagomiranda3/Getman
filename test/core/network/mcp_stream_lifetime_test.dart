// Use Dio's real streaming response handler, but only an in-memory adapter.
// Cancelling a subscription downstream of Dio need not stop its source.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/network/mcp_service.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_event.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_state.dart';

const _a = 'https://one.invalid/';
const _b = 'https://two.invalid/';
const _connect = McpConnectRequested(tabId: 'a', url: _a);
const _call = McpToolCallRequested(tabId: 'a', toolName: 'echo', arguments: {});

class _SharedToken extends CancelToken {
  int subscriptions = 0;

  @override
  Future<DioException> get whenCancel {
    subscriptions++;
    return super.whenCancel;
  }
}

typedef _Source = ({void Function(Uint8List) add, bool Function() listening});

class _Adapter implements HttpClientAdapter {
  final posts = <String>[];
  final tokens = <CancelToken?>[];
  final replies = <String, Future<ResponseBody>>{};

  _Source hold(String method, {bool sse = true}) {
    final source = StreamController<Uint8List>();
    addTearDown(() async {
      if (source.hasListener) {
        await source.close();
      } else {
        unawaited(source.close());
      }
    });
    replies[method] = Future.syncValue(
      ResponseBody(
        source.stream,
        200,
        headers: {
          Headers.contentTypeHeader: [
            if (sse) 'text/event-stream' else 'application/json',
          ],
        },
      ),
    );
    return (add: source.add, listening: () => source.hasListener);
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final rpc = jsonDecode(options.data as String) as Map;
    final method = rpc['method'] as String;
    posts.add(method);
    tokens.add(options.cancelToken);
    if (replies.remove(method) case final pending?) return await pending;
    return ResponseBody.fromString(
      jsonEncode({
        'id': rpc['id'],
        'jsonrpc': '2.0',
        'result': <String, dynamic>{},
      }),
      200,
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<Object?> _outcome(Future<Object?> future) =>
    future.then<Object?>((result) => result, onError: (Object e) => e);

const _comment = ': keep-alive\n\n';
const _reply = 'data: {"id":2,"result":{"content":[]}}\n\n';

void main() {
  late _Adapter adapter;
  late McpService service;
  setUp(() {
    adapter = _Adapter();
    final dio = Dio()..httpClientAdapter = adapter;
    service = McpService(dio: dio);
    addTearDown(dio.close);
  });

  final cancelled = isA<DioException>().having(
    (e) => e.type,
    'kind',
    DioExceptionType.cancel,
  );

  for (final sse in [true, false]) {
    test(
      'closing cancels every active body in this connection, sse=$sse',
      () async {
        final conn = await service.connect(_a);
        final first = adapter.hold('tools/call', sse: sse);
        final second = adapter.hold('tools/list', sse: sse);
        final call = _outcome(conn.callTool('echo', {}));
        final listing = _outcome(conn.listTools());
        await pumpEventQueue();
        expect(first.listening(), isTrue);
        expect(second.listening(), isTrue);
        first.add(utf8.encode(_comment));
        await conn.close();
        await conn.close();
        await pumpEventQueue();
        expect(first.listening(), isFalse);
        expect(second.listening(), isFalse);
        expect(await call, cancelled);
        expect(await listing, cancelled);
        await expectLater(conn.listTools(), throwsA(isA<McpException>()));
        expect(adapter.posts, hasLength(4));
      },
    );
  }

  test(
    'disconnect while waiting for response headers aborts the POST',
    () async {
      final connection = await service.connect(_a);
      final waiting = Completer<ResponseBody>();
      adapter.replies['tools/call'] = waiting.future;
      addTearDown(() => waiting.complete(ResponseBody.fromString('', 200)));
      final pending = _outcome(connection.callTool('echo', {}));
      await pumpEventQueue();
      expect(adapter.posts.last, 'tools/call');
      await connection.close();
      await pumpEventQueue();
      expect(adapter.tokens.last?.isCancelled, isTrue);
      expect(await pending, cancelled);
    },
  );

  test(
    'a matching SSE reply releases the source without closing the session',
    () async {
      final connection = await service.connect(_a);
      final body = adapter.hold('tools/call');
      final pending = connection.callTool('echo', {});
      body.add(utf8.encode(_reply));
      await pending;
      await pumpEventQueue();
      expect(body.listening(), isFalse);
      expect(await connection.listTools(), isEmpty);
      await connection.close();
    },
  );

  test(
    'a caller token can span two connections without linking their lifetimes',
    () async {
      final a = await service.connect(_a);
      final b = await service.connect(_b);
      final caller = CancelToken();
      final first = adapter.hold('tools/call');
      final aCall = _outcome(a.callTool('one', {}, cancelToken: caller));
      await pumpEventQueue();
      final second = adapter.hold('tools/call');
      final bCall = _outcome(b.callTool('two', {}, cancelToken: caller));
      await pumpEventQueue();
      expect(first.listening(), isTrue);
      expect(second.listening(), isTrue);
      await a.close();
      await pumpEventQueue();
      expect(first.listening(), isFalse);
      expect(caller.isCancelled, isFalse);
      expect(second.listening(), isTrue);
      expect(await aCall, cancelled);
      caller.cancel();
      await pumpEventQueue();
      expect(second.listening(), isFalse);
      expect(await bCall, cancelled);
      expect(await b.listTools(), isEmpty);
      await b.close();
    },
  );

  test('one shared signal does not retain finished POSTs', () async {
    final conn = await service.connect(_a);
    final caller = _SharedToken();
    for (var i = 0; i < 32; i++) {
      await conn.callTool('echo', {}, cancelToken: caller);
    }
    final finished = adapter.tokens.skip(2).toList();
    final body = adapter.hold('tools/call');
    final current = _outcome(conn.callTool('echo', {}, cancelToken: caller));
    await pumpEventQueue();
    expect(body.listening(), isTrue);
    expect(caller.subscriptions, 1);
    caller.cancel();
    expect(await current, cancelled);
    expect(finished.every((token) => token?.isCancelled == false), isTrue);
    await expectLater(
      conn.callTool('echo', {}, cancelToken: caller),
      throwsA(cancelled),
    );
    expect(adapter.posts, hasLength(35));
    await conn.close();
  });

  for (final stage in [
    'initialize',
    'notifications/initialized',
    'tools/list',
    'tools/call',
  ]) {
    for (final action in ['disconnect', 'close', 'replace', 'dispose']) {
      test(
        '$action during $stage stops the stream and retires the work',
        () async {
          final bloc = McpBloc(service: service);
          addTearDown(() async {
            if (!bloc.isClosed) await bloc.close();
          });
          final body = adapter.hold(
            stage,
            sse: stage != 'notifications/initialized',
          );
          bloc.add(_connect);
          await pumpEventQueue();
          if (stage == 'tools/call') {
            bloc.add(_call);
            await pumpEventQueue();
          }
          expect(adapter.posts.last, stage);
          expect(body.listening(), isTrue);
          body.add(utf8.encode(_comment));
          switch (action) {
            case 'disconnect':
              bloc.add(const McpDisconnectRequested('a'));
            case 'close':
              bloc.add(const McpTabsClosed({'a'}));
            case 'replace':
              bloc.add(const McpConnectRequested(tabId: 'a', url: _b));
            case 'dispose':
              await bloc.close();
          }
          await pumpEventQueue();
          expect(body.listening(), isFalse);
          if (action == 'dispose') return;
          final connected = action == 'replace';
          expect(
            bloc.state.sessionFor('a').status,
            connected
                ? McpConnectionStatus.connected
                : McpConnectionStatus.disconnected,
          );
          if (!connected) bloc.add(_connect);
          await pumpEventQueue();
          bloc.add(_call);
          await pumpEventQueue();
          expect(bloc.state.sessionFor('a').lastResult, isNotNull);
          expect(adapter.posts.where((m) => m == 'initialize'), hasLength(2));
        },
      );
    }
  }
}
