// Widget tests for McpConnectButton: CONNECT/DISCONNECT state, dispatch on
// press. Mirrors realtime_button_test.dart in structure.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_event.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_state.dart';
import 'package:getman/features/mcp/presentation/widgets/mcp_connect_button.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:mocktail/mocktail.dart';

class _MockTabsRepository extends Mock implements TabsRepository;

class _MockSendRequestUseCase extends Mock implements SendRequestUseCase;

class _MockMcpBloc extends Mock implements McpBloc;

class _FakeConfig extends Fake implements HttpRequestConfigEntity;

class _FakePanel extends Fake implements PanelEntity;

class _FakeMcpEvent extends Fake implements McpEvent;

Future<TabsBloc> _loadedTabsBloc(
  _MockTabsRepository repository,
  _MockSendRequestUseCase useCase,
  HttpRequestTabEntity tab,
) async {
  when(() => repository.getPanels()).thenAnswer(
    (_) async => [
      PanelEntity(
        id: 'p1',
        name: 'Panel 1',
        tabs: [tab],
        activeTabId: tab.tabId,
      ),
    ],
  );
  when(() => repository.getActivePanelId()).thenAnswer((_) async => 'p1');
  final bloc = TabsBloc(repository: repository, sendRequestUseCase: useCase)
    ..add(const LoadTabs());
  await bloc.stream.firstWhere((s) => !s.isLoading && s.tabs.isNotEmpty);
  return bloc;
}

_MockMcpBloc _buildMcpBloc({
  String tabId = 'mc',
  McpConnectionStatus status = McpConnectionStatus.disconnected,
}) {
  final mock = _MockMcpBloc();
  final session = McpTabSession(status: status);
  final state = McpState(
    sessions: status == McpConnectionStatus.disconnected
        ? const {}
        : {tabId: session},
  );
  when(() => mock.state).thenReturn(state);
  when(() => mock.stream).thenAnswer((_) => const Stream.empty());
  when(() => mock.add(any())).thenReturn(null);
  return mock;
}

Future<void> _pump(
  WidgetTester tester, {
  required TabsBloc tabsBloc,
  required _MockMcpBloc mcpBloc,
  required String tabId,
  required HttpRequestConfigEntity config,
  Map<String, String> Function()? activeVars,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<McpBloc>.value(value: mcpBloc),
          ],
          child: McpConnectButton(
            tabId: tabId,
            config: config,
            isNarrow: false,
            activeVars: activeVars ?? () => const {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  late _MockTabsRepository repository;
  late _MockSendRequestUseCase sendRequestUseCase;

  setUpAll(() {
    registerFallbackValue(_FakeConfig());
    registerFallbackValue(_FakePanel());
    registerFallbackValue(_FakeMcpEvent());
    registerFallbackValue(
      const HttpRequestTabEntity(
        tabId: 'fallback',
        config: HttpRequestConfigEntity(id: 'fallback'),
      ),
    );
    registerFallbackValue(
      const McpConnectRequested(tabId: 'x', url: 'https://x'),
    );
    registerFallbackValue(const McpDisconnectRequested('x'));
  });

  setUp(() {
    repository = _MockTabsRepository();
    sendRequestUseCase = _MockSendRequestUseCase();
    when(() => repository.saveTabs(any())).thenAnswer((_) async {});
    when(() => repository.putTab(any())).thenAnswer((_) async {});
    when(() => repository.deleteTabs(any())).thenAnswer((_) async {});
    when(() => repository.saveTabOrder(any())).thenAnswer((_) async {});
    when(() => repository.putPanel(any())).thenAnswer((_) async {});
    when(() => repository.deletePanels(any())).thenAnswer((_) async {});
    when(() => repository.savePanelMeta(any(), any())).thenAnswer((_) async {});
  });

  testWidgets('shows CONNECT when disconnected and dispatches connect', (
    tester,
  ) async {
    const tabId = 'mc1';
    const config = HttpRequestConfigEntity(
      id: tabId,
      url: 'https://mcp.dev/',
      kind: RequestKind.mcp,
    );
    const tab = HttpRequestTabEntity(tabId: tabId, config: config);
    final tabsBloc = await _loadedTabsBloc(repository, sendRequestUseCase, tab);
    addTearDown(tabsBloc.close);

    final mcpBloc = _buildMcpBloc(tabId: tabId);

    await _pump(
      tester,
      tabsBloc: tabsBloc,
      mcpBloc: mcpBloc,
      tabId: tabId,
      config: config,
    );

    expect(find.text('CONNECT'), findsOneWidget);
    expect(find.text('DISCONNECT'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('mcp_connect_button')));
    await tester.pump();

    verify(() => mcpBloc.add(any(that: isA<McpConnectRequested>()))).called(1);
  });

  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    null,
  ]) {
    final name = key?.debugName ?? 'pointer release';
    testWidgets('DISCONNECT cannot trigger CONNECT via $name', (tester) async {
      const tabId = 'mc';
      const config = HttpRequestConfigEntity(
        id: tabId,
        url: 'https://mcp.dev/',
        kind: RequestKind.mcp,
      );
      const tab = HttpRequestTabEntity(tabId: tabId, config: config);
      final tabsBloc = await _loadedTabsBloc(
        repository,
        sendRequestUseCase,
        tab,
      );
      addTearDown(tabsBloc.close);
      final mcpBloc = _buildMcpBloc(status: McpConnectionStatus.connected);
      final states = StreamController<McpState>.broadcast();
      addTearDown(states.close);
      when(() => mcpBloc.stream).thenAnswer((_) => states.stream);
      await _pump(
        tester,
        tabsBloc: tabsBloc,
        mcpBloc: mcpBloc,
        tabId: tabId,
        config: config,
      );
      Future<void> publish(McpConnectionStatus status) async {
        final state = McpState(
          sessions: {tabId: McpTabSession(status: status)},
        );
        when(() => mcpBloc.state).thenReturn(state);
        states.add(state);
        await tester.pump();
        await tester.pump();
      }

      final disconnect = find.text('DISCONNECT');
      final node = Focus.of(tester.element(disconnect))..requestFocus();
      await tester.pump();
      TestGesture? gesture;
      if (key != null) {
        await tester.sendKeyDownEvent(key);
        verify(() => mcpBloc.add(const McpDisconnectRequested(tabId)))
            .called(1);
      } else {
        gesture = await tester.startGesture(tester.getCenter(disconnect));
      }
      await publish(McpConnectionStatus.disconnected);
      expect(find.text('CONNECT'), findsOneWidget);
      if (key != null) {
        await tester.sendKeyRepeatEvent(key);
        await tester.sendKeyUpEvent(key);
        expect(node.hasPrimaryFocus, isTrue);
      } else {
        await gesture!.up();
      }
      await tester.pump();
      verifyNever(() => mcpBloc.add(any(that: isA<McpConnectRequested>())));
      tester.semantics.tap(find.semantics.byLabel('CONNECT'));
      await tester.pump();
      verify(() => mcpBloc.add(any(that: isA<McpConnectRequested>())))
          .called(1);
      await publish(McpConnectionStatus.connecting);
      final waiting = tester.widget<ElevatedButton>(
        find.byKey(const ValueKey('mcp_connect_button')),
      );
      expect(waiting.onPressed, isNull);
      await publish(McpConnectionStatus.connected);
      tester.semantics.tap(find.semantics.byLabel('DISCONNECT'));
      await tester.pump();
      verify(() => mcpBloc.add(const McpDisconnectRequested(tabId))).called(1);
    });
  }

  testWidgets('shows DISCONNECT when connected', (tester) async {
    const tabId = 'mc2';
    const config = HttpRequestConfigEntity(
      id: tabId,
      url: 'https://mcp.dev/',
      kind: RequestKind.mcp,
    );
    const tab = HttpRequestTabEntity(tabId: tabId, config: config);
    final tabsBloc = await _loadedTabsBloc(repository, sendRequestUseCase, tab);
    addTearDown(tabsBloc.close);

    final mcpBloc = _buildMcpBloc(
      tabId: tabId,
      status: McpConnectionStatus.connected,
    );

    await _pump(
      tester,
      tabsBloc: tabsBloc,
      mcpBloc: mcpBloc,
      tabId: tabId,
      config: config,
    );

    expect(find.text('DISCONNECT'), findsOneWidget);
    expect(find.text('CONNECT'), findsNothing);
  });

  testWidgets(
    'CONNECT resolves activeVars at press time, not widget-build time — '
    'regression guard for stale-environment CONNECT (A1)',
    (tester) async {
      const tabId = 'mc3';
      const config = HttpRequestConfigEntity(
        id: tabId,
        url: 'https://{{host}}',
        kind: RequestKind.mcp,
      );
      const tab = HttpRequestTabEntity(tabId: tabId, config: config);
      final tabsBloc = await _loadedTabsBloc(
        repository,
        sendRequestUseCase,
        tab,
      );
      addTearDown(tabsBloc.close);

      final mcpBloc = _buildMcpBloc(tabId: tabId);

      // Simulates the active environment at build time.
      var currentVars = <String, String>{'host': 'old.example.com'};

      await _pump(
        tester,
        tabsBloc: tabsBloc,
        mcpBloc: mcpBloc,
        tabId: tabId,
        config: config,
        activeVars: () => currentVars,
      );

      // The active environment changes AFTER the button was built (no
      // rebuild of McpConnectButton follows — mirrors the URL bar's
      // buildWhen not firing on environment changes).
      currentVars = {'host': 'new.example.com'};

      await tester.tap(find.byKey(const ValueKey('mcp_connect_button')));
      await tester.pump();

      final captured = verify(() => mcpBloc.add(captureAny())).captured;
      final connectEvent = captured.whereType<McpConnectRequested>().first;
      expect(
        connectEvent.url,
        'https://new.example.com',
        reason:
            'CONNECT must resolve against the environment active at '
            'press time, not the one active when the button was built',
      );
    },
  );

  testWidgets('CONNECT excludes disabled headers from the handshake — FIX I2', (
    tester,
  ) async {
    const tabId = 'mc4';
    const config = HttpRequestConfigEntity(
      id: tabId,
      url: 'https://mcp.dev/',
      kind: RequestKind.mcp,
      headers: {'X-Enabled': '1', 'X-Disabled': '2'},
      disabledHeaderKeys: {'X-Disabled'},
    );
    const tab = HttpRequestTabEntity(tabId: tabId, config: config);
    final tabsBloc = await _loadedTabsBloc(repository, sendRequestUseCase, tab);
    addTearDown(tabsBloc.close);

    final mcpBloc = _buildMcpBloc(tabId: tabId);

    await _pump(
      tester,
      tabsBloc: tabsBloc,
      mcpBloc: mcpBloc,
      tabId: tabId,
      config: config,
    );

    await tester.tap(find.byKey(const ValueKey('mcp_connect_button')));
    await tester.pump();

    final captured = verify(() => mcpBloc.add(captureAny())).captured;
    final connectEvent = captured.whereType<McpConnectRequested>().first;
    expect(
      connectEvent.headers.containsKey('X-Disabled'),
      isFalse,
      reason: 'a disabled header row must not go out on the handshake',
    );
    expect(connectEvent.headers, {'X-Enabled': '1'});
  });
}
