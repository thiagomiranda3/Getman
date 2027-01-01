// Widget tests for TabCloseTeardownListener: when tab ids disappear from
// TabsBloc's panels (close, close-others, panel close), it dispatches
// RealtimeTabsClosed / McpTabsClosed carrying EVERY closed id — session or
// not: a realtime connect emits no session until its first frame batch, so a
// session-keyed filter would skip exactly the tab closed mid-connect and
// leak its socket into a ghost session. Moves between panels (same id union)
// stay silent. Recording fakes capture the exact events dispatched.

import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/mcp_service.dart';
import 'package:getman/core/network/realtime_frame.dart';
import 'package:getman/core/network/realtime_service.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/home/presentation/widgets/tab_close_teardown_listener.dart';
import 'package:getman/features/mcp/domain/entities/mcp_session.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_event.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_state.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/graph_editor_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response_area.dart';
import 'package:mocktail/mocktail.dart';
import 'package:re_editor/re_editor.dart';

class _RealtimeService extends Mock implements RealtimeService;

class _RealtimeConnection extends Mock implements RealtimeConnection;

class _McpService extends Mock implements McpService;

class _McpConnection extends Mock implements McpConnection;

/// Controllable TabsBloc: tests seed an initial state and push follow-ups so
/// the listener's prev/next comparison is driven directly.
class _FakeTabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  new(super._state);

  void push(TabsState next) => emit(next);

  @override
  bool get canReopenClosedTab => false;

  @override
  Future<void> flushPendingSaves() async {}
}

/// Records added events instead of running handlers, so tests assert the
/// exact teardown event the listener dispatches (or that none was).
class _RecordingRealtimeBloc extends Bloc<RealtimeEvent, RealtimeState>
    implements RealtimeBloc {
  new(super._state);

  final added = <RealtimeEvent>[];

  @override
  void add(RealtimeEvent event) => added.add(event);
}

class _RecordingMcpBloc extends Bloc<McpEvent, McpState> implements McpBloc {
  new(super._state);

  final added = <McpEvent>[];

  @override
  void add(McpEvent event) => added.add(event);
}

const _t1 = HttpRequestTabEntity(
  tabId: 't1',
  config: HttpRequestConfigEntity(id: 't1'),
);
const _t2 = HttpRequestTabEntity(
  tabId: 't2',
  config: HttpRequestConfigEntity(id: 't2'),
);

TabsState _panelsState(List<PanelEntity> panels) =>
    TabsState(panels: panels, activePanelId: panels.first.id);

PanelEntity _panel(String id, List<HttpRequestTabEntity> tabs) => PanelEntity(
  id: id,
  name: 'Panel $id',
  tabs: tabs,
  activeTabId: tabs.isEmpty ? '' : tabs.first.tabId,
);

void main() {
  late _FakeTabsBloc tabsBloc;
  late GraphEditorCubit graph;
  late _RecordingRealtimeBloc realtimeBloc;
  late _RecordingMcpBloc mcpBloc;

  Future<void> pumpListener(
    WidgetTester tester, {
    TabsState? initial,
    RealtimeState realtimeState = const RealtimeState(),
    McpState mcpState = const McpState(),
  }) async {
    graph = GraphEditorCubit();
    addTearDown(graph.close);
    tabsBloc = _FakeTabsBloc(
      initial ??
          _panelsState([
            _panel('p1', [_t1, _t2]),
          ]),
    );
    addTearDown(tabsBloc.close);
    realtimeBloc = _RecordingRealtimeBloc(realtimeState);
    addTearDown(realtimeBloc.close);
    mcpBloc = _RecordingMcpBloc(mcpState);
    addTearDown(mcpBloc.close);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<GraphEditorCubit>.value(value: graph),
          BlocProvider<RealtimeBloc>.value(value: realtimeBloc),
          BlocProvider<McpBloc>.value(value: mcpBloc),
        ],
        child: const TabCloseTeardownListener(child: SizedBox()),
      ),
    );
  }

  testWidgets('a late load, addition and reopen each own their next close', (
    tester,
  ) async {
    await pumpListener(tester, initial: const TabsState());
    const late = HttpRequestTabEntity(
      tabId: 'late',
      config: HttpRequestConfigEntity(id: 'late', kind: RequestKind.mcp),
    );
    final loaded = _panelsState([
      _panel('p1', [_t1]),
    ]);
    final added = _panelsState([
      _panel('p1', [_t1, late]),
    ]);
    tabsBloc
      ..push(loaded)
      ..push(added);
    await tester.pump();
    expect(realtimeBloc.added, isEmpty);
    expect(mcpBloc.added, isEmpty);
    graph
      ..loaded('t1', 'a', (roots: {}, types: {}))
      ..loaded('late', 'b', (roots: {}, types: {}));
    tabsBloc.push(loaded);
    await tester.pump();
    expect(realtimeBloc.added, const [
      RealtimeTabsClosed({'late'}),
    ]);
    expect(mcpBloc.added, const [
      McpTabsClosed({'late'}),
    ]);
    expect(graph.state.contains('late'), isFalse);
    expect(graph.state.contains('t1'), isTrue);

    tabsBloc
      ..push(added)
      ..push(_panelsState([_panel('p1', [])]));
    await tester.pump();
    expect(realtimeBloc.added.last, const RealtimeTabsClosed({'t1', 'late'}));
    expect(mcpBloc.added.last, const McpTabsClosed({'t1', 'late'}));
    expect(graph.state.contains('t1'), isFalse);
  });

  testWidgets('retire only the old protocol even during a move or connect', (
    tester,
  ) async {
    await pumpListener(tester);
    HttpRequestTabEntity kind(HttpRequestTabEntity tab, RequestKind kind) =>
        tab.copyWith(config: tab.config.copyWith(kind: kind));

    final sse = kind(_t1, RequestKind.sse);
    final mcp = kind(_t2, RequestKind.mcp);
    graph.loaded('t1', 'a', (roots: {}, types: {}));
    tabsBloc
      ..push(
        _panelsState([
          _panel('p1', [sse, mcp]),
        ]),
      )
      ..push(
        _panelsState([
          _panel('p1', [mcp]),
          _panel('p2', [sse]),
        ]),
      )
      ..push(
        _panelsState([
          _panel('p1', [mcp]),
          _panel('p2', [sse.copyWith(config: sse.config.copyWith(url: 'new'))]),
        ]),
      );
    await tester.pump();
    expect(realtimeBloc.added, isEmpty);
    expect(mcpBloc.added, isEmpty);
    expect(graph.state.contains('t1'), isTrue);

    // Pending handshakes may have no session entry. A simultaneous move
    // must not mask a kind change in a different panel.
    final ws = kind(_t1, RequestKind.webSocket);
    tabsBloc.push(
      _panelsState([
        _panel('p1', [ws, _t2]),
      ]),
    );
    await tester.pump();
    expect(realtimeBloc.added, const [
      RealtimeTabsClosed({'t1'}),
    ]);
    expect(mcpBloc.added, const [
      McpTabsClosed({'t2'}),
    ]);
    expect(graph.state.contains('t1'), isTrue);
    tabsBloc.push(
      _panelsState([
        _panel('p1', [_t1, _t2]),
      ]),
    );
    await tester.pump();
    expect(realtimeBloc.added, const [
      RealtimeTabsClosed({'t1'}),
      RealtimeTabsClosed({'t1'}),
    ]);
    expect(mcpBloc.added, hasLength(1));
  });

  testWidgets(
    'SSE to WebSocket disables SEND before the old transport drains',
    (tester) async {
      const sse = HttpRequestTabEntity(
        tabId: 'live',
        config: HttpRequestConfigEntity(id: 'live', kind: RequestKind.sse),
      );
      final ws = sse.copyWith(
        config: sse.config.copyWith(kind: RequestKind.webSocket),
      );
      TabsState showing(HttpRequestTabEntity tab) =>
          const TabsState().withPanels([
            _panel('p', [tab]),
          ], 'p');
      final tabs = _FakeTabsBloc(showing(sse));
      final transport = _RealtimeService();
      final stream = _RealtimeConnection();
      final frames = StreamController<RealtimeFrame>.broadcast();
      final closing = Completer<void>();
      when(() => transport.connectSse('events')).thenReturn(stream);
      when(() => stream.frames).thenAnswer((_) => frames.stream);
      when(stream.close).thenAnswer((_) => closing.future);
      final realtime = RealtimeBloc(service: transport);
      final response = CodeLineEditingController();
      addTearDown(tabs.close);
      addTearDown(response.dispose);

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<RealtimeBloc>(create: (_) => realtime),
          ],
          child: TabCloseTeardownListener(
            child: MaterialApp(
              theme: brutalistTheme(Brightness.light),
              home: Scaffold(
                body: ResponseArea(tabId: 'live', responseController: response),
              ),
            ),
          ),
        ),
      );
      try {
        realtime.add(
          const Connect(tabId: 'live', kind: RequestKind.sse, url: 'events'),
        );
        await tester.idle();
        frames.add(RealtimeFrame.incoming('SSE'));
        await tester.idle();
        await tester.pump(const Duration(milliseconds: 16));
        expect(realtime.state.sessionFor('live').connected, isTrue);
        expect(find.text('SSE'), findsOneWidget);
        frames.add(RealtimeFrame.incoming('pending'));
        await tester.idle();
        tabs.push(showing(ws));
        await tester.idle();
        await tester.pump();

        final send = find.byKey(const ValueKey('realtime_send_button'));
        expect(tester.widget<ElevatedButton>(send).onPressed, isNull);
        expect(find.text('SSE'), findsNothing);
        await tester.pump(const Duration(milliseconds: 16));
        expect(realtime.state.sessions, isEmpty);
        verify(stream.close).called(1);
      } finally {
        closing.complete();
        await tester.idle();
        await frames.close();
        await tester.pumpWidget(const SizedBox());
        await tester.idle();
      }
    },
  );

  testWidgets('leaving MCP retires an active and a pending session together', (
    tester,
  ) async {
    final tabs = _FakeTabsBloc(const TabsState());
    final service = _McpService();
    final ready = _McpConnection();
    final pending = _McpConnection();
    final handshake = Completer<McpConnection>();
    final closing = Completer<void>();
    when(
      () => service.connect('ready', cancelHandle: any(named: 'cancelHandle')),
    ).thenAnswer((_) async => ready);
    when(
      () =>
          service.connect('pending', cancelHandle: any(named: 'cancelHandle')),
    ).thenAnswer((_) => handshake.future);
    when(() => ready.session).thenReturn(
      const McpSession(
        sessionId: 'a',
        protocolVersion: '1',
        serverName: 'test',
        serverVersion: '1',
      ),
    );
    when(ready.listTools).thenAnswer((_) async => []);
    when(ready.close).thenAnswer((_) => closing.future);
    when(pending.close).thenAnswer((_) async {});
    final mcp = McpBloc(service: service);
    addTearDown(tabs.close);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<McpBloc>(create: (_) => mcp),
        ],
        child: const TabCloseTeardownListener(child: SizedBox()),
      ),
    );
    try {
      tabs.push(
        _panelsState([
          _panel('p', [
            _t1.copyWith(config: _t1.config.copyWith(kind: RequestKind.mcp)),
            _t2.copyWith(config: _t2.config.copyWith(kind: RequestKind.mcp)),
          ]),
        ]),
      );
      await tester.idle();
      mcp
        ..add(const McpConnectRequested(tabId: 't1', url: 'ready'))
        ..add(const McpConnectRequested(tabId: 't2', url: 'pending'));
      await tester.idle();
      expect(mcp.state.sessionFor('t1').status, McpConnectionStatus.connected);
      expect(mcp.state.sessionFor('t2').status, McpConnectionStatus.connecting);
      tabs.push(
        _panelsState([
          _panel('p', [_t1, _t2]),
        ]),
      );
      await tester.idle();
      handshake.complete(pending);
      await tester.idle();
      expect(mcp.state.sessions, isEmpty);
      verify(ready.close).called(1);
      verify(pending.close).called(1);
      verifyNever(pending.listTools);
    } finally {
      if (!handshake.isCompleted) handshake.complete(pending);
      closing.complete();
      await tester.pumpWidget(const SizedBox());
      await tester.idle();
    }
  });

  testWidgets(
    'closing a tab with a realtime session dispatches both teardown events '
    'for exactly that id',
    (tester) async {
      await pumpListener(
        tester,
        realtimeState: const RealtimeState(
          sessions: {'t1': RealtimeSession(connected: true)},
        ),
        mcpState: const McpState(
          sessions: {
            't2': McpTabSession(status: McpConnectionStatus.connected),
          },
        ),
      );

      // t1 closes; only t2 remains.
      tabsBloc.push(
        _panelsState([
          _panel('p1', [_t2]),
        ]),
      );
      await tester.pump();

      expect(realtimeBloc.added, const [
        RealtimeTabsClosed({'t1'}),
      ]);
      // The MCP dispatch fires too even though t1 holds no MCP session —
      // the bloc no-ops on unknown ids, and the event bumps t1's epoch so a
      // connect still in flight is cancelled. The still-open t2 session is
      // untouched (not in the closed set).
      expect(mcpBloc.added, const [
        McpTabsClosed({'t1'}),
      ]);
    },
  );

  testWidgets(
    'closing a tab that holds NO session still dispatches — a connect in '
    'flight has no session entry yet and must be cancelled',
    (tester) async {
      await pumpListener(tester);

      tabsBloc.push(
        _panelsState([
          _panel('p1', [_t2]),
        ]),
      );
      await tester.pump();

      expect(realtimeBloc.added, const [
        RealtimeTabsClosed({'t1'}),
      ]);
      expect(mcpBloc.added, const [
        McpTabsClosed({'t1'}),
      ]);
    },
  );

  testWidgets(
    'a move between panels (same union of tab ids) dispatches nothing',
    (tester) async {
      await pumpListener(
        tester,
        realtimeState: const RealtimeState(
          sessions: {'t1': RealtimeSession(connected: true)},
        ),
        mcpState: const McpState(
          sessions: {
            't1': McpTabSession(status: McpConnectionStatus.connected),
          },
        ),
      );

      // t1 moves from p1 to a new p2 — every id stays alive in the union.
      tabsBloc.push(
        _panelsState([
          _panel('p1', [_t2]),
          _panel('p2', [_t1]),
        ]),
      );
      await tester.pump();

      expect(realtimeBloc.added, isEmpty);
      expect(mcpBloc.added, isEmpty);
    },
  );

  testWidgets(
    'closing several tabs at once dispatches ONE event carrying all ids',
    (tester) async {
      await pumpListener(tester);

      // Whole panel closes; nothing survives.
      tabsBloc.push(_panelsState([_panel('p1', [])]));
      await tester.pump();

      expect(realtimeBloc.added, const [
        RealtimeTabsClosed({'t1', 't2'}),
      ]);
      expect(mcpBloc.added, const [
        McpTabsClosed({'t1', 't2'}),
      ]);
    },
  );

  testWidgets(
    'consecutive closes each diff against the PREVIOUS emission — the '
    'second close dispatches only the newly closed id',
    (tester) async {
      await pumpListener(tester);

      tabsBloc.push(
        _panelsState([
          _panel('p1', [_t2]),
        ]),
      );
      await tester.pump();
      tabsBloc.push(_panelsState([_panel('p1', [])]));
      await tester.pump();

      expect(realtimeBloc.added, const [
        RealtimeTabsClosed({'t1'}),
        RealtimeTabsClosed({'t2'}),
      ]);
      expect(mcpBloc.added, const [
        McpTabsClosed({'t1'}),
        McpTabsClosed({'t2'}),
      ]);
    },
  );
}
