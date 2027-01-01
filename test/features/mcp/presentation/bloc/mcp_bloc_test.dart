import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/network/mcp_service.dart';
import 'package:getman/features/mcp/domain/entities/mcp_session.dart';
import 'package:getman/features/mcp/domain/entities/mcp_tool.dart';
import 'package:getman/features/mcp/domain/entities/mcp_tool_result.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_event.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_state.dart';
import 'package:mocktail/mocktail.dart';

class _MockService extends Mock implements McpService;

class _MockConnection extends Mock implements McpConnection;

Future<McpConnection> _connect(_MockService service, [String? url]) =>
    service.connect(
      url ?? any(),
      headers: any(named: 'headers'),
      cancelHandle: any(named: 'cancelHandle'),
    );

void main() {
  late _MockService service;
  late _MockConnection conn;

  const tool = McpTool(name: 'add', description: 'Add', inputSchema: {});
  const session = McpSession(
    sessionId: 's1',
    protocolVersion: '2025-06-18',
    serverName: 'demo',
    serverVersion: '1',
  );

  setUp(() {
    service = _MockService();
    conn = _MockConnection();
    when(() => conn.session).thenReturn(session);
    when(() => conn.listTools()).thenAnswer((_) async => [tool]);
    when(() => conn.close()).thenAnswer((_) async {});
  });

  blocTest<McpBloc, McpState>(
    'connect → connected with tools',
    build: () {
      when(() => _connect(service)).thenAnswer((_) async => conn);
      return McpBloc(service: service);
    },
    act: (b) =>
        b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/')),
    verify: (b) {
      final s = b.state.sessionFor('t1');
      expect(s.status, McpConnectionStatus.connected);
      expect(s.tools.single.name, 'add');
      expect(s.session?.serverName, 'demo');
    },
  );

  blocTest<McpBloc, McpState>(
    'connect failure → error status with message',
    build: () {
      when(() => _connect(service)).thenThrow(McpException('nope', code: -1));
      return McpBloc(service: service);
    },
    act: (b) =>
        b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/')),
    verify: (b) {
      final s = b.state.sessionFor('t1');
      expect(s.status, McpConnectionStatus.error);
      expect(s.errorMessage, contains('nope'));
    },
  );

  blocTest<McpBloc, McpState>(
    'call tool → lastResult populated',
    build: () {
      when(() => _connect(service)).thenAnswer((_) async => conn);
      when(
        () =>
            conn.callTool(any(), any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async => const McpToolResult(
          isError: false,
          textBlocks: ['42'],
          rawBlocks: [],
        ),
      );
      return McpBloc(service: service);
    },
    act: (b) async {
      b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
      await Future<void>.delayed(Duration.zero);
      b.add(
        const McpToolCallRequested(
          tabId: 't1',
          toolName: 'add',
          arguments: {'a': 1, 'b': 2},
        ),
      );
    },
    verify: (b) {
      expect(b.state.sessionFor('t1').lastResult?.textBlocks, ['42']);
    },
  );

  blocTest<McpBloc, McpState>(
    'disconnect closes the connection and resets status',
    build: () {
      when(() => _connect(service)).thenAnswer((_) async => conn);
      return McpBloc(service: service);
    },
    act: (b) async {
      b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
      await Future<void>.delayed(Duration.zero);
      b.add(const McpDisconnectRequested('t1'));
    },
    verify: (b) {
      expect(b.state.sessionFor('t1').status, McpConnectionStatus.disconnected);
      verify(() => conn.close()).called(1);
    },
  );

  blocTest<McpBloc, McpState>(
    're-tapping the already-selected tool keeps the displayed result',
    build: () {
      when(() => _connect(service)).thenAnswer((_) async => conn);
      when(
        () =>
            conn.callTool(any(), any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async => const McpToolResult(
          isError: false,
          textBlocks: ['prior'],
          rawBlocks: [],
        ),
      );
      return McpBloc(service: service);
    },
    act: (b) async {
      b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
      await Future<void>.delayed(Duration.zero);
      b.add(
        const McpToolCallRequested(
          tabId: 't1',
          toolName: 'add',
          arguments: {'a': 1},
        ),
      );
      await Future<void>.delayed(Duration.zero);
      b.add(const McpToolSelected(tabId: 't1', toolName: 'add'));
    },
    verify: (b) {
      final s = b.state.sessionFor('t1');
      expect(
        s.lastResult?.textBlocks,
        ['prior'],
        reason:
            'the old always-replace copyWith silently wiped the result pane '
            'on every McpToolSelected — a same-tool re-tap must keep it',
      );
      expect(s.selectedTool, 'add');
    },
  );

  blocTest<McpBloc, McpState>(
    'selecting a DIFFERENT tool clears the previous tool result and error',
    // Deliberate design decision (not a limitation): lastResult/errorMessage
    // describe the previously selected tool's call, and keeping them under a
    // different tool's argument form would misattribute the output — see
    // _onToolSelected's comment in mcp_bloc.dart.
    build: () {
      when(() => _connect(service)).thenAnswer((_) async => conn);
      when(
        () =>
            conn.callTool(any(), any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async => const McpToolResult(
          isError: false,
          textBlocks: ['prior'],
          rawBlocks: [],
        ),
      );
      return McpBloc(service: service);
    },
    act: (b) async {
      b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
      await Future<void>.delayed(Duration.zero);
      b.add(
        const McpToolCallRequested(
          tabId: 't1',
          toolName: 'add',
          arguments: {'a': 1},
        ),
      );
      await Future<void>.delayed(Duration.zero);
      b.add(const McpToolSelected(tabId: 't1', toolName: 'sub'));
    },
    verify: (b) {
      final s = b.state.sessionFor('t1');
      expect(s.lastResult, isNull);
      expect(s.errorMessage, isNull);
      expect(s.selectedTool, 'sub');
    },
  );

  blocTest<McpBloc, McpState>(
    'McpTabsClosed closes the connection and drops the session entry',
    build: () {
      when(() => _connect(service)).thenAnswer((_) async => conn);
      return McpBloc(service: service);
    },
    act: (b) async {
      b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
      await Future<void>.delayed(Duration.zero);
      b.add(const McpTabsClosed({'t1'}));
    },
    verify: (b) {
      verify(() => conn.close()).called(1);
      expect(
        b.state.sessions.containsKey('t1'),
        isFalse,
        reason:
            'a closed tab has nothing left to show a session for — the '
            'entry is dropped entirely, not reset to disconnected',
      );
    },
  );

  blocTest<McpBloc, McpState>(
    'McpTabsClosed for an id with no session emits nothing',
    build: () {
      when(() => _connect(service)).thenAnswer((_) async => conn);
      return McpBloc(service: service);
    },
    act: (b) async {
      b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
      await Future<void>.delayed(Duration.zero);
      b.add(const McpTabsClosed({'ghost'}));
    },
    skip: 2, // the connect's connecting + connected emissions
    expect: () => const <McpState>[],
    verify: (b) {
      // t1's live connection is untouched by the ghost close (bloc.close()
      // tears it down later, so conn.close() can't be verifyNever'd here).
      expect(b.state.sessions.keys.toList(), ['t1']);
    },
  );

  blocTest<McpBloc, McpState>(
    'reconnecting the same tab tears down the previous connection',
    build: () {
      final conn2 = _MockConnection();
      when(() => conn2.session).thenReturn(session);
      when(conn2.listTools).thenAnswer((_) async => [tool]);
      when(conn2.close).thenAnswer((_) async {});
      var calls = 0;
      when(() => _connect(service))
          .thenAnswer((_) async => calls++ == 0 ? conn : conn2);
      return McpBloc(service: service);
    },
    act: (b) async {
      b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
      await Future<void>.delayed(Duration.zero);
      b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
    },
    verify: (b) {
      // The first connection is closed when the same tab reconnects.
      verify(() => conn.close()).called(1);
      expect(b.state.sessionFor('t1').status, McpConnectionStatus.connected);
    },
  );

  blocTest<McpBloc, McpState>(
    'connections are isolated per tab',
    build: () {
      when(() => _connect(service)).thenAnswer((_) async => conn);
      return McpBloc(service: service);
    },
    act: (b) async {
      b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
      await Future<void>.delayed(Duration.zero);
      b.add(const McpToolSelected(tabId: 't1', toolName: 'add'));
    },
    verify: (b) {
      expect(b.state.sessionFor('t1').status, McpConnectionStatus.connected);
      expect(b.state.sessionFor('t1').selectedTool, 'add');
      // A tab that never connected keeps the default disconnected session.
      final other = b.state.sessionFor('t2');
      expect(other.status, McpConnectionStatus.disconnected);
      expect(other.tools, isEmpty);
    },
  );

  blocTest<McpBloc, McpState>(
    'a failed tool call keeps the prior result and records the error',
    build: () {
      when(() => _connect(service)).thenAnswer((_) async => conn);
      var calls = 0;
      when(
        () =>
            conn.callTool(any(), any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer((_) async {
        if (calls++ == 0) {
          return const McpToolResult(
            isError: false,
            textBlocks: ['ok'],
            rawBlocks: [],
          );
        }
        throw McpException('tool blew up');
      });
      return McpBloc(service: service);
    },
    act: (b) async {
      b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
      await Future<void>.delayed(Duration.zero);
      b.add(
        const McpToolCallRequested(tabId: 't1', toolName: 'add', arguments: {}),
      );
      await Future<void>.delayed(Duration.zero);
      b.add(
        const McpToolCallRequested(tabId: 't1', toolName: 'add', arguments: {}),
      );
    },
    verify: (b) {
      final s = b.state.sessionFor('t1');
      expect(s.calling, isFalse);
      expect(s.errorMessage, contains('tool blew up'));
      // The prior successful result is retained so the pane isn't blanked.
      expect(s.lastResult?.textBlocks, ['ok']);
    },
  );

  blocTest<McpBloc, McpState>(
    'a tool call with no live connection is a no-op',
    build: () => McpBloc(service: service),
    act: (b) => b.add(
      const McpToolCallRequested(
        tabId: 'ghost',
        toolName: 'add',
        arguments: {},
      ),
    ),
    expect: () => const <McpState>[],
    verify: (b) {
      expect(
        b.state.sessionFor('ghost').status,
        McpConnectionStatus.disconnected,
      );
    },
  );

  late Completer<McpToolResult> callCompleter;
  late Completer<void> closeCompleter;

  group('a call belongs to its connection and tool', () {
    late McpBloc bloc;
    const request = McpToolCallRequested(
      tabId: 't1',
      toolName: 'add',
      arguments: {},
    );
    const result = McpToolResult(
      isError: false,
      textBlocks: ['first'],
      rawBlocks: [],
    );
    Future<void> drain() => Future<void>.delayed(Duration.zero);

    setUp(() async {
      callCompleter = Completer<McpToolResult>();
      when(() => _connect(service)).thenAnswer((_) async => conn);
      when(conn.listTools).thenAnswer(
        (_) async => [
          tool,
          const McpTool(name: 'sub', description: '', inputSchema: {}),
        ],
      );
      when(() => conn.callTool(any(), any()))
          .thenAnswer((_) => callCompleter.future);
      bloc = McpBloc(service: service)
        ..add(const McpConnectRequested(tabId: 't1', url: 'A'));
      await drain();
    });
    tearDown(() async {
      if (!callCompleter.isCompleted) callCompleter.complete(result);
      await bloc.close();
    });

    for (final reconnect in [false, true]) {
      test(
        'slow close immediately retires CALL, reconnect=$reconnect',
        () async {
          closeCompleter = Completer<void>();
          when(conn.close).thenAnswer((_) => closeCompleter.future);
          bloc.add(
            reconnect
                ? const McpConnectRequested(tabId: 't1', url: 'B')
                : const McpDisconnectRequested('t1'),
          );
          await drain();
          final status = bloc.state.sessionFor('t1').status;
          bloc.add(request);
          await drain();
          closeCompleter.complete();
          await drain();
          expect(
            status,
            reconnect
                ? McpConnectionStatus.connecting
                : McpConnectionStatus.disconnected,
          );
          verifyNever(() => conn.callTool(any(), any()));
        },
      );
    }

    for (final fail in [false, true]) {
      for (final back in [false, true]) {
        test(
          'changing tool before completion, fail=$fail back=$back',
          () async {
            bloc.add(request);
            await drain();
            bloc.add(const McpToolSelected(tabId: 't1', toolName: 'sub'));
            await drain();
            if (back) {
              bloc.add(const McpToolSelected(tabId: 't1', toolName: 'add'));
              await drain();
            }
            expect(bloc.state.sessionFor('t1').calling, isTrue);
            if (fail) {
              callCompleter.completeError(McpException('private argument'));
            } else {
              callCompleter.complete(result);
            }
            await drain();
            final s = bloc.state.sessionFor('t1');
            expect(s.selectedTool, back ? 'add' : 'sub');
            expect(s.calling, isFalse);
            expect(s.lastResult, back && !fail ? result : null);
            expect(s.errorMessage != null, back && fail);
            expect(s.log.join(), isNot(contains('private argument')));
          },
        );
      }
    }

    test(
      'repeat activation is dropped per tab, and retry is allowed',
      () async {
        final other = _MockConnection();
        when(() => _connect(service, 'B')).thenAnswer((_) async => other);
        when(() => other.session).thenReturn(session);
        when(other.listTools).thenAnswer((_) async => [tool]);
        when(other.close).thenAnswer((_) async {});
        when(() => other.callTool(any(), any()))
            .thenAnswer((_) async => result);
        bloc.add(const McpConnectRequested(tabId: 't2', url: 'B'));
        await drain();
        bloc
          ..add(request)
          ..add(request)
          ..add(
            const McpToolCallRequested(
              tabId: 't2',
              toolName: 'add',
              arguments: {},
            ),
          );
        await drain();
        expect(bloc.state.sessionFor('t1').calling, isTrue);
        expect(bloc.state.sessionFor('t2').lastResult, result);
        verify(() => conn.callTool('add', any())).called(1);
        callCompleter.complete(result);
        await drain();
        bloc.add(request);
        await drain();
        verify(() => conn.callTool('add', any())).called(1);
      },
    );

    test('a queued chip or CALL cannot claim the next session', () async {
      final old = bloc.state.sessionFor('t1').connectionKey;
      bloc.add(const McpConnectRequested(tabId: 't1', url: 'A'));
      await drain();
      final accepted = Completer<bool>();
      bloc
        ..add(McpToolSelected(tabId: 't1', toolName: 'add', connectionKey: old))
        ..add(
          McpToolCallRequested(
            tabId: 't1',
            toolName: 'add',
            arguments: const {},
            connectionKey: old,
            accepted: accepted,
          ),
        );
      expect(await accepted.future, isFalse);
      expect(bloc.state.sessionFor('t1').selectedTool, isNull);
      verifyNever(() => conn.callTool(any(), any()));
    });

    test(
      'calling another tool directly clears the prior tool result',
      () async {
        bloc.add(request);
        await drain();
        callCompleter.complete(result);
        await drain();
        expect(bloc.state.sessionFor('t1').lastResult, result);
        callCompleter = Completer<McpToolResult>();
        bloc.add(
          const McpToolCallRequested(
            tabId: 't1',
            toolName: 'sub',
            arguments: {},
          ),
        );
        await drain();
        final s = bloc.state.sessionFor('t1');
        expect(s.calling, isTrue);
        expect(s.selectedTool, 'sub');
        expect(s.lastResult, isNull);
      },
    );
  });

  blocTest<McpBloc, McpState>(
    'McpTabsClosed does not clobber a tool result landing during teardown',
    build: () {
      callCompleter = Completer<McpToolResult>();
      closeCompleter = Completer<void>();
      final conn2 = _MockConnection();
      when(() => conn2.session).thenReturn(session);
      when(conn2.listTools).thenAnswer((_) async => [tool]);
      when(conn2.close).thenAnswer((_) => closeCompleter.future);
      var calls = 0;
      when(() => _connect(service))
          .thenAnswer((_) async => calls++ == 0 ? conn : conn2);
      when(
        () =>
            conn.callTool(any(), any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer((_) => callCompleter.future);
      return McpBloc(service: service);
    },
    act: (b) async {
      b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
      await Future<void>.delayed(Duration.zero);
      b.add(const McpConnectRequested(tabId: 't2', url: 'https://mcp.dev/'));
      await Future<void>.delayed(Duration.zero);
      b.add(
        const McpToolCallRequested(tabId: 't1', toolName: 'add', arguments: {}),
      );
      await Future<void>.delayed(Duration.zero);
      // t2's teardown suspends inside conn2.close() …
      b.add(const McpTabsClosed({'t2'}));
      await Future<void>.delayed(Duration.zero);
      // … while t1's in-flight call completes and emits its result …
      callCompleter.complete(
        const McpToolResult(isError: false, textBlocks: ['42'], rawBlocks: []),
      );
      await Future<void>.delayed(Duration.zero);
      // The closed session has already been removed. Finishing the close
      // must not write a stale snapshot over t1's result.
      expect(b.state.sessions.containsKey('t2'), isFalse);
      closeCompleter.complete();
      await Future<void>.delayed(Duration.zero);
    },
    verify: (b) {
      final s = b.state.sessionFor('t1');
      expect(
        s.calling,
        isFalse,
        reason:
            'the TabsClosed fold must derive from live state — a pre-teardown '
            'snapshot resurrects the in-flight call state it clobbers',
      );
      expect(s.lastResult?.textBlocks, ['42']);
      expect(b.state.sessions.containsKey('t2'), isFalse);
    },
  );

  blocTest<McpBloc, McpState>(
    'a tool call resolving after its tab closed does not resurrect the '
    'session',
    build: () {
      callCompleter = Completer<McpToolResult>();
      when(() => _connect(service)).thenAnswer((_) async => conn);
      when(
        () =>
            conn.callTool(any(), any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer((_) => callCompleter.future);
      return McpBloc(service: service);
    },
    act: (b) async {
      b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
      await Future<void>.delayed(Duration.zero);
      b.add(
        const McpToolCallRequested(tabId: 't1', toolName: 'add', arguments: {}),
      );
      await Future<void>.delayed(Duration.zero);
      b.add(const McpTabsClosed({'t1'}));
      await Future<void>.delayed(Duration.zero);
      callCompleter.complete(
        const McpToolResult(isError: false, textBlocks: ['42'], rawBlocks: []),
      );
      await Future<void>.delayed(Duration.zero);
    },
    verify: (b) {
      expect(
        b.state.sessions.containsKey('t1'),
        isFalse,
        reason:
            'a call completing after McpTabsClosed tore the connection down '
            'must not write a phantom session for the dead tab',
      );
    },
  );

  blocTest<McpBloc, McpState>(
    'a tool call failing after a disconnect does not overwrite the reset',
    build: () {
      callCompleter = Completer<McpToolResult>();
      when(() => _connect(service)).thenAnswer((_) async => conn);
      when(
        () =>
            conn.callTool(any(), any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer((_) => callCompleter.future);
      return McpBloc(service: service);
    },
    act: (b) async {
      b.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
      await Future<void>.delayed(Duration.zero);
      b.add(
        const McpToolCallRequested(tabId: 't1', toolName: 'add', arguments: {}),
      );
      await Future<void>.delayed(Duration.zero);
      b.add(const McpDisconnectRequested('t1'));
      await Future<void>.delayed(Duration.zero);
      callCompleter.completeError(McpException('late boom'));
      await Future<void>.delayed(Duration.zero);
    },
    verify: (b) {
      final s = b.state.sessionFor('t1');
      expect(s.status, McpConnectionStatus.disconnected);
      expect(
        s.errorMessage,
        isNull,
        reason:
            'the deliberate disconnect reset must not be overwritten by a '
            'stale in-flight call failing afterwards',
      );
      expect(s.log, isEmpty);
      expect(s.calling, isFalse);
    },
  );

  for (final queued in [true, false]) {
    test(
      'shutdown handles a slow MCP close with a sibling, queued=$queued',
      () async {
        final gate = Completer<void>();
        final other = _MockConnection();
        var otherClosed = false;
        when(() => other.session).thenReturn(session);
        when(other.listTools).thenAnswer((_) async => [tool]);
        when(other.close).thenAnswer((_) async {
          otherClosed = true;
        });
        when(conn.close).thenAnswer((_) => gate.future);
        when(() => _connect(service, 'https://one'))
            .thenAnswer((_) async => conn);
        when(() => _connect(service, 'https://two'))
            .thenAnswer((_) async => other);
        final bloc = McpBloc(service: service)
          ..add(const McpConnectRequested(tabId: 'a', url: 'https://one'));
        await bloc.stream.firstWhere(
          (s) => s.sessionFor('a').status == McpConnectionStatus.connected,
        );
        bloc.add(const McpConnectRequested(tabId: 'b', url: 'https://two'));
        if (!queued) {
          await bloc.stream.firstWhere(
            (s) => s.sessionFor('b').status == McpConnectionStatus.connected,
          );
        }
        final closing = bloc.close();
        await pumpEventQueue();
        final started = otherClosed;
        gate.complete();
        await closing;
        if (queued) {
          verifyNever(() => _connect(service, 'https://two'));
        } else {
          expect(started, isTrue);
        }
        verify(conn.close).called(1);
      },
    );
  }

  test('close() survives a connect resuming mid-teardown '
      '(no concurrent map mutation)', () async {
    final closeGate = Completer<void>();
    final connectGate = Completer<McpConnection>();
    final conn2 = _MockConnection();
    when(() => conn2.session).thenReturn(session);
    when(conn2.listTools).thenAnswer((_) async => [tool]);
    when(conn2.close).thenAnswer((_) async {});
    when(() => conn.close()).thenAnswer((_) => closeGate.future);
    var calls = 0;
    when(() => _connect(service)).thenAnswer(
      (_) => calls++ == 0 ? Future.syncValue(conn) : connectGate.future,
    );

    final bloc = McpBloc(service: service)
      ..add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
    await Future<void>.delayed(Duration.zero); // t1 holds a live connection
    bloc.add(const McpConnectRequested(tabId: 't2', url: 'https://mcp.dev/'));
    await Future<void>.delayed(Duration.zero); // t2 suspended in connect()

    final closing = bloc.close(); // suspends awaiting conn.close()
    await Future<void>.delayed(Duration.zero);
    connectGate.complete(conn2); // _onConnect resumes and touches the map
    await Future<void>.delayed(Duration.zero);
    closeGate.complete();

    await closing; // without the snapshot: ConcurrentModificationError
    expect(bloc.isClosed, isTrue);
  });

  test('a connect resolving after close() closes the connection instead of '
      'leaking it', () async {
    final connectGate = Completer<McpConnection>();
    when(() => _connect(service)).thenAnswer((_) => connectGate.future);

    final bloc = McpBloc(service: service)
      ..add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
    await Future<void>.delayed(Duration.zero); // suspended in connect()

    final closing = bloc.close();
    connectGate.complete(conn);
    await closing;

    verify(() => conn.close()).called(1);
  });

  test('a connect resolving after McpTabsClosed closed the TAB neither emits a '
      'ghost session nor leaks the connection', () async {
    // The old guard was isClosed-only: it covered bloc close but not the
    // tab closing while the handshake was in flight — the handler then
    // stored the connection and emitted a session for a dead tab.
    final connectGate = Completer<McpConnection>();
    when(() => _connect(service)).thenAnswer((_) => connectGate.future);

    final bloc = McpBloc(service: service)
      ..add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
    await Future<void>.delayed(Duration.zero); // suspended in connect()
    bloc.add(const McpTabsClosed({'t1'}));
    await Future<void>.delayed(Duration.zero); // tab torn down + folded out
    connectGate.complete(conn);
    await Future<void>.delayed(Duration.zero); // stale connect resumes

    expect(
      bloc.state.sessions.containsKey('t1'),
      isFalse,
      reason:
          'the in-flight connect resuming after its tab closed must bail, '
          'not resurrect a session for the dead tab',
    );
    verify(() => conn.close()).called(1);
    await bloc.close();
  });

  for (final step in ['connect', 'list', 'call']) {
    for (final fail in [false, true]) {
      test('reopen ignores old MCP $step, failure=$fail', () async {
        final gate = Completer<void>();
        var pending = false;
        Future<T> old<T>(String method, T value) async {
          if (step == method) {
            pending = true;
            await gate.future;
            if (fail) throw McpException('old error');
          }
          return value;
        }

        const result = McpToolResult(
          isError: false,
          textBlocks: ['fresh'],
          rawBlocks: [],
        );
        const request = McpToolCallRequested(
          tabId: 't1',
          toolName: 'add',
          arguments: {},
        );
        final fresh = _MockConnection();
        const newSession = McpSession(
          sessionId: 's2',
          protocolVersion: '2025-06-18',
          serverName: 'new',
          serverVersion: '1',
        );
        when(() => _connect(service, 'A'))
            .thenAnswer((_) => old('connect', conn));
        when(conn.listTools).thenAnswer((_) => old('list', [tool]));
        when(() => conn.callTool(any(), any())).thenAnswer(
          (_) => old(
            'call',
            const McpToolResult(
              isError: false,
              textBlocks: ['old'],
              rawBlocks: [],
            ),
          ),
        );
        when(() => _connect(service, 'B')).thenAnswer((_) async => fresh);
        when(() => fresh.session).thenReturn(newSession);
        when(fresh.listTools).thenAnswer((_) async => [tool]);
        when(fresh.close).thenAnswer((_) async {});
        when(() => fresh.callTool(any(), any()))
            .thenAnswer((_) async => result);

        final bloc = McpBloc(service: service);
        addTearDown(bloc.close);
        bloc.add(const McpConnectRequested(tabId: 't1', url: 'A'));
        await Future<void>.delayed(Duration.zero);
        if (step == 'call') {
          bloc.add(request);
          await Future<void>.delayed(Duration.zero);
        }
        expect(pending, isTrue);
        bloc.add(const McpTabsClosed({'t1'}));
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.sessions, isEmpty);

        // Reopen restores the same id. The old handshake, list or call
        // still owns a future even though its tab was retired.
        bloc.add(const McpConnectRequested(tabId: 't1', url: 'B'));
        await Future<void>.delayed(Duration.zero);
        final before = bloc.state.sessionFor('t1');
        expect(before.session, newSession);
        gate.complete();
        await Future<void>.delayed(Duration.zero);
        final after = bloc.state.sessionFor('t1');

        bloc.add(request);
        await Future<void>.delayed(Duration.zero);
        verify(() => fresh.callTool('add', any())).called(1);
        verifyNever(fresh.close);
        expect(after, before);
        expect(bloc.state.sessionFor('t1').lastResult, result);
        if (step != 'connect' || !fail) verify(conn.close).called(1);
      });
    }
  }

  test('a second connect during the first handshake wins — the slower first '
      'connect closes its connection instead of overwriting', () async {
    final gate1 = Completer<McpConnection>();
    final conn2 = _MockConnection();
    when(() => conn2.session).thenReturn(session);
    when(conn2.listTools).thenAnswer((_) async => [tool]);
    when(conn2.close).thenAnswer((_) async {});
    when(
      () =>
          conn2.callTool(any(), any(), cancelToken: any(named: 'cancelToken')),
    ).thenAnswer(
      (_) async => const McpToolResult(
        isError: false,
        textBlocks: ['42'],
        rawBlocks: [],
      ),
    );
    var calls = 0;
    when(
      () => _connect(service),
    ).thenAnswer((_) => calls++ == 0 ? gate1.future : Future.syncValue(conn2));

    final bloc = McpBloc(service: service)
      ..add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
    await Future<void>.delayed(Duration.zero); // #1 suspended in connect()
    bloc.add(const McpConnectRequested(tabId: 't1', url: 'https://mcp.dev/'));
    await Future<void>.delayed(Duration.zero); // #2 connected via conn2
    gate1.complete(conn);
    await Future<void>.delayed(Duration.zero); // #1 resumes, must bail

    expect(bloc.state.sessionFor('t1').status, McpConnectionStatus.connected);
    verify(
      () => conn.close(),
      // #1's connection was never stored, so bailing must close it.
    ).called(1);
    verifyNever(conn2.close);
    // conn2 is the live connection: tool calls route to it.
    bloc.add(
      const McpToolCallRequested(tabId: 't1', toolName: 'add', arguments: {}),
    );
    await Future<void>.delayed(Duration.zero);
    expect(bloc.state.sessionFor('t1').lastResult?.textBlocks, ['42']);
    await bloc.close();
  });
}
