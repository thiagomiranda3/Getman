// Widget tests for McpPanel: disconnected/connecting/error hints, tool list +
// no overflow, tool selection, CALL dispatch (incl. {{var}} resolution and the
// invalid-arguments inline error), result rendering, and session log expansion.
// Fixtures verified against the real entity/state signatures in mcp_state.dart,
// mcp_tool.dart, and mcp_tool_result.dart.

import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/mcp_service.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/mcp/domain/agent_commands.dart';
import 'package:getman/features/mcp/domain/entities/mcp_session.dart';
import 'package:getman/features/mcp/domain/entities/mcp_tool.dart';
import 'package:getman/features/mcp/domain/entities/mcp_tool_result.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_event.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_state.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:getman/features/mcp/presentation/widgets/mcp_panel.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:mocktail/mocktail.dart';
import 'package:re_editor/re_editor.dart';

class _Service extends Mock implements McpService;

class _Connection extends Mock implements McpConnection;

class _Realtime extends Mock implements RealtimeBloc;

class _Journal extends Mock implements RequestJournal;

class _MockMcpBloc extends MockBloc<McpEvent, McpState> implements McpBloc;

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc;

class _MockEnvironmentsBloc
    extends MockBloc<EnvironmentsEvent, EnvironmentsState>
    implements EnvironmentsBloc;

class _MockCollectionsBloc extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;

class _MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class _FakeMcpEvent extends Fake implements McpEvent;

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeMcpEvent());
    registerFallbackValue(const Disconnect(''));
  });
  late _MockMcpBloc mcp;
  late _MockSettingsBloc settings;
  late _MockEnvironmentsBloc environments;
  late _MockCollectionsBloc collections;
  late _MockTabsBloc tabs;

  setUp(() {
    mcp = _MockMcpBloc();
    // The args editor's TabVariableContextBuilder reads these blocs at build.
    settings = _MockSettingsBloc();
    environments = _MockEnvironmentsBloc();
    collections = _MockCollectionsBloc();
    tabs = _MockTabsBloc();
    when(() => settings.state).thenReturn(SettingsState.initial());
    when(() => environments.state).thenReturn(const EnvironmentsState());
    when(() => collections.state).thenReturn(CollectionsState());
    when(() => tabs.state).thenReturn(
      const TabsState(
        tabs: [
          HttpRequestTabEntity(
            tabId: 't1',
            config: HttpRequestConfigEntity(id: 'a', kind: RequestKind.mcp),
          ),
        ],
      ),
    );
  });

  Widget harness(
    McpState state, {
    Brightness brightness = Brightness.light,
    McpBloc? live,
    bool hidden = false,
    Size size = const Size(800, 600),
    double scale = 1,
  }) {
    when(() => mcp.state).thenReturn(state);
    when(() => mcp.stream).thenAnswer((_) => const Stream.empty());
    return MaterialApp(
      // resolveTheme returns AppThemeBuilder = ThemeData Function(Brightness,
      // {bool isCompact, bool reduceEffects}); named args, so no second
      // positional arg.
      theme: resolveTheme('classic')(brightness),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider<McpBloc>.value(value: live ?? mcp),
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<EnvironmentsBloc>.value(value: environments),
            BlocProvider<CollectionsBloc>.value(value: collections),
            BlocProvider<TabsBloc>.value(value: tabs),
          ],
          child: Offstage(
            offstage: hidden,
            child: TickerMode(
              enabled: !hidden,
              child: SizedBox(
                key: agentShellKey,
                width: size.width,
                height: size.height,
                child: Builder(
                  builder: (context) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(scale)),
                    child: const McpPanel(tabId: 't1'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('disconnected shows a hint containing CONNECT', (tester) async {
    await tester.pumpWidget(harness(const McpState()));
    expect(find.textContaining('CONNECT'), findsWidgets);
  });

  testWidgets('connected lists tools and renders without overflow', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        const McpState(
          sessions: {
            't1': McpTabSession(
              status: McpConnectionStatus.connected,
              tools: [
                McpTool(name: 'add', description: 'Add', inputSchema: {}),
                McpTool(name: 'echo', description: 'Echo', inputSchema: {}),
              ],
              selectedTool: 'add',
              lastResult: McpToolResult(
                isError: false,
                textBlocks: ['result text'],
                rawBlocks: [],
              ),
            ),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('add'), findsWidgets);
    expect(find.text('echo'), findsWidgets);
    // The result renders in a read-only JSON code editor (not plain text), so
    // assert the Result section + its editor are present.
    expect(find.text('Result'), findsOneWidget);
    expect(find.byKey(const ValueKey('mcp_result_view')), findsOneWidget);
    expect(tester.takeException(), isNull); // no RenderFlex overflow
  });

  testWidgets('connected with session log shows log entries after expansion', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        const McpState(
          sessions: {
            't1': McpTabSession(
              status: McpConnectionStatus.connected,
              tools: [
                McpTool(name: 'add', description: 'Add', inputSchema: {}),
              ],
              selectedTool: 'add',
              log: ['→ initialize', '← tools/list'],
            ),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The log tile may be below the viewport — scroll it into view first.
    await tester.ensureVisible(find.text('Session log'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Session log'));
    await tester.pumpAndSettle();
    expect(find.text('→ initialize'), findsOneWidget);
    expect(tester.takeException(), isNull); // no RenderFlex overflow
  });

  // A connected session with one selected tool — the base fixture for the
  // detail-pane tests below.
  const connectedWithAdd = McpState(
    sessions: {
      't1': McpTabSession(
        status: McpConnectionStatus.connected,
        tools: [
          McpTool(
            name: 'add',
            description: 'Add',
            inputSchema: {'type': 'object'},
          ),
          McpTool(name: 'echo', description: 'Echo', inputSchema: {}),
        ],
        selectedTool: 'add',
      ),
    },
  );

  /// The one editable JSON editor in the panel is the arguments editor
  /// (schema + result are read-only).
  JsonCodeEditor argsEditor(WidgetTester tester) => tester
      .widgetList<JsonCodeEditor>(find.byType(JsonCodeEditor))
      .firstWhere((e) => !e.readOnly);

  group('live MCP panel', () {
    const connect = McpConnectRequested(tabId: 't1', url: 'A');
    const add = McpToolSelected(tabId: 't1', toolName: 'add');
    const echo = McpToolSelected(tabId: 't1', toolName: 'echo');
    const raw = '{\n"target": "{{host}}"\n}';
    const selection = CodeLineSelection(
      baseIndex: 1,
      baseOffset: 17,
      extentIndex: 1,
      extentOffset: 11,
    );
    const ok = McpToolResult(isError: false, textBlocks: ['ok'], rawBlocks: []);
    final call = find.byKey(const ValueKey('mcp_call_button'));
    late McpBloc live;
    late _Connection conn;

    Widget panel({
      bool hidden = false,
      Size size = const Size(800, 600),
      double scale = 1,
    }) => harness(
      const McpState(),
      live: live,
      hidden: hidden,
      size: size,
      scale: scale,
    );

    Future<void> start(
      WidgetTester tester, {
      List<McpTool>? tools,
      Size size = const Size(800, 600),
      double scale = 1,
    }) async {
      final service = _Service();
      conn = _Connection();
      when(
        () => service.connect(any(), cancelHandle: any(named: 'cancelHandle')),
      ).thenAnswer((_) async => conn);
      when(conn.close).thenAnswer((_) async {});
      when(() => conn.session)
          .thenReturn(McpSession.fromInitializeResult(const {}));
      when(conn.listTools).thenAnswer(
        (_) async => tools ?? connectedWithAdd.sessionFor('t1').tools,
      );
      when(() => conn.callTool(any(), any())).thenAnswer((_) async => ok);
      live = McpBloc(service: service)..add(connect);
      addTearDown(live.close);
      await tester.pump();
      if (tools == null) live.add(add);
      await tester.pump();
      await tester.pumpWidget(panel(size: size, scale: scale));
      expect(tester.takeException(), isNull);
      await tester.pump();
    }

    final manyTools = List.generate(
      20,
      (i) => McpTool(
        name: 'workspace_contracts_archive_list_revisions_for_account_$i',
        description: 'Revision helper $i',
        inputSchema: const {'type': 'object'},
      ),
    );
    final last = find.widgetWithText(ChoiceChip, manyTools.last.name);
    final args = find.byWidgetPredicate(
      (widget) => widget is JsonCodeEditor && !widget.readOnly,
    );
    final result = find.byKey(const ValueKey('mcp_result_view'));

    Future<void> reveal(WidgetTester tester, Finder target) async {
      await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
      await tester.pump();
      expect(target.hitTestable(), findsOneWidget);
    }

    for (final (size, tool) in [
      (const Size(320, 220), manyTools[7]),
      (const Size(750, 60), manyTools.last),
    ]) {
      testWidgets('a long tool list keeps the form usable at $size', (
        tester,
      ) async {
        await start(tester, tools: manyTools, size: size, scale: 2);
        final chosen = find.widgetWithText(ChoiceChip, tool.name);
        await reveal(tester, chosen);
        expect(tester.getSize(chosen).width, lessThanOrEqualTo(size.width));
        await tester.tap(chosen);
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(live.state.sessionFor('t1').selectedTool, tool.name);
        await reveal(tester, args);
        await tester.tap(args);
        await tester.pump();
        final input = argsEditor(tester).controller
          ..text = raw
          ..selection = selection;
        final focus = FocusManager.instance.primaryFocus;
        await tester.pumpWidget(panel());
        expect(argsEditor(tester).controller, same(input));
        expect(input.selection, selection);
        expect(FocusManager.instance.primaryFocus, same(focus));
        await tester.pump();
        expect(args.hitTestable(), findsOneWidget);
        expect(chosen.hitTestable(), findsOneWidget);
        await tester.pumpWidget(panel(size: size, scale: 2));
        expect(argsEditor(tester).controller, same(input));
        expect(input.text, raw);
        expect(input.selection, selection);
        expect(FocusManager.instance.primaryFocus, same(focus));
        expect(tester.takeException(), isNull);
        await tester.pump();
        expect(args.hitTestable(), findsOneWidget);
        await reveal(tester, call);
        await tester.tap(call);
        await tester.pump();
        verify(() => conn.callTool(tool.name, any())).called(1);
        await reveal(tester, result);
        expect(tester.widget<JsonCodeEditor>(result).controller.text, 'ok');
        await tester.pump(const Duration(milliseconds: 200));
      });
    }

    testWidgets('the wheel scrolls the tool strip without moving the form', (
      tester,
    ) async {
      await start(tester, tools: manyTools, size: const Size(320, 220));
      final first = find.text(manyTools.first.name);
      final picker = Scrollable.of(tester.element(first)).position;
      final heading = find.text('Tools (20)');
      final origin = tester.getTopLeft(heading);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(first),
          scrollDelta: const Offset(0, 44),
        ),
      );
      await tester.pump();
      expect(picker.pixels, 44);
      expect(tester.getTopLeft(heading), origin);
      expect(live.state.sessionFor('t1').selectedTool, isNull);
    });

    testWidgets('keyboard reaches the last MCP tool, args, CALL and result', (
      tester,
    ) async {
      await start(tester, tools: manyTools, size: const Size(320, 220));
      Focus.of(tester.element(find.text(manyTools.first.name))).requestFocus();
      await tester.pump();
      Future<void> move(LogicalKeyboardKey key, {bool back = false}) async {
        if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(key);
        if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      Future<void> tab() => move(LogicalKeyboardKey.tab);
      for (final tool in manyTools.skip(1)) {
        await tab();
        final name = find.text(tool.name);
        expect(Focus.of(tester.element(name)).hasPrimaryFocus, isTrue);
        expect(name.hitTestable(), findsOneWidget);
      }
      for (final size in [const Size(800, 600), const Size(320, 220)]) {
        await tester.pumpWidget(panel(size: size));
        expect(
          Focus.of(tester.element(find.text(manyTools.last.name)))
              .hasPrimaryFocus,
          isTrue,
        );
        await tester.pump();
        expect(last.hitTestable(), findsOneWidget);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(tester.widget<ChoiceChip>(last).selected, isTrue);
      await tab();
      await tab();
      bool focused(Finder target) =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<JsonCodeEditor>() ==
          tester.widget<JsonCodeEditor>(target);
      expect(focused(args), isTrue);
      expect(args.hitTestable(), findsOneWidget);
      await move(LogicalKeyboardKey.f6, back: true);
      final schema = find.byType(JsonCodeEditor).first;
      expect(focused(schema), isTrue);
      expect(schema.hitTestable(), findsOneWidget);
      await reveal(tester, args);
      await tester.tap(args);
      // re_editor schedules its desktop pointer-down focus for the next turn.
      await tester.pump(Duration.zero);
      expect(focused(args), isTrue);
      await move(LogicalKeyboardKey.f6);
      expect(call.hitTestable(), findsOneWidget);
      expect(
        Focus.of(tester.element(find.text('CALL'))).hasPrimaryFocus,
        isTrue,
      );
      verifyNever(() => conn.callTool(any(), any()));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      verify(() => conn.callTool(manyTools.last.name, {})).called(1);
      await tab();
      expect(focused(result), isTrue);
      expect(result.hitTestable(), findsOneWidget);
      await move(LogicalKeyboardKey.tab, back: true);
      expect(call.hitTestable(), findsOneWidget);
      await move(LogicalKeyboardKey.tab, back: true);
      expect(focused(args), isTrue);
      expect(args.hitTestable(), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('the raw draft and selection survive eviction by tool', (
      tester,
    ) async {
      await start(tester);
      argsEditor(tester).controller
        ..text = raw
        ..selection = selection;
      await tester.pumpWidget(panel(hidden: true));
      live.add(echo);
      await tester.pump();
      await tester.pumpWidget(panel());
      expect(argsEditor(tester).controller.text, '{}');
      argsEditor(tester).controller.text = '{"second":2}';
      await tester.tap(find.widgetWithText(ChoiceChip, 'add'));
      await tester.pump();
      expect(argsEditor(tester).controller.text, raw);
      expect(argsEditor(tester).controller.selection, selection);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(panel());
      expect(argsEditor(tester).controller.text, raw);
      expect(argsEditor(tester).controller.selection, selection);
      await tester.tap(find.widgetWithText(ChoiceChip, 'echo'));
      await tester.pump();
      expect(argsEditor(tester).controller.text, '{"second":2}');
    });

    testWidgets('restored arguments resolve only when CALL is pressed', (
      tester,
    ) async {
      await start(tester);
      argsEditor(tester).controller.text = raw;
      await tester.pumpWidget(const SizedBox());
      when(() => settings.state).thenReturn(
        const SettingsState(settings: SettingsEntity(activeEnvironmentId: 'e')),
      );
      when(() => environments.state).thenReturn(
        EnvironmentsState(
          environments: [
            EnvironmentEntity(
              id: 'e',
              name: 'New',
              variables: const {'host': 'current'},
            ),
          ],
        ),
      );
      await tester.pumpWidget(panel());
      await tester.ensureVisible(call);
      await tester.tap(call);
      await tester.pump();
      verify(() => conn.callTool('add', {'target': 'current'})).called(1);
      expect(argsEditor(tester).controller.text, raw);
    });

    testWidgets('a held CALL cannot move to a second tool', (tester) async {
      await start(tester);
      await tester.ensureVisible(call);
      final gesture = await tester.startGesture(tester.getCenter(call));
      live.add(echo);
      await tester.pump();
      await tester.pump();
      await gesture.up();
      await tester.pump();
      verifyNever(() => conn.callTool(any(), any()));
      await tester.ensureVisible(call);
      await tester.tap(call);
      await tester.pump();
      verify(() => conn.callTool('echo', any())).called(1);
    });

    testWidgets('a late result leaves the next tool and its edits alone', (
      tester,
    ) async {
      await start(tester);
      final gate = Completer<McpToolResult>();
      when(() => conn.callTool(any(), any())).thenAnswer((_) => gate.future);
      await tester.ensureVisible(call);
      await tester.tap(call);
      await tester.pump();
      await tester.tap(find.widgetWithText(ChoiceChip, 'echo'));
      await tester.pump();
      final next = argsEditor(tester).controller
        ..text = raw
        ..selection = selection;
      gate.complete(ok);
      await tester.idle();
      await tester.pump();
      expect(argsEditor(tester).controller, same(next));
      expect(next.text, raw);
      expect(next.selection, selection);
      expect(find.byKey(const ValueKey('mcp_result_view')), findsNothing);
      expect(tester.widget<ElevatedButton>(call).onPressed, isNotNull);
    });

    testWidgets('a queued tool change and an offstage press retire CALL', (
      tester,
    ) async {
      await start(tester);
      await tester.ensureVisible(call);
      final press = tester.widget<ElevatedButton>(call).onPressed!;
      live.add(echo);
      press();
      await tester.pump();
      verifyNever(() => conn.callTool(any(), any()));
      await tester.pump();
      final hiddenPress = tester.widget<ElevatedButton>(call).onPressed!;
      await tester.pumpWidget(panel(hidden: true));
      when(() => tabs.state).thenReturn(
        const TabsState(
          tabs: [
            HttpRequestTabEntity(
              tabId: 'other',
              config: HttpRequestConfigEntity(id: 'other'),
            ),
          ],
        ),
      );
      hiddenPress();
      await tester.pump();
      verifyNever(() => conn.callTool(any(), any()));
    });

    testWidgets(
      'reconnecting with the same metadata retires a draft and CALL',
      (tester) async {
        await start(tester);
        argsEditor(tester).controller.text = raw;
        await tester.ensureVisible(call);
        final press = tester.widget<ElevatedButton>(call).onPressed!;
        final gesture = await tester.startGesture(tester.getCenter(call));
        live.add(connect);
        await tester.idle();
        live.add(add);
        await tester.pump();
        await tester.pump();
        final current = argsEditor(tester).controller.text;
        await gesture.up();
        press();
        await tester.pump();
        verifyNever(() => conn.callTool(any(), any()));
        expect(current, '{}');
      },
    );

    testWidgets('call failure is visible without echoing transport details', (
      tester,
    ) async {
      await start(tester);
      await tester.ensureVisible(call);
      await tester.tap(call);
      await tester.pump();
      when(() => conn.callTool(any(), any()))
          .thenThrow(McpException('private argument'));
      await tester.ensureVisible(call);
      await tester.tap(call);
      await tester.pump();
      await tester.pump();
      expect(find.text('Tool call failed.'), findsOneWidget);
      expect(find.text('Previous result'), findsOneWidget);
      final log = find.byKey(const ValueKey('mcp_session_log'));
      await tester.ensureVisible(log);
      await tester.tap(log);
      await tester.pumpAndSettle();
      expect(find.textContaining('private argument'), findsNothing);
      when(() => conn.callTool(any(), any())).thenAnswer((_) async => ok);
      await tester.ensureVisible(call);
      await tester.tap(call);
      await tester.pump();
      expect(find.text('Tool call failed.'), findsNothing);
      expect(find.text('Result'), findsOneWidget);
    });

    Future<_Realtime> mountAgent(WidgetTester tester) async {
      await start(tester);
      const tab = HttpRequestTabEntity(
        tabId: 't1',
        config: HttpRequestConfigEntity(id: 'a', kind: RequestKind.mcp),
      );
      const socket = HttpRequestTabEntity(
        tabId: 'ws',
        config: HttpRequestConfigEntity(id: 'b', kind: RequestKind.webSocket),
      );
      when(() => tabs.state).thenReturn(
        const TabsState(
          panels: [
            PanelEntity(
              id: 'p',
              name: 'P',
              tabs: [tab, socket],
              activeTabId: 't1',
            ),
          ],
          tabs: [tab, socket],
        ),
      );
      final realtime = _Realtime();
      await tester.pumpWidget(
        RepositoryProvider<RequestJournal>.value(
          value: _Journal(),
          child: RepositoryProvider<RealtimeBloc>.value(
            value: realtime,
            child: panel(),
          ),
        ),
      );
      return realtime;
    }

    testWidgets(
      'agent reports only accepted dispatch, without waiting for RPC',
      (tester) async {
        await mountAgent(tester);
        final gate = Completer<McpToolResult>();
        when(() => conn.callTool(any(), any())).thenAnswer((_) => gate.future);
        Future<Map<String, Object?>> dispatch() => executeDesktopCommand(
          AgentCommand.stream,
          {'action': 'call', 'name': 'add', 'tab': 't1'},
          () => true,
        );
        final first = dispatch();
        final second = dispatch();
        await tester.pump(Duration.zero);
        final third = dispatch();
        await tester.pump(Duration.zero);
        final dispatches = [await first, await second, await third];
        gate.complete(ok);
        await tester.pump();
        expect(dispatches.first, {'dispatched': true});
        expect(
          dispatches.skip(1),
          everyElement({'error': 'MCP call in progress'}),
        );
        verify(() => conn.callTool(any(), any())).called(1);
        final inspect = executeDesktopCommand(AgentCommand.stream, {
          'action': 'inspect',
          'tab': 't1',
        }, () => true);
        await tester.pump(Duration.zero);
        expect((await inspect)['result'], ['ok']);
        live.add(const McpDisconnectRequested('t1'));
        final stale = dispatch();
        await tester.pump(Duration.zero);
        expect(await stale, contains('error'));
        verifyNever(() => conn.callTool(any(), any()));
      },
    );

    testWidgets('agent SEND cannot use the previous key during an upgrade', (
      tester,
    ) async {
      final realtime = await mountAgent(tester);
      when(() => realtime.state).thenReturn(
        const RealtimeState(
          sessions: {
            'ws': RealtimeSession(handshakeKey: 'B', connectionKey: 'A'),
          },
        ),
      );
      final inspect = executeDesktopCommand(AgentCommand.stream, {
        'action': 'inspect',
        'tab': 'ws',
      }, () => true);
      final send = executeDesktopCommand(AgentCommand.stream, {
        'action': 'send',
        'tab': 'ws',
        'text': 'hello',
      }, () => true);
      await tester.pump(Duration.zero);
      expect((await inspect)['connected'], isFalse);
      expect(await send, {'error': 'WebSocket disconnected'});
      verifyNever(() => realtime.add(any()));
    });

    testWidgets(
      'agent SEND reflects local acceptance on the initiating socket',
      (tester) async {
        final realtime = await mountAgent(tester);
        // A socket can retire after the agent validates the displayed state
        // but before its queued send reaches the transport.
        final key = Object();
        when(() => realtime.state).thenReturn(
          RealtimeState(
            sessions: {
              'ws': RealtimeSession(connected: true, connectionKey: key),
            },
          ),
        );
        for (final sent in [true, false]) {
          final pending = executeDesktopCommand(AgentCommand.stream, {
            'action': 'send',
            'tab': 'ws',
            'text': 'hello',
          }, () => true);
          final event =
              verify(() => realtime.add(captureAny())).captured.single
                  as SendRealtimeMessage;
          expect(event.connectionKey, same(key));
          expect(event.text, 'hello');
          event.accepted!.complete(sent);
          await tester.pump(Duration.zero);
          expect(
            await pending,
            sent ? {'dispatched': true} : contains('error'),
          );
        }
      },
    );
  });

  testWidgets('connecting status shows the Connecting hint', (tester) async {
    await tester.pumpWidget(
      harness(
        const McpState(
          sessions: {
            't1': McpTabSession(status: McpConnectionStatus.connecting),
          },
        ),
      ),
    );
    expect(find.text('Connecting…'), findsOneWidget);
  });

  testWidgets('error status shows the session error message', (tester) async {
    await tester.pumpWidget(
      harness(
        const McpState(
          sessions: {
            't1': McpTabSession(
              status: McpConnectionStatus.error,
              errorMessage: 'server exploded',
            ),
          },
        ),
      ),
    );
    expect(find.text('server exploded'), findsOneWidget);
  });

  testWidgets('error status without a message falls back to Connection error', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        const McpState(
          sessions: {'t1': McpTabSession(status: McpConnectionStatus.error)},
        ),
      ),
    );
    expect(find.text('Connection error'), findsOneWidget);
  });

  testWidgets('connected with no selected tool prompts to select one', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        const McpState(
          sessions: {
            't1': McpTabSession(
              status: McpConnectionStatus.connected,
              tools: [McpTool(name: 'add', description: '', inputSchema: {})],
            ),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Select a tool above'), findsOneWidget);
    expect(find.byKey(const ValueKey('mcp_call_button')), findsNothing);
  });

  testWidgets('tapping a tool chip dispatches McpToolSelected', (tester) async {
    await tester.pumpWidget(harness(connectedWithAdd));
    await tester.pumpAndSettle();

    await tester.tap(find.text('echo'));
    await tester.pump();

    verify(() => mcp.add(const McpToolSelected(tabId: 't1', toolName: 'echo')))
        .called(1);
  });

  testWidgets('CALL dispatches McpToolCallRequested with resolved {{vars}}', (
    tester,
  ) async {
    // An active environment feeds the args editor's variable context, so the
    // `{{host}}` token must be substituted at CALL time.
    when(() => settings.state).thenReturn(
      const SettingsState(settings: SettingsEntity(activeEnvironmentId: 'e1')),
    );
    when(() => environments.state).thenReturn(
      EnvironmentsState(
        environments: [
          EnvironmentEntity(
            id: 'e1',
            name: 'Dev',
            variables: const {'host': 'example.com'},
          ),
        ],
      ),
    );

    await tester.pumpWidget(harness(connectedWithAdd));
    await tester.pumpAndSettle();

    argsEditor(tester).controller.text = '{"target": "{{host}}"}';
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('mcp_call_button')));
    await tester.tap(find.byKey(const ValueKey('mcp_call_button')));
    await tester.pump();

    verify(
      () => mcp.add(
        const McpToolCallRequested(
          tabId: 't1',
          toolName: 'add',
          arguments: {'target': 'example.com'},
          requireSelection: true,
        ),
      ),
    ).called(1);
    expect(find.text('Arguments must be a JSON object'), findsNothing);
  });

  testWidgets('CALL with default empty args dispatches an empty object', (
    tester,
  ) async {
    await tester.pumpWidget(harness(connectedWithAdd));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const ValueKey('mcp_call_button')));
    await tester.tap(find.byKey(const ValueKey('mcp_call_button')));
    await tester.pump();

    verify(
      () => mcp.add(
        const McpToolCallRequested(
          tabId: 't1',
          toolName: 'add',
          arguments: {},
          requireSelection: true,
        ),
      ),
    ).called(1);
  });

  testWidgets('CALL with a non-object JSON shows the inline error', (
    tester,
  ) async {
    await tester.pumpWidget(harness(connectedWithAdd));
    await tester.pumpAndSettle();

    argsEditor(tester).controller.text = '[1, 2]';
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('mcp_call_button')));
    await tester.tap(find.byKey(const ValueKey('mcp_call_button')));
    await tester.pumpAndSettle();

    expect(find.text('Arguments must be a JSON object'), findsOneWidget);
    verifyNever(() => mcp.add(any()));
  });

  testWidgets('CALL with malformed JSON shows the inline error', (
    tester,
  ) async {
    await tester.pumpWidget(harness(connectedWithAdd));
    await tester.pumpAndSettle();

    argsEditor(tester).controller.text = '{nope';
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('mcp_call_button')));
    await tester.tap(find.byKey(const ValueKey('mcp_call_button')));
    await tester.pumpAndSettle();

    expect(find.text('Arguments must be a JSON object'), findsOneWidget);
    verifyNever(() => mcp.add(any()));
  });

  testWidgets('in-flight call disables the button and shows CALLING…', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        const McpState(
          sessions: {
            't1': McpTabSession(
              status: McpConnectionStatus.connected,
              tools: [McpTool(name: 'add', description: '', inputSchema: {})],
              selectedTool: 'add',
              calling: true,
            ),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const ValueKey('mcp_call_button')));
    final button = tester.widget<ElevatedButton>(
      find.byKey(const ValueKey('mcp_call_button')),
    );
    expect(button.onPressed, isNull);
    expect(find.text('CALLING…'), findsOneWidget);
  });

  testWidgets('raw-block result renders the Result section', (tester) async {
    await tester.pumpWidget(
      harness(
        const McpState(
          sessions: {
            't1': McpTabSession(
              status: McpConnectionStatus.connected,
              tools: [McpTool(name: 'add', description: '', inputSchema: {})],
              selectedTool: 'add',
              lastResult: McpToolResult(
                isError: false,
                textBlocks: [],
                rawBlocks: [
                  {'answer': 42},
                ],
              ),
            ),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Result'), findsOneWidget);
    expect(find.byKey(const ValueKey('mcp_result_view')), findsOneWidget);
  });

  testWidgets('error result with no content shows Result (error)', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        const McpState(
          sessions: {
            't1': McpTabSession(
              status: McpConnectionStatus.connected,
              tools: [McpTool(name: 'add', description: '', inputSchema: {})],
              selectedTool: 'add',
              lastResult: McpToolResult(
                isError: true,
                textBlocks: [],
                rawBlocks: [],
              ),
            ),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Result (error)'), findsOneWidget);
  });

  testWidgets('theme brightness switch repaints without crashing', (
    tester,
  ) async {
    await tester.pumpWidget(harness(connectedWithAdd));
    await tester.pumpAndSettle();

    // Same widget tree, new theme: didChangeDependencies must pick up the new
    // variable palette and force a token repaint without throwing.
    await tester.pumpWidget(
      harness(connectedWithAdd, brightness: Brightness.dark),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Tools (2)'), findsOneWidget);
  });
}
