// A reused panel and CONNECT must both read the newly targeted session on
// their first frame. Updates for an inactive tab leave the visible UI alone.
import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/realtime_frame.dart';
import 'package:getman/core/network/realtime_service.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/connection_action_button.dart';
import 'package:getman/features/mcp/domain/entities/mcp_tool.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_event.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_state.dart';
import 'package:getman/features/mcp/presentation/widgets/mcp_connect_button.dart';
import 'package:getman/features/mcp/presentation/widgets/mcp_panel.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';
import 'package:getman/features/realtime/presentation/widgets/realtime_panel.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/realtime_button.dart';
import 'package:mocktail/mocktail.dart';

class _Tabs extends Mock implements TabsBloc;
class _Transport extends Mock implements RealtimeService;
class _Socket extends MockBloc<RealtimeEvent, RealtimeState>
    implements RealtimeBloc;
class _Mcp extends MockBloc<McpEvent, McpState> implements McpBloc;

Widget _view(
  ValueNotifier<String> selected, {
  RealtimeBloc? realtime,
  McpBloc? mcp,
  RequestKind kind = RequestKind.webSocket,
}) {
  final tabs = _Tabs();
  final config = HttpRequestConfigEntity(id: 'request', kind: kind);
  final panel = PanelEntity(
    id: 'panel',
    name: 'Panel',
    activeTabId: 'a',
    tabs: [
      for (final id in ['a', 'b'])
        HttpRequestTabEntity(tabId: id, config: config),
    ],
  );
  final initial = const TabsState().withPanels([panel], panel.id);
  when(() => tabs.isClosed).thenReturn(false);
  when(() => tabs.state).thenAnswer(
    (_) => initial.withPanel(panel.copyWith(activeTabId: selected.value)),
  );
  return MaterialApp(
    theme: brutalistTheme(Brightness.light),
    home: Scaffold(
      body: MultiBlocProvider(
        providers: [
          RepositoryProvider<TabsBloc>.value(value: tabs),
          if (realtime != null)
            BlocProvider<RealtimeBloc>.value(value: realtime),
          if (mcp != null) BlocProvider<McpBloc>.value(value: mcp),
        ],
        child: ValueListenableBuilder(
          valueListenable: selected,
          builder: (_, id, _) => Column(
            children: [
              if (mcp == null) ...[
                RealtimeButton(
                  tabId: id,
                  isNarrow: false,
                  activeVars: () => const {},
                ),
                Expanded(child: RealtimePanel(tabId: id)),
              ] else ...[
                McpConnectButton(
                  tabId: id,
                  isNarrow: false,
                  activeVars: () => const {},
                ),
                Expanded(child: McpPanel(tabId: id)),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  late ValueNotifier<String> selected;
  setUp(() => selected = ValueNotifier('a'));
  tearDown(() => selected.dispose());

  ConnectionActionButton action(WidgetTester tester) => tester
      .widget<ConnectionActionButton>(find.byType(ConnectionActionButton));

  Object owner(WidgetTester tester, String id) {
    final context = tester.element(find.byType(ConnectionActionButton));
    final state = context.read<TabsBloc>().state;
    return (
      panelId: 'panel',
      tabId: id,
      opening: state.openings[id]!,
      kind: state.tabs.byId(id)!.config.kind,
    );
  }

  testWidgets(
    'a frame batch only replaces the log and switching sees the live socket',
    (tester) async {
      final socket = _Socket();
      final events = StreamController<RealtimeState>.broadcast();
      addTearDown(events.close);
      final firstKey = Object();
      final secondKey = Object();
      final first = RealtimeSession(connected: true, connectionKey: firstKey);
      final initial = RealtimeState(sessions: {'a': first});
      whenListen(socket, events.stream, initialState: initial);
      await tester.pumpWidget(_view(selected, realtime: socket));
      final input = find.byKey(const ValueKey('realtime_message_input'));
      await tester.enterText(input, 'unfinished');
      const selection = TextSelection(baseOffset: 8, extentOffset: 2);
      tester.widget<TextField>(input).controller!.selection = selection;
      await tester.pump();
      final button = action(tester);
      expect(button.target, (owner(tester, 'a'), true, firstKey));
      final editor = tester.widget<TextField>(input);
      final next = initial.withSession(
        'a',
        first.copyWith(frames: [RealtimeFrame.incoming('latest A')]),
      );
      events.add(next);
      await tester.pump();
      expect(find.text('latest A').hitTestable(), findsOneWidget);
      expect(action(tester), same(button));
      expect(tester.widget<TextField>(input), same(editor));

      events.add(
        next.withSession(
          'b',
          RealtimeSession(
            connected: true,
            connectionKey: secondKey,
            frames: [RealtimeFrame.incoming('latest B')],
          ),
        ),
      );
      await tester.pump();
      expect(action(tester), same(button));
      expect(tester.widget<TextField>(input), same(editor));
      selected.value = 'b';
      await tester.pump();
      expect(action(tester).canStop, isTrue);
      expect(action(tester).target, (owner(tester, 'b'), true, secondKey));
      expect(find.text('latest B').hitTestable(), findsOneWidget);
      expect(tester.widget<TextField>(input).enabled, isTrue);
      expect(tester.widget<TextField>(input).controller!.text, isEmpty);
      selected.value = 'a';
      await tester.pump();
      expect(tester.widget<TextField>(input).controller!.text, 'unfinished');
      expect(tester.widget<TextField>(input).controller!.selection, selection);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'a rejected SSE open updates the banner without a connected frame',
    (tester) async {
      final service = _Transport();
      when(() => service.connectSse(any())).thenThrow(StateError('synthetic'));
      final bloc = RealtimeBloc(service: service);
      addTearDown(bloc.close);
      await tester.pumpWidget(
        _view(selected, realtime: bloc, kind: RequestKind.sse),
      );
      expect(find.text('DISCONNECTED'), findsOneWidget);
      bloc.add(
        const Connect(
          tabId: 'a',
          kind: RequestKind.sse,
          url: 'https://stream.invalid',
        ),
      );
      await tester.pump();
      expect(
        bloc.state.sessionFor('a').frames.single.direction,
        RealtimeDirection.error,
      );
      expect(
        find.textContaining(RegExp('connection error', caseSensitive: false)),
        findsOneWidget,
      );
      expect(action(tester).canStop, isFalse);
    },
  );

  testWidgets('a reused MCP panel and button see the current tools together', (
    tester,
  ) async {
    final mcp = _Mcp();
    final events = StreamController<McpState>.broadcast();
    addTearDown(events.close);
    whenListen(mcp, events.stream, initialState: const McpState());
    await tester.pumpWidget(_view(selected, mcp: mcp, kind: RequestKind.mcp));
    final button = action(tester);
    final key = Object();
    final other = McpTabSession(
      status: McpConnectionStatus.connected,
      connectionKey: key,
      tools: const [
        McpTool(name: 'latest B', description: '', inputSchema: {}),
      ],
    );
    events.add(McpState(sessions: {'b': other}));
    await tester.pump();
    expect(action(tester), same(button));
    selected.value = 'b';
    await tester.pump();
    expect(find.text('latest B').hitTestable(), findsOneWidget);
    expect(action(tester).canStop, isTrue);
    final connected = action(tester);
    expect(connected.target, (
      owner(tester, 'b'),
      McpConnectionStatus.connected,
      key,
    ));
    events.add(
      McpState(
        sessions: {
          'b': other.copyWith(log: const ['next']),
        },
      ),
    );
    await tester.pump();
    expect(action(tester), same(connected));
    await tester.pumpAndSettle();
  });
}
