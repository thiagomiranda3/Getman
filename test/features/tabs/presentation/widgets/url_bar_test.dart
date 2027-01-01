// Widget tests for UrlBar: URL field and SEND button presence, cURL paste
// auto-parse, SEND button marks tab as isSending, WS/SSE shows RealtimeButton
// instead, CANCEL mid-send, code-export live re-read, layout toggle, MCP
// connect button, the narrow-width overflow menu, the {{var}} hover popover,
// and env/settings/collections re-sync listeners. Uses a real TabsBloc with
// mocked repository + use case, plus mock blocs for EnvironmentsBloc/
// SettingsBloc/CollectionsBloc/RealtimeBloc/McpBloc.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/navigation/url_focus_registry.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/variable_highlight_controller.dart';
import 'package:getman/core/ui/widgets/variable_hover_popover.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_event.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_state.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_semantics.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';
import 'package:getman/features/scripting/domain/logic/script_cancellation.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';
import 'package:getman/features/tabs/domain/logic/one_time_input.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/execute_request_use_case.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/realtime_button.dart';
import 'package:getman/features/tabs/presentation/widgets/url_bar.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

// Real bloc mocks.
class MockTabsRepository extends Mock implements TabsRepository;

class MockSendRequestUseCase extends Mock implements SendRequestUseCase;

class _RecordSends extends Fake implements ExecuteRequestUseCase {
  final sent = <HttpRequestConfigEntity>[];

  @override
  Future<ExecuteRequestResult> call({
    required String executionId,
    required String tabId,
    required HttpRequestConfigEntity config,
    required ScriptVariableSnapshot variables,
    required ScriptCancellation cancellation,
    NetworkCancelHandle? cancelHandle,
    PromptInput? prompt,
    bool recordHistory = true,
    void Function(ScriptExecutionPhase phase)? onPhase,
    void Function(ExecuteRequestResult result)? onProgress,
  }) async {
    sent.add(config);
    return const ExecuteRequestResult(
      response: HttpResponseEntity(
        statusCode: 201,
        body: 'created',
        headers: {},
        durationMs: 5,
      ),
    );
  }
}

// Stub blocs — we only need state + stream (no dispatch needed from test code).
class MockEnvironmentsBloc extends Mock implements EnvironmentsBloc;

class MockSettingsBloc extends Mock implements SettingsBloc;

class MockCollectionsBloc extends Mock implements CollectionsBloc;

class MockHistoryBloc extends Mock implements HistoryBloc;

class MockRealtimeBloc extends Mock implements RealtimeBloc;

class MockMcpBloc extends Mock implements McpBloc;

// Fake fallback values.
class _FakeConfig extends Fake implements HttpRequestConfigEntity;

class _FakePanel extends Fake implements PanelEntity;

class _FakeEnvironmentsEvent extends Fake implements EnvironmentsEvent;

class _FakeSettingsEvent extends Fake implements SettingsEvent;

class _FakeCollectionsEvent extends Fake implements CollectionsEvent;

class _FakeRealtimeEvent extends Fake implements RealtimeEvent;

class _FakeMcpEvent extends Fake implements McpEvent;

// ── helpers ──────────────────────────────────────────────────────────────────

Future<TabsBloc> _loadedBloc(
  MockTabsRepository repository,
  MockSendRequestUseCase useCase,
  HttpRequestTabEntity tab, {
  ExecuteRequestUseCase? execute,
}) async {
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
  final bloc = TabsBloc(
    repository: repository,
    sendRequestUseCase: useCase,
    executeRequestUseCase: execute,
  )..add(const LoadTabs());
  await bloc.stream.firstWhere((s) => !s.isLoading && s.tabs.isNotEmpty);
  return bloc;
}

MockEnvironmentsBloc _defaultEnvBloc() {
  final b = MockEnvironmentsBloc();
  when(() => b.state).thenReturn(const EnvironmentsState());
  when(() => b.stream).thenAnswer((_) => const Stream.empty());
  return b;
}

MockSettingsBloc _defaultSettingsBloc() {
  final b = MockSettingsBloc();
  when(() => b.state)
      .thenReturn(const SettingsState(settings: SettingsEntity()));
  when(() => b.stream).thenAnswer((_) => const Stream.empty());
  when(() => b.add(any())).thenReturn(null);
  return b;
}

MockCollectionsBloc _defaultCollectionsBloc() {
  final b = MockCollectionsBloc();
  when(() => b.state).thenReturn(CollectionsState());
  when(() => b.stream).thenAnswer((_) => const Stream.empty());
  return b;
}

MockHistoryBloc _defaultHistoryBloc([
  List<HttpRequestConfigEntity> history = const [],
]) {
  final b = MockHistoryBloc();
  when(() => b.state).thenReturn(HistoryState(history: history));
  when(() => b.stream).thenAnswer((_) => const Stream.empty());
  return b;
}

MockRealtimeBloc _defaultRealtimeBloc() {
  final b = MockRealtimeBloc();
  when(() => b.state).thenReturn(const RealtimeState());
  when(() => b.stream).thenAnswer((_) => const Stream.empty());
  when(() => b.add(any())).thenReturn(null);
  return b;
}

MockMcpBloc _defaultMcpBloc() {
  final b = MockMcpBloc();
  when(() => b.state).thenReturn(const McpState());
  when(() => b.stream).thenAnswer((_) => const Stream.empty());
  when(() => b.add(any())).thenReturn(null);
  return b;
}

Future<void> _pump(
  WidgetTester tester,
  TabsBloc bloc,
  String tabId, {
  MockEnvironmentsBloc? envBloc,
  MockSettingsBloc? settingsBloc,
  MockCollectionsBloc? collectionsBloc,
  MockRealtimeBloc? realtimeBloc,
  MockHistoryBloc? historyBloc,
  MockMcpBloc? mcpBloc,
  Locale? locale,
  double? width,
  VoidCallback? onSave,
}) async {
  final urlBar = UrlBar(tabId: tabId, onSave: onSave ?? () {});
  await tester.pumpWidget(
    RepositoryProvider<UrlFocusRegistry>(
      create: (_) => UrlFocusRegistry(),
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: locale == null
            ? null
            : AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<TabsBloc>.value(value: bloc),
              BlocProvider<EnvironmentsBloc>.value(
                value: envBloc ?? _defaultEnvBloc(),
              ),
              BlocProvider<SettingsBloc>.value(
                value: settingsBloc ?? _defaultSettingsBloc(),
              ),
              BlocProvider<CollectionsBloc>.value(
                value: collectionsBloc ?? _defaultCollectionsBloc(),
              ),
              BlocProvider<RealtimeBloc>.value(
                value: realtimeBloc ?? _defaultRealtimeBloc(),
              ),
              BlocProvider<HistoryBloc>.value(
                value: historyBloc ?? _defaultHistoryBloc(),
              ),
              BlocProvider<McpBloc>.value(value: mcpBloc ?? _defaultMcpBloc()),
            ],
            // width < 560 exercises the isNarrow overflow-menu layout.
            child: width == null
                ? urlBar
                : Center(
                    child: SizedBox(width: width, child: urlBar),
                  ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _expectSpinnerToPause(WidgetTester tester, TabsBloc bloc) async {
  final spinner = tester.widget<CircularProgressIndicator>(
    find.byType(CircularProgressIndicator),
  );
  expect(spinner.backgroundColor, Colors.transparent);
  final button = find.byType(ElevatedButton);
  final bounds = tester.getRect(button);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.byType(CircularProgressIndicator), findsNothing);
  expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
  expect(bloc.state.tabs.single.isSending, isTrue);
  expect(tester.getRect(button), bounds);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pump();
  expect(find.byType(CircularProgressIndicator), findsOneWidget);
  expect(tester.getRect(button), bounds);
}

// ── tests ────────────────────────────────────────────────────────────────

late MockTabsRepository _repository;
late MockSendRequestUseCase _sendRequestUseCase;

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeConfig());
    registerFallbackValue(_FakePanel());
    registerFallbackValue(_FakeEnvironmentsEvent());
    registerFallbackValue(_FakeSettingsEvent());
    registerFallbackValue(_FakeCollectionsEvent());
    registerFallbackValue(_FakeRealtimeEvent());
    registerFallbackValue(_FakeMcpEvent());
    registerFallbackValue(
      const HttpRequestTabEntity(
        tabId: 'fallback',
        config: HttpRequestConfigEntity(id: 'fallback'),
      ),
    );
    registerFallbackValue(
      const Connect(tabId: 'x', kind: RequestKind.webSocket, url: 'ws://x'),
    );
    registerFallbackValue(const Disconnect('x'));
  });

  setUp(() {
    _repository = MockTabsRepository();
    _sendRequestUseCase = MockSendRequestUseCase();
    when(() => _repository.saveTabs(any())).thenAnswer((_) async {});
    when(() => _repository.putTab(any())).thenAnswer((_) async {});
    when(() => _repository.deleteTabs(any())).thenAnswer((_) async {});
    when(() => _repository.saveTabOrder(any())).thenAnswer((_) async {});
    when(() => _repository.putPanel(any())).thenAnswer((_) async {});
    when(() => _repository.deletePanels(any())).thenAnswer((_) async {});
    when(() => _repository.savePanelMeta(any(), any()))
        .thenAnswer((_) async {});
  });

  _methodAndSendTests();
  group('HTTP press ownership', _pressOwnershipTests);
  _urlEditingTests();
  _layoutAndAutocompleteTests();
  _actionsAndPasteTests();
}

void _pressOwnershipTests() {
  const tab = HttpRequestTabEntity(
    tabId: 'post',
    config: HttpRequestConfigEntity(
      id: 'post',
      method: 'POST',
      url: 'https://example.test/orders',
    ),
  );
  const created = HttpResponseEntity(
    statusCode: 201,
    body: 'created',
    headers: {},
    durationMs: 5,
  );
  final button = find.byType(ElevatedButton).hitTestable();
  final send = find.byKey(const ValueKey('send')).hitTestable();
  final cancel = find.byKey(const ValueKey('cancel')).hitTestable();
  final calls =
      <({NetworkCancelHandle handle, Completer<HttpResponseEntity> result})>[];

  late TabsBloc bloc;

  void check(String name, WidgetTesterCallback exercise, {double? width}) {
    testWidgets(name, (tester) async {
      bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);
      calls.clear();
      when(
        () => _sendRequestUseCase.call(
          config: tab.config,
          envVars: any(named: 'envVars'),
          cancelHandle: any(named: 'cancelHandle'),
        ),
      ).thenAnswer((invocation) {
        final handle =
            invocation.namedArguments[#cancelHandle] as NetworkCancelHandle;
        final result = Completer<HttpResponseEntity>();
        calls.add((handle: handle, result: result));
        return result.future;
      });
      try {
        await _pump(tester, bloc, tab.tabId, width: width);
        await exercise(tester);
      } finally {
        for (final call in calls) {
          if (!call.result.isCompleted) call.result.complete(created);
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 11));
      }
    });
  }

  // Flush only the bloc/validation microtasks, then inspect the first frame.
  Future<void> frame(WidgetTester tester) async {
    await tester.idle();
    await tester.pump();
  }

  Future<void> beginDelayedPaste(
    WidgetTester tester,
    Finder field,
    Future<String> read,
  ) async {
    var reads = 0;
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method != 'Clipboard.getData') return null;
        reads++;
        return {'text': await read};
      });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    if (kIsWeb) {
      // Browsers own Ctrl/Cmd+V. Exercise the field's explicit Flutter paste
      // action here and the browser's editing channel in 'platform paste'.
      Actions.invoke(
        tester.element(field),
        const PasteTextIntent(SelectionChangedCause.toolbar),
      );
    } else {
      final primary = useMetaShortcuts
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(primary);
      try {
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      } finally {
        await tester.sendKeyUpEvent(primary);
      }
    }
    await tester.pump();
    expect(reads, 1);
  }

  for (final change in [
    'paste',
    'platform paste',
    'edit',
    'edit and undo',
    'body before repaint',
  ]) {
    testWidgets('held SEND cannot inherit a POST after $change', (
      tester,
    ) async {
      final execute = _RecordSends();
      final tabs = await _loadedBloc(
        _repository,
        _sendRequestUseCase,
        tab,
        execute: execute,
      );
      addTearDown(tabs.close);
      await _pump(tester, tabs, tab.tabId);
      final read = Completer<String>();
      final mouse = change == 'paste' || change == 'platform paste';
      final field = find.byKey(const ValueKey('url_field')).hitTestable();
      if (mouse) {
        await tester.tap(field);
        await tester.pump();
        expect(tester.testTextInput.hasAnyClients, isTrue);
      }
      if (change == 'paste') {
        await beginDelayedPaste(tester, field, read.future);
      } else if (change == 'platform paste') {
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: tab.config.url,
            selection: TextSelection(
              baseOffset: 0,
              extentOffset: tab.config.url.length,
            ),
          ),
        );
        await tester.pump();
      }
      const next = 'https://example.test/purchases';
      const curl = 'curl -X POST $next';
      final position = tester.getCenter(send);
      final press = await tester.createGesture(
        kind: mouse ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
      );
      if (mouse) await press.addPointer(location: position);
      expect(tabs.state.activeTab!.requestRevision, tab.requestRevision);
      expect(tabs.state.activeTab!.config.url, tab.config.url);
      final target = tester.element(button);
      final down = press.down(position);
      if (change == 'platform paste') {
        // The browser delivers pasted text as an editing update. Deliver it
        // before the outside tap closes the URL field's input connection.
        tester.testTextInput.enterText(curl);
      }
      await down;
      if (change == 'paste') {
        read.complete(curl);
      } else if (change == 'body before repaint') {
        tabs.add(EditTabText(tab.tabId, TabTextField.body, '{"new":true}'));
      } else if (change == 'edit' || change == 'edit and undo') {
        tabs.add(EditTabText(tab.tabId, TabTextField.url, next));
        if (change == 'edit and undo') {
          tabs.add(EditTabText(tab.tabId, TabTextField.url, tab.config.url));
        }
      }
      if (change == 'body before repaint') {
        await tester.idle();
      } else {
        await frame(tester);
      }
      final current = tabs.state.activeTab!;
      expect(tester.element(button), same(target));
      expect(current.requestRevision, greaterThan(tab.requestRevision));
      expect(current.config.method, 'POST');
      if (change == 'body before repaint') {
        expect(current.config.body, '{"new":true}');
      } else {
        expect(
          current.config.url,
          change == 'edit and undo' ? tab.config.url : next,
        );
      }
      await press.up();
      if (mouse) await press.removePointer();
      await frame(tester);
      expect(execute.sent, isEmpty);
      expect(tabs.state.activeTab!.executionId, isNull);

      await tester.tap(send);
      await frame(tester);
      expect(execute.sent, [current.config]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });
  }

  check('held CANCEL still stops the same run after a draft edit', (
    tester,
  ) async {
    await tester.tap(send);
    await frame(tester);
    final press = await tester.startGesture(tester.getCenter(cancel));
    bloc.add(EditTabText(tab.tabId, TabTextField.body, 'next draft'));
    await frame(tester);
    await press.up();
    await frame(tester);
    expect(calls.single.handle.isCancelled, isTrue);
    expect(bloc.state.activeTab!.config.body, 'next draft');
    expect(send, findsOneWidget);
  });

  check('an obsolete pointer leaves the focused button usable', (tester) async {
    final focus = Focus.of(tester.element(send))..requestFocus();
    await frame(tester);
    final target = tester.widget<ElevatedButton>(button);
    final press = await tester.startGesture(tester.getCenter(send));
    bloc
      ..add(EditTabText(tab.tabId, TabTextField.body, 'draft'))
      ..add(EditTabText(tab.tabId, TabTextField.body, tab.config.body));
    await frame(tester);
    expect(tester.widget<ElevatedButton>(button), same(target));
    expect(focus.hasPrimaryFocus, isTrue);
    tester.semantics.tap(
      find.semantics.byLabel(tester.element(send).l10n.send),
    );
    await frame(tester);
    expect(calls, hasLength(1));
    await press.up();
    await frame(tester);
    expect(calls.single.handle.isCancelled, isFalse);
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await frame(tester);
    expect(calls.single.handle.isCancelled, isTrue);
  });

  for (final width in [null, 450.0]) {
    check(
      'CANCEL released after 201 cannot repeat POST at ${width ?? 'desktop'}',
      (tester) async {
        final bounds = tester.getRect(button);
        await tester.tap(send);
        await frame(tester);
        expect(calls, hasLength(1));
        expect(tester.getRect(button), bounds);
        final press = await tester.startGesture(
          tester.getCenter(cancel),
          kind: width == null
              ? PointerDeviceKind.mouse
              : PointerDeviceKind.touch,
        );

        calls.single.result.complete(created);
        await frame(tester);
        expect(send, findsOneWidget);
        expect(tester.getRect(button), bounds);
        await press.up();
        if (width == null) await press.removePointer();
        await frame(tester);
        expect(calls, hasLength(1));
        expect(bloc.state.activeTab!.response, created);

        // A second, deliberate press works immediately.
        await tester.tap(send);
        await frame(tester);
        expect(calls, hasLength(2));
        await tester.tap(cancel);
        await frame(tester);
        expect(calls.last.handle.isCancelled, isTrue);
      },
      width: width,
    );
  }

  check('releasing SEND cannot stop a request started by keyboard', (
    tester,
  ) async {
    Focus.of(tester.element(send)).requestFocus();
    await tester.pump();
    final press = await tester.startGesture(tester.getCenter(send));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await frame(tester);
    expect(cancel, findsOneWidget);
    await press.up();
    await frame(tester);
    expect(calls.single.handle.isCancelled, isFalse);
    expect(bloc.state.activeTab!.isSending, isTrue);
  });

  check('a POST can finish before the button ever paints CANCEL', (
    tester,
  ) async {
    final press = await tester.startGesture(tester.getCenter(send));
    bloc.add(const SendRequest(tabId: 'post'));
    await tester.idle();
    calls.single.result.complete(created);
    await tester.idle();
    expect(bloc.state.activeTab!.response, created);
    await press.up();
    await frame(tester);
    expect(calls, hasLength(1));
  });

  for (final paint in [false, true]) {
    check('CANCEL belongs to its own execution, repaint=$paint', (
      tester,
    ) async {
      await tester.tap(send);
      await frame(tester);
      final press = await tester.startGesture(tester.getCenter(cancel));
      bloc
        ..add(const CancelRequest('post'))
        ..add(const SendRequest(tabId: 'post'));
      await tester.idle();
      if (paint) await tester.pump();
      expect(calls, hasLength(2));
      expect(calls.first.handle.isCancelled, isTrue);
      expect(cancel, findsOneWidget);
      await press.up();
      await frame(tester);
      expect(calls.last.handle.isCancelled, isFalse);
    });
  }

  check('a tab switch retires a held CANCEL without stopping its POST', (
    tester,
  ) async {
    await tester.tap(send);
    await frame(tester);
    final press = await tester.startGesture(tester.getCenter(cancel));
    bloc.add(const AddTab());
    await frame(tester);
    expect(bloc.state.activeTab!.tabId, isNot(tab.tabId));
    bloc.add(const ActivateTab('post'));
    await frame(tester);
    await press.up();
    await frame(tester);
    expect(calls.single.handle.isCancelled, isFalse);
  });

  check('the first press in a split pane still sends as it gains focus', (
    tester,
  ) async {
    bloc
      ..add(const AddTab())
      ..add(const SetSplitView('post'));
    await frame(tester);
    expect(bloc.state.splitRightId, tab.tabId);
    final press = await tester.startGesture(tester.getCenter(send));
    // TabContentStack activates the clicked pane at pointer down.
    bloc.add(const ActivateTab('post'));
    await frame(tester);
    await press.up();
    await frame(tester);
    expect(calls, hasLength(1));
  });

  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  ]) {
    check('a repeat of ${key.keyLabel} stays out of URL submission', (
      tester,
    ) async {
      final field = find.byKey(const ValueKey('url_field'));
      await tester.tap(field);
      await tester.pump();
      // The test binding and the platform text input are separate. Forward
      // only unconsumed Enter keys to the single-line software action.
      Future<void> submitIfNeeded(bool handled) async {
        if (!handled) {
          await tester.testTextInput.receiveAction(TextInputAction.done);
        }
        await frame(tester);
      }

      try {
        await submitIfNeeded(await tester.sendKeyDownEvent(key));
        expect(calls, hasLength(1));
        calls.single.result.complete(created);
        await frame(tester);
        expect(bloc.state.activeTab!.response, created);
        await submitIfNeeded(await tester.sendKeyRepeatEvent(key));
        expect(calls, hasLength(1));
      } finally {
        await tester.sendKeyUpEvent(key);
      }
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await frame(tester);
      expect(calls, hasLength(2));
    });
  }

  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  ]) {
    final label = key == LogicalKeyboardKey.space ? 'Space' : key.keyLabel;
    check('holding $label across a 201 cannot repeat POST', (tester) async {
      final node = Focus.of(tester.element(send))..requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(key);
      try {
        await frame(tester);
        calls.single.result.complete(created);
        await frame(tester);
        expect(send, findsOneWidget);
        expect(node.hasPrimaryFocus, isTrue);
        await tester.sendKeyRepeatEvent(key);
        await frame(tester);
        expect(calls, hasLength(1));
        expect(bloc.state.activeTab!.response, created);
      } finally {
        await tester.sendKeyUpEvent(key);
      }
      await tester.sendKeyEvent(key);
      await frame(tester);
      expect(calls, hasLength(2));
    });

    check('holding $label cannot alternate SEND and CANCEL', (tester) async {
      final node = Focus.of(tester.element(send))..requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(key);
      try {
        await frame(tester);
        expect(cancel, findsOneWidget);
        await tester.sendKeyRepeatEvent(key);
        await frame(tester);
        expect(calls.single.handle.isCancelled, isFalse);
      } finally {
        await tester.sendKeyUpEvent(key);
      }
      await tester.sendKeyDownEvent(key);
      try {
        await frame(tester);
        expect(calls.single.handle.isCancelled, isTrue);
        expect(node.hasPrimaryFocus, isTrue);
        await tester.sendKeyRepeatEvent(key);
        await frame(tester);
        expect(calls, hasLength(1));
        expect(send, findsOneWidget);
      } finally {
        await tester.sendKeyUpEvent(key);
      }
    });
  }

  check('accessibility actions still invoke SEND and CANCEL once', (
    tester,
  ) async {
    final strings = tester.element(send).l10n;
    tester.semantics.tap(find.semantics.byLabel(strings.send));
    await frame(tester);
    expect(calls.single.handle.isCancelled, isFalse);
    tester.semantics.tap(find.semantics.byLabel(strings.cancel));
    await frame(tester);
    expect(calls.single.handle.isCancelled, isTrue);
    expect(send, findsOneWidget);
  });

  check('keyboard focus survives SEND, CANCEL and a response', (tester) async {
    final node = Focus.of(tester.element(send))..requestFocus();
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await frame(tester);
    expect(cancel, findsOneWidget);
    expect(node.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await frame(tester);
    expect(calls.single.handle.isCancelled, isTrue);
    expect(node.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await frame(tester);
    expect(calls, hasLength(2));
    calls.last.result.complete(created);
    await frame(tester);
    expect(send, findsOneWidget);
    expect(node.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await frame(tester);
    expect(node.hasPrimaryFocus, isFalse);
  });
}

void _methodAndSendTests() {
  testWidgets('renders url field and SEND button for HTTP kind', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 'u1',
      config: HttpRequestConfigEntity(id: 'u1', url: 'https://example.com'),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    await _pump(tester, bloc, 'u1');

    expect(find.byKey(const ValueKey('url_field')), findsOneWidget);
    expect(find.byKey(const ValueKey('send')), findsOneWidget);

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
    'entering curl string dispatches UpdateTab with parsed method and url',
    (tester) async {
      const tab = HttpRequestTabEntity(
        tabId: 'u2',
        config: HttpRequestConfigEntity(id: 'u2'),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);

      await _pump(tester, bloc, 'u2');

      await tester.enterText(
        find.byKey(const ValueKey('url_field')),
        "curl https://example.com -X POST -H 'Content-Type: application/json'",
      );
      await tester.pump();
      // Wait for compute() to return in the cURL parse path.
      await tester.pumpAndSettle();

      final updated = bloc.state.tabs.byId('u2')!.config;
      expect(updated.method, 'POST');
      expect(updated.url, 'https://example.com');

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'typing in the URL field must not revert a body edited since the last '
    'URL-bar rebuild',
    (tester) async {
      // UrlBar's buildWhen deliberately excludes config.body/url edits, so
      // its builder snapshot goes stale — the dispatch must re-read the
      // live tab or it wipes the newer body (regression).
      const tab = HttpRequestTabEntity(
        tabId: 'u8',
        config: HttpRequestConfigEntity(id: 'u8', url: 'https://a.dev'),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);

      await _pump(tester, bloc, 'u8');

      // The body editor updates the config (UrlBar does not rebuild).
      final live = bloc.state.tabs.byId('u8')!;
      bloc.add(
        UpdateTab(live.copyWith(config: live.config.copyWith(body: '{"x":1}'))),
      );
      await tester.pump();

      await tester.enterText(
        find.byKey(const ValueKey('url_field')),
        'https://a.dev/v2',
      );
      await tester.pump();

      final updated = bloc.state.tabs.byId('u8')!.config;
      expect(updated.url, 'https://a.dev/v2');
      expect(
        updated.body,
        '{"x":1}',
        reason: 'a URL edit must not clobber the newer body edit',
      );

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets('changing the method must not revert a URL typed since the last '
      'URL-bar rebuild', (tester) async {
    const tab = HttpRequestTabEntity(
      tabId: 'u9',
      config: HttpRequestConfigEntity(id: 'u9'),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    await _pump(tester, bloc, 'u9');

    await tester.enterText(
      find.byKey(const ValueKey('url_field')),
      'https://typed.dev',
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('method_selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('POST').last);
    await tester.pumpAndSettle();

    final updated = bloc.state.tabs.byId('u9')!.config;
    expect(updated.method, 'POST');
    expect(
      updated.url,
      'https://typed.dev',
      reason: 'a method change must not clobber the newer URL edit',
    );

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
    'in-flight changes leave the URL editor and method selector intact',
    (tester) async {
      const tab = HttpRequestTabEntity(
        tabId: 'stable',
        config: HttpRequestConfigEntity(
          id: 'stable',
          url: 'https://example.com',
        ),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);
      await _pump(tester, bloc, tab.tabId);
      final url = find.byKey(const ValueKey('url_field'));
      final kind = find.byKey(const ValueKey('request_kind_selector'));
      final field = tester.widget<TextField>(url);
      final dropdown = tester.widget<Widget>(kind);
      bloc.add(UpdateTab(tab.copyWith(isSending: true)));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('cancel')), findsOneWidget);
      expect(tester.widget<TextField>(url), same(field));
      expect(tester.widget<Widget>(kind), same(dropdown));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    },
  );
  for (final locale in AppLocalizations.supportedLocales) {
    for (final width in [340.0, 980.0]) {
      testWidgets(
        'stop post script stays under the pointer at $width in $locale',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 800);
          addTearDown(tester.view.reset);
          const tab = HttpRequestTabEntity(
            tabId: 'post',
            config: HttpRequestConfigEntity(id: 'post', method: 'POST'),
          );
          final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
          addTearDown(bloc.close);
          await _pump(tester, bloc, tab.tabId, locale: locale);
          final button = find.byType(ElevatedButton);
          final bounds = tester.getRect(button);
          final strings = lookupAppLocalizations(locale);
          expect(bounds.height, greaterThanOrEqualTo(width == 340 ? 44 : 28));
          bloc.add(UpdateTab(tab.copyWith(isSending: true)));
          await tester.idle();
          await tester.pump();
          expect(find.byTooltip(strings.cancelRequest), findsOneWidget);
          expect(tester.getRect(button), bounds);
          const received = HttpResponseEntity(
            statusCode: 201,
            body: '',
            headers: {},
            durationMs: 5,
          );
          bloc.add(
            UpdateTab(
              tab.copyWith(
                isSending: true,
                response: received,
                scriptExecutionPhase: ScriptExecutionPhase.postResponse,
                scriptExecutionResult: const ExecuteRequestResult(
                  response: received,
                ),
              ),
            ),
          );
          await tester.idle();
          await tester.pump();
          expect(find.byTooltip(strings.stopPostScript), findsOneWidget);
          expect(find.text(strings.stop).hitTestable(), findsOneWidget);
          expect(tester.getRect(button), bounds);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 11));
        },
      );
    }
  }
  testWidgets('tapping SEND button marks tab isSending=true', (tester) async {
    const tab = HttpRequestTabEntity(
      tabId: 'u3',
      config: HttpRequestConfigEntity(id: 'u3', url: 'https://example.com'),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    // Completer that we'll complete after checking isSending — keeps the
    // request alive long enough to assert, then resolves cleanly.
    final completer = Completer<HttpResponseEntity>();
    when(
      () => _sendRequestUseCase.call(
        config: any(named: 'config'),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).thenAnswer((_) => completer.future);

    await _pump(tester, bloc, 'u3');

    await tester.tap(find.byKey(const ValueKey('send')));
    // One pump to process the bloc event up to the first await.
    await tester.pump();

    expect(bloc.state.tabs.byId('u3')!.isSending, isTrue);

    // Complete with an error so the bloc clears isSending cleanly.
    completer.completeError(Exception('test-cancel'), StackTrace.current);
    await tester.pumpAndSettle();
    // Unmount before the debounced save timer fires so the bloc closes cleanly.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(seconds: 11));
  });
}

void _urlEditingTests() {
  group('URL text input continuity', () {
    const tab = HttpRequestTabEntity(
      tabId: 'ime',
      config: HttpRequestConfigEntity(id: 'ime', url: 'https://example.test/x'),
    );
    final url = find.byKey(const ValueKey('url_field'));

    for (final (language, label) in const [
      ('en', 'Request URL'),
      ('pt', 'URL da requisição'),
      ('es', 'URL de la solicitud'),
    ]) {
      testWidgets('accessible URL name remains stable in $language', (
        tester,
      ) async {
        final calls = _RecordSends();
        final bloc = await _loadedBloc(
          _repository,
          _sendRequestUseCase,
          tab,
          execute: calls,
        );
        addTearDown(bloc.close);
        await _pump(tester, bloc, tab.tabId, locale: Locale(language));
        final field = find.descendant(
          of: url,
          matching: find.byType(EditableText),
        );
        final hint = tester.element(field).l10n.urlHint;
        final bounds = tester.getRect(url);
        void probe(String value, {required bool focused, bool fading = false}) {
          final node = tester.getSemantics(field);
          expect(
            node,
            isSemantics(
              isTextField: true,
              hasSetTextAction: focused,
              label: label,
              value: value,
            ),
          );
          // The hint follows the material fade. It never becomes a label.
          expect(
            node.hint,
            fading
                ? anyOf('', hint)
                : value.isEmpty
                ? hint
                : '',
          );
        }

        probe(tab.config.url, focused: false);
        await tester.enterText(url, '');
        await tester.pump();
        final focus = FocusManager.instance.primaryFocus;
        await tester.pumpAndSettle();
        probe('', focused: true);
        expect(find.text(hint), findsOneWidget);
        const edited = 'https://example.test/synthetic';
        tester.semantics.setText(find.semantics.byLabel(label), edited);
        await tester.pump();
        probe(edited, focused: true, fading: true);
        await tester.pumpAndSettle();
        probe(edited, focused: true);
        expect(FocusManager.instance.primaryFocus, same(focus));
        expect(tester.getRect(url), bounds);
        expect(calls.sent, isEmpty);
        final surface = tester.renderObject<RenderRepaintBoundary>(
          find.byType(RepaintBoundary).first,
        );
        final listing = useSemantics(surface, {
          'action': 'list',
          'role': 'textField',
          'name': label,
        }, tester.view.devicePixelRatio);
        expect(listing['controls'], [
          allOf(
            containsPair('name', label),
            containsPair('labels', [label]),
            containsPair('value', edited),
          ),
        ]);
      });
    }

    Future<TabsBloc> start(WidgetTester tester) async {
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);
      await _pump(tester, bloc, tab.tabId);
      await tester.showKeyboard(url);
      return bloc;
    }

    testWidgets('rapid edits keep the last selection and IME range', (
      tester,
    ) async {
      final bloc = await start(tester);
      const last = TextEditingValue(
        text: 'https://example.test/edição/x',
        selection: TextSelection.collapsed(offset: 27),
        composing: TextRange(start: 24, end: 27),
      );
      tester.testTextInput
        ..enterText('https://example.test/edi/x')
        ..updateEditingValue(last);
      await tester.pump();
      expect(bloc.state.activeTab!.config.url, last.text);
      expect(tester.widget<TextField>(url).controller!.value, last);
    });

    testWidgets('delete and retype in one turn keeps the original URL', (
      tester,
    ) async {
      final bloc = await start(tester);
      tester.testTextInput
        ..enterText('https://example.test/')
        ..enterText(tab.config.url);
      await tester.pump();
      expect(bloc.state.activeTab!.config.url, tab.config.url);
      expect(tester.widget<TextField>(url).controller!.text, tab.config.url);
    });

    testWidgets('Enter immediately after input sends the visible URL once', (
      tester,
    ) async {
      final bloc = await start(tester);
      const edited = 'https://example.test/new-destination';
      final sent = <String>[];
      when(
        () => _sendRequestUseCase.call(
          config: any(named: 'config'),
          envVars: any(named: 'envVars'),
          cancelHandle: any(named: 'cancelHandle'),
        ),
      ).thenAnswer((call) async {
        final config = call.namedArguments[#config]! as HttpRequestConfigEntity;
        sent.add(config.url);
        return const HttpResponseEntity(
          statusCode: 204,
          body: '',
          headers: {},
          durationMs: 2,
        );
      });
      final field = tester.widget<TextField>(url);
      // A completion followed by Enter in the same input turn.
      field.controller!.text = edited;
      field.onChanged!(edited);
      field.onSubmitted!(edited);
      await tester.pumpAndSettle();
      expect(bloc.state.activeTab!.config.url, edited);
      expect(sent, [edited]);
    });

    testWidgets('a later edit invalidates a pending Enter', (tester) async {
      final bloc = await start(tester);
      final field = tester.widget<TextField>(url);
      const first = 'https://example.test/first';
      const second = 'https://example.test/second';
      field.controller!.text = first;
      field.onChanged!(first);
      field.onSubmitted!(first);
      field.controller!.text = second;
      field.onChanged!(second);
      await tester.pumpAndSettle();
      expect(bloc.state.activeTab!.config.url, second);
      verifyNever(
        () => _sendRequestUseCase.call(
          config: any(named: 'config'),
          envVars: any(named: 'envVars'),
          cancelHandle: any(named: 'cancelHandle'),
        ),
      );
    });

    testWidgets('a queued body change survives a same-turn URL edit', (
      tester,
    ) async {
      final bloc = await start(tester);
      final field = tester.widget<TextField>(url);
      final config = tab.config.copyWith(body: 'latest body');
      bloc.add(UpdateTab(tab.copyWith(config: config)));
      const edited = 'https://example.test/new-destination';
      field.controller!.text = edited;
      field.onChanged!(edited);
      await tester.pump();
      expect(bloc.state.activeTab!.config, config.copyWith(url: edited));
      expect(field.controller!.text, edited);
    });

    testWidgets('a query edit preserves a selection in the untouched host', (
      tester,
    ) async {
      final bloc = await start(tester);
      const selection = TextSelection(baseOffset: 15, extentOffset: 8);
      final controller = tester.widget<TextField>(url).controller!
        ..selection = selection;
      final updated = tab.config.copyWith(url: 'https://example.test/x?q=1');
      bloc.add(UpdateTab(tab.copyWith(config: updated)));
      await tester.pump();
      expect(controller.text, updated.url);
      expect(controller.selection, selection);
    });

    testWidgets('an external replacement clears stale composing text', (
      tester,
    ) async {
      final bloc = await start(tester);
      final controller = tester.widget<TextField>(url).controller!;
      controller.value = controller.value.copyWith(
        composing: const TextRange(start: 8, end: 15),
        selection: const TextSelection.collapsed(offset: 11),
      );
      final updated = tab.config.copyWith(url: 'https://other.test/y');
      bloc.add(UpdateTab(tab.copyWith(config: updated)));
      await tester.pump();
      expect(controller.text, updated.url);
      expect(controller.value.composing, TextRange.empty);
      expect(controller.selection.extentOffset, updated.url.length);
    });
  });

  testWidgets('pressing Enter in the focused URL field sends the request', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 'u10',
      config: HttpRequestConfigEntity(id: 'u10', url: 'https://example.com'),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    final completer = Completer<HttpResponseEntity>();
    when(
      () => _sendRequestUseCase.call(
        config: any(named: 'config'),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).thenAnswer((_) => completer.future);

    await _pump(tester, bloc, 'u10');

    // Focus the URL field, then submit it (what Enter does in a single-line
    // TextField).
    await tester.tap(find.byKey(const ValueKey('url_field')));
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(
      bloc.state.tabs.byId('u10')!.isSending,
      isTrue,
      reason: 'Enter in the URL field must dispatch the same send as SEND',
    );

    completer.completeError(Exception('test-cancel'), StackTrace.current);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('Enter while a send is in flight does not dispatch another', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 'u11',
      config: HttpRequestConfigEntity(id: 'u11', url: 'https://example.com'),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    final completer = Completer<HttpResponseEntity>();
    when(
      () => _sendRequestUseCase.call(
        config: any(named: 'config'),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).thenAnswer((_) => completer.future);

    await _pump(tester, bloc, 'u11');

    await tester.tap(find.byKey(const ValueKey('url_field')));
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(bloc.state.tabs.byId('u11')!.isSending, isTrue);

    // Repeated Enter should keep a live keyboard connection without
    // requiring another tap or dispatching an additional request.
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('url_field')),
    );
    final keptFocus = field.focusNode!.hasPrimaryFocus;
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    final stillEditing =
        field.focusNode!.hasPrimaryFocus && tester.testTextInput.isVisible;

    verify(
      () => _sendRequestUseCase.call(
        config: any(named: 'config'),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).called(1);
    expect(bloc.state.tabs.byId('u11')!.isSending, isTrue);

    completer.completeError(Exception('test-cancel'), StackTrace.current);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(seconds: 11));
    expect(keptFocus, isTrue);
    expect(stillEditing, isTrue);
  });

  testWidgets('Enter in the URL field of a WS tab does not send', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 'u12',
      config: HttpRequestConfigEntity(
        id: 'u12',
        url: 'wss://example.com/socket',
        kind: RequestKind.webSocket,
      ),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    await _pump(tester, bloc, 'u12');

    await tester.tap(find.byKey(const ValueKey('url_field')));
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    verifyNever(
      () => _sendRequestUseCase.call(
        config: any(named: 'config'),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    );
    expect(bloc.state.tabs.byId('u12')!.isSending, isFalse);

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('in-flight spinner drops its track ring (animation visible)', (
    tester,
  ) async {
    // Regression: themes whose progressIndicatorTheme.circularTrackColor is
    // nearly identical to onError (AURIS) made the spinning arc blend into the
    // track, reading as a static ring. The spinner pins backgroundColor to
    // transparent so only the moving arc paints.
    const tab = HttpRequestTabEntity(
      tabId: 'u9',
      config: HttpRequestConfigEntity(id: 'u9', url: 'https://example.com'),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    final completer = Completer<HttpResponseEntity>();
    when(
      () => _sendRequestUseCase.call(
        config: any(named: 'config'),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).thenAnswer((_) => completer.future);

    await _pump(tester, bloc, 'u9');
    await tester.tap(find.byKey(const ValueKey('send')));
    await tester.pump();

    try {
      await _expectSpinnerToPause(tester, bloc);
    } finally {
      // A failed lifecycle assertion must not leave bloc.close awaiting a send.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      completer.completeError(Exception('test-cancel'), StackTrace.current);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump(const Duration(seconds: 11));
    }
  });
}

void _layoutAndAutocompleteTests() {
  testWidgets('CONNECT uses the live variable scope until the tab disappears', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 'socket',
      config: HttpRequestConfigEntity(
        id: 'socket',
        url: 'wss://{{host}}',
        kind: RequestKind.webSocket,
      ),
      collectionNodeId: 'leaf',
    );
    const parent = CollectionNodeEntity(
      id: 'scope',
      name: 'Parent',
      variables: {'host': 'original.invalid'},
      children: [
        CollectionNodeEntity(id: 'leaf', name: 'Leaf', isFolder: false),
      ],
    );
    final collections = _defaultCollectionsBloc();
    when(() => collections.state)
        .thenReturn(CollectionsState(collections: const [parent]));
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);
    await _pump(tester, bloc, tab.tabId, collectionsBloc: collections);
    final variables = tester
        .widget<RealtimeButton>(find.byType(RealtimeButton))
        .activeVars;
    expect(variables()['host'], 'original.invalid');

    // A live tab without a link has no collection scope.
    bloc.add(UpdateTab(tab.copyWith(collectionNodeId: null)));
    await tester.pump();
    expect(variables(), isNot(contains('host')));

    // Keep the existing fallback between removal and the next frame.
    final removed = bloc.stream.firstWhere((state) => state.tabs.isEmpty);
    bloc.add(RemoveTab(tab.tabId));
    await removed;
    expect(variables()['host'], 'original.invalid');
    await tester.pump();
  });

  testWidgets('WS kind shows RealtimeButton (CONNECT) instead of SEND', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 'u4',
      config: HttpRequestConfigEntity(
        id: 'u4',
        url: 'ws://example.com',
        kind: RequestKind.webSocket,
      ),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    await _pump(tester, bloc, 'u4');

    expect(
      find.byKey(const ValueKey('realtime_connect_button')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('send')), findsNothing);

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
    "URL bar re-syncs {{var}} highlighting when the tab's collectionNodeId "
    'changes — regression guard (A8)',
    (tester) async {
      const tab = HttpRequestTabEntity(
        tabId: 'u10',
        config: HttpRequestConfigEntity(
          id: 'u10',
          url: 'https://{{base}}/path',
        ),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);

      const folder = CollectionNodeEntity(
        id: 'folder1',
        name: 'Folder',
        variables: {'base': 'collection.example.com'},
        children: [
          CollectionNodeEntity(id: 'req1', name: 'Req', isFolder: false),
        ],
      );
      final collectionsBloc = MockCollectionsBloc();
      when(() => collectionsBloc.state)
          .thenReturn(CollectionsState(collections: const [folder]));
      when(() => collectionsBloc.stream)
          .thenAnswer((_) => const Stream.empty());

      await _pump(tester, bloc, 'u10', collectionsBloc: collectionsBloc);

      VariableHighlightController urlController() =>
          tester
                  .widget<TextField>(find.byKey(const ValueKey('url_field')))
                  .controller!
              as VariableHighlightController;

      expect(
        urlController().variables.containsKey('base'),
        isFalse,
        reason: 'not linked to the collection yet — base must be unresolved',
      );

      // Simulate save-to-collection: link the tab to the leaf node WITHOUT
      // changing the URL (no EnvironmentsBloc/SettingsBloc/CollectionsBloc
      // change accompanies it).
      final live = bloc.state.tabs.byId('u10')!;
      bloc.add(UpdateTab(live.copyWith(collectionNodeId: 'req1')));
      await tester.pump();

      expect(
        urlController().variables['base'],
        'collection.example.com',
        reason:
            "linking the tab must re-sync highlighting so a folder's "
            '{{var}} resolves without an unrelated env/settings/collections '
            'change',
      );

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets('linked URL and actions stay put through edits and warnings', (
    tester,
  ) async {
    const saved = HttpRequestConfigEntity(
      id: 'url',
      url: 'https://example.org',
    );
    const tab = HttpRequestTabEntity(
      tabId: 'stable',
      collectionNodeId: 'linked',
      config: saved,
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);
    final collections = _defaultCollectionsBloc();
    when(() => collections.state).thenReturn(
      CollectionsState(
        collections: const [
          CollectionNodeEntity(
            id: 'linked',
            name: 'Sample',
            isFolder: false,
            config: saved,
          ),
        ],
      ),
    );
    await _pump(tester, bloc, tab.tabId, collectionsBloc: collections);
    final url = find.byKey(const ValueKey('url_field'));
    final revert = find
        .byKey(const ValueKey('revert_tab_button'))
        .hitTestable();
    final export = find.byKey(const ValueKey('code_export_button'));
    final save = find.byKey(const ValueKey('save_request_button'));
    final before = [
      for (final f in [url, export, save]) tester.getRect(f),
    ];
    void checkStable() {
      expect([
        for (final f in [url, export, save]) tester.getRect(f),
      ], before);
    }

    expect(revert, findsNothing);
    await tester.enterText(url, 'https://example.org/{{missing}}');
    await tester.idle();
    await tester.pump();
    expect(revert, findsOneWidget);
    checkStable();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('unresolved_vars_chip')), findsOneWidget);
    checkStable();
    expect(
      tester.getSemantics(
        find.descendant(of: url, matching: find.byType(EditableText)),
      ),
      isSemantics(
        isTextField: true,
        label: english.requestUrl,
        value: 'https://example.org/{{missing}}',
      ),
    );
    await tester.enterText(url, saved.url);
    await tester.idle();
    await tester.pump();
    expect(revert, findsNothing);
    checkStable();
    await tester.pump(const Duration(seconds: 11));
    checkStable();
  });

  testWidgets('phone URL has its own line and survives a desktop resize', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 'phone',
      config: HttpRequestConfigEntity(id: 'phone'),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.reset);
    await _pump(tester, bloc, tab.tabId);
    final url = find.byKey(const ValueKey('url_field')).hitTestable();
    final send = find.byKey(const ValueKey('send')).hitTestable();
    expect(tester.getSize(url).width, greaterThan(300));
    expect(
      tester.getTopLeft(url).dy,
      greaterThan(tester.getBottomLeft(send).dy),
    );
    const address = 'https://example.com/path';
    await tester.enterText(url, address);
    await tester.pump();
    tester.view.physicalSize = const Size(1200, 800);
    await tester.pump();
    final resized = tester.widget<TextField>(url);
    expect(resized.controller!.text, address);
    expect(resized.focusNode!.hasPrimaryFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.getTopLeft(send).dx, greaterThan(tester.getTopRight(url).dx));
    await tester.pumpAndSettle();
  });

  testWidgets('no overflow', (tester) async {
    const tab = HttpRequestTabEntity(
      tabId: 'u5',
      config: HttpRequestConfigEntity(id: 'u5', url: 'https://example.com'),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    await _pump(tester, bloc, 'u5');

    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 11));
  });

  group('URL autocomplete from history + collections (B4)', () {
    testWidgets(
      'history visibility before accepting a suggestion at large type',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1300, 400);
        tester.platformDispatcher.textScaleFactorTestValue = 1.8;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        const tab = HttpRequestTabEntity(
          tabId: 'draft',
          config: HttpRequestConfigEntity(id: 'draft', method: 'POST'),
        );
        final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
        addTearDown(bloc.close);
        final history = _defaultHistoryBloc([
          for (var i = 0; i < 8; i++)
            HttpRequestConfigEntity(id: 'h$i', url: 'https://api.test/$i'),
        ]);
        await _pump(tester, bloc, tab.tabId, historyBloc: history);
        final field = find.byKey(const ValueKey('url_field'));
        await tester.enterText(field, 'api');
        await tester.pump();
        const last = 'https://api.test/7';
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(find.text(last).hitTestable(), findsOneWidget);
        Scrollable.of(tester.element(find.text(last))).position.jumpTo(0);
        await tester.pump();
        expect(find.text(last).hitTestable(), findsNothing);
        expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isTrue);
        await tester.pump();
        expect(bloc.state.activeTab!.config.url, 'api');
        expect(bloc.state.activeTab!.isSending, isFalse);
        expect(find.text(last).hitTestable(), findsOneWidget);
        expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isTrue);
        await tester.pump();
        await tester.pump();
        expect(bloc.state.activeTab!.config.url, last);
        expect(bloc.state.activeTab!.isSending, isFalse);
        verifyZeroInteractions(_sendRequestUseCase);
        expect(
          tester.widget<TextField>(field).focusNode!.hasPrimaryFocus,
          isTrue,
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets('holding Enter after accepting a URL keeps the draft', (
      tester,
    ) async {
      const tab = HttpRequestTabEntity(
        tabId: 'draft',
        config: HttpRequestConfigEntity(id: 'draft', method: 'POST'),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);
      final history = _defaultHistoryBloc(const [
        HttpRequestConfigEntity(id: 'history', url: 'https://api.test/orders'),
      ]);
      await _pump(tester, bloc, tab.tabId, historyBloc: history);
      final url = find.byKey(const ValueKey('url_field'));
      await tester.enterText(url, 'api');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      const key = LogicalKeyboardKey.enter;
      try {
        await tester.sendKeyDownEvent(key);
        await tester.pumpAndSettle();
        expect(bloc.state.activeTab!.config.url, 'https://api.test/orders');
        expect(await tester.sendKeyRepeatEvent(key), isTrue);
        await tester.pump();
        expect(bloc.state.activeTab!.isSending, isFalse);
        expect(
          tester.widget<TextField>(url).focusNode!.hasPrimaryFocus,
          isTrue,
        );
      } finally {
        await tester.sendKeyUpEvent(key);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 11));
      }
    });

    testWidgets('typing 3+ chars suggests matching history URLs; tapping one '
        'replaces the whole field and updates the tab', (tester) async {
      const tab = HttpRequestTabEntity(
        tabId: 'b4a',
        config: HttpRequestConfigEntity(id: 'b4a'),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);

      final historyBloc = _defaultHistoryBloc(const [
        HttpRequestConfigEntity(id: 'h1', url: 'https://api.dev/users'),
        HttpRequestConfigEntity(id: 'h2', url: 'https://api.dev/orders'),
      ]);

      await _pump(tester, bloc, 'b4a', historyBloc: historyBloc);

      await tester.enterText(find.byKey(const ValueKey('url_field')), 'api');
      await tester.pumpAndSettle();

      expect(find.text('https://api.dev/users'), findsOneWidget);
      expect(find.text('https://api.dev/orders'), findsOneWidget);

      await tester.tap(find.text('https://api.dev/users'));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('url_field')),
      );
      expect(field.controller!.text, 'https://api.dev/users');
      expect(
        bloc.state.tabs.byId('b4a')!.config.url,
        'https://api.dev/users',
        reason: 'accepting must dispatch UpdateTab with the full URL',
      );

      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('saved collection request URLs are suggested too', (
      tester,
    ) async {
      const tab = HttpRequestTabEntity(
        tabId: 'b4b',
        config: HttpRequestConfigEntity(id: 'b4b'),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);

      const folder = CollectionNodeEntity(
        id: 'f1',
        name: 'Folder',
        children: [
          CollectionNodeEntity(
            id: 'r1',
            name: 'Req',
            isFolder: false,
            config: HttpRequestConfigEntity(
              id: 'r1',
              url: 'https://saved.dev/items',
            ),
          ),
        ],
      );
      final collectionsBloc = MockCollectionsBloc();
      when(() => collectionsBloc.state)
          .thenReturn(CollectionsState(collections: const [folder]));
      when(() => collectionsBloc.stream)
          .thenAnswer((_) => const Stream.empty());

      await _pump(tester, bloc, 'b4b', collectionsBloc: collectionsBloc);

      await tester.enterText(find.byKey(const ValueKey('url_field')), 'saved');
      await tester.pumpAndSettle();

      expect(find.text('https://saved.dev/items'), findsOneWidget);

      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('a {{ token keeps variable mode — no URL rows', (tester) async {
      const tab = HttpRequestTabEntity(
        tabId: 'b4c',
        config: HttpRequestConfigEntity(id: 'b4c'),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);

      final historyBloc = _defaultHistoryBloc(const [
        HttpRequestConfigEntity(id: 'h1', url: 'https://guid.dev/api'),
      ]);

      await _pump(tester, bloc, 'b4c', historyBloc: historyBloc);

      await tester.enterText(find.byKey(const ValueKey('url_field')), '{{gu');
      await tester.pumpAndSettle();

      expect(
        find.text(r'$guid'),
        findsOneWidget,
        reason: 'variable mode (dynamic built-ins) must win inside {{',
      );
      expect(find.text('https://guid.dev/api'), findsNothing);

      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('under 3 typed chars there are no URL suggestions', (
      tester,
    ) async {
      const tab = HttpRequestTabEntity(
        tabId: 'b4d',
        config: HttpRequestConfigEntity(id: 'b4d'),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);

      final historyBloc = _defaultHistoryBloc(const [
        HttpRequestConfigEntity(id: 'h1', url: 'https://api.dev/users'),
      ]);

      await _pump(tester, bloc, 'b4d', historyBloc: historyBloc);

      await tester.enterText(find.byKey(const ValueKey('url_field')), 'ap');
      await tester.pumpAndSettle();

      expect(find.text('https://api.dev/users'), findsNothing);

      await tester.pump(const Duration(seconds: 11));
    });
  });
}

void _actionsAndPasteTests() {
  testWidgets('SEND and save tooltips carry platform shortcut hints (macOS)', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;

    const tab = HttpRequestTabEntity(
      tabId: 'tt1',
      collectionNodeId: 'node-1', // linked → "Update Request" face
      config: HttpRequestConfigEntity(id: 'tt1', url: 'https://x.dev'),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    final collections = _defaultCollectionsBloc();
    when(() => collections.state).thenReturn(
      CollectionsState(
        collections: const [
          CollectionNodeEntity(
            id: 'node-1',
            name: 'Linked',
            isFolder: false,
            config: HttpRequestConfigEntity(id: 'tt1', url: 'https://x.dev'),
          ),
        ],
      ),
    );
    await _pump(tester, bloc, 'tt1', collectionsBloc: collections);
    // Reset within the body: the testWidgets invariant check runs before
    // addTearDown, and it forbids a leaked foundation debug override.
    debugDefaultTargetPlatformOverride = null;

    expect(
      find.byTooltip(
        'Send — ${shortcutHint(AppShortcutAction.send, useMeta: true)}',
      ),
      findsOneWidget,
    );
    expect(
      find.byTooltip(
        'Update Request — '
        '${shortcutHint(AppShortcutAction.save, useMeta: true)}',
      ),
      findsOneWidget,
    );

    await tester.pump(const Duration(seconds: 11));
  });

  for (final narrow in [false, true]) {
    testWidgets('Save reflects deletion and Undo, narrow=$narrow', (
      tester,
    ) async {
      const config = HttpRequestConfigEntity(id: 'url', url: 'https://x.dev');
      const tab = HttpRequestTabEntity(
        tabId: 'link',
        collectionNodeId: 'request',
        config: config,
      );
      const linked = CollectionNodeEntity(
        id: 'request',
        name: 'Linked',
        isFolder: false,
        config: config,
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);
      final collections = _defaultCollectionsBloc();
      final changes = StreamController<CollectionsState>.broadcast();
      addTearDown(changes.close);
      var state = CollectionsState(collections: const [linked]);
      when(() => collections.state).thenAnswer((_) => state);
      when(() => collections.stream).thenAnswer((_) => changes.stream);
      await _pump(
        tester,
        bloc,
        tab.tabId,
        collectionsBloc: collections,
        width: narrow ? 450 : null,
      );
      Future<void> expectSave({required bool update}) async {
        if (narrow) {
          await tester.tap(find.byTooltip('More actions'));
          await tester.pumpAndSettle();
          expect(
            find
                .text(update ? 'UPDATE REQUEST' : 'SAVE TO COLLECTION')
                .hitTestable(),
            findsOneWidget,
          );
          await tester.tapAt(const Offset(1, 1));
          await tester.pumpAndSettle();
        } else {
          final button = tester.widget<IconButton>(
            find.byKey(const ValueKey('save_request_button')),
          );
          expect(
            (button.icon as Icon).icon,
            update ? Icons.save_outlined : Icons.save_as_outlined,
          );
          expect(
            button.tooltip,
            startsWith(update ? 'Update Request' : 'Save to Collection'),
          );
        }
      }

      await expectSave(update: true);
      changes.add(state = CollectionsState());
      await tester.idle();
      await tester.pump();
      await expectSave(update: false);
      changes.add(state = CollectionsState(collections: const [linked]));
      await tester.idle();
      await tester.pump();
      await expectSave(update: true);
      expect(bloc.state.activeTab, tab);
    });
  }

  testWidgets(
    'save tooltip spells Ctrl on non-macOS and unlinked face persists',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;

      const tab = HttpRequestTabEntity(
        tabId: 'tt2',
        config: HttpRequestConfigEntity(id: 'tt2', url: 'https://x.dev'),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);

      await _pump(tester, bloc, 'tt2');
      // Reset within the body: the testWidgets invariant check runs before
      // addTearDown, and it forbids a leaked foundation debug override.
      debugDefaultTargetPlatformOverride = null;

      expect(
        find.byTooltip(
          'Send — ${shortcutHint(AppShortcutAction.send, useMeta: false)}',
        ),
        findsOneWidget,
      );
      expect(
        find.byTooltip(
          'Save to Collection — '
          '${shortcutHint(AppShortcutAction.save, useMeta: false)}',
        ),
        findsOneWidget,
      );

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'unresolved-vars chip appears in the URL bar and SEND stays enabled',
    (tester) async {
      const tab = HttpRequestTabEntity(
        tabId: 'uv1',
        config: HttpRequestConfigEntity(id: 'uv1', url: '{{nope}}/x'),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);

      await _pump(tester, bloc, 'uv1');

      expect(
        find.byKey(const ValueKey('unresolved_vars_chip')),
        findsOneWidget,
      );
      final send = tester.widget<ElevatedButton>(
        find.ancestor(
          of: find.byKey(const ValueKey('send')),
          matching: find.byType(ElevatedButton),
        ),
      );
      expect(send.onPressed, isNotNull, reason: 'chip must never block SEND');
      await tester.tap(find.byKey(const ValueKey('unresolved_vars_chip')));
      await tester.pumpAndSettle();
      expect(
        find.text('Open environment editor…').hitTestable(),
        findsOneWidget,
      );

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets('CANCEL face mid-send cancels the in-flight request handle', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 'c1',
      config: HttpRequestConfigEntity(id: 'c1', url: 'https://example.com'),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    final completer = Completer<HttpResponseEntity>();
    NetworkCancelHandle? capturedHandle;
    when(
      () => _sendRequestUseCase.call(
        config: any(named: 'config'),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).thenAnswer((invocation) {
      capturedHandle =
          invocation.namedArguments[#cancelHandle] as NetworkCancelHandle?;
      return completer.future;
    });

    await _pump(tester, bloc, 'c1');

    final anchor = find.byType(ElevatedButton);
    final url = find.byKey(const ValueKey('url_field'));
    final before = tester.getRect(anchor);
    final field = tester.getRect(url);
    expect(
      before.left,
      greaterThan(
        tester.getRect(find.byKey(const ValueKey('save_request_button'))).right,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('send')));
    await tester.pump();
    expect(bloc.state.tabs.byId('c1')!.isSending, isTrue);
    expect(tester.getRect(anchor), before);
    expect(tester.getRect(url), field);
    expect(capturedHandle, isNotNull);
    expect(capturedHandle!.isCancelled, isFalse);

    // Mid-send the button shows the CANCEL face — pressing it must cancel
    // the handle that was passed into the use case.
    await tester.tap(find.byKey(const ValueKey('cancel')).hitTestable());
    await tester.pump();

    expect(
      capturedHandle!.isCancelled,
      isTrue,
      reason: 'CANCEL must dispatch CancelRequest for the in-flight handle',
    );

    completer.completeError(Exception('test-cancel'), StackTrace.current);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
    'code-export button opens GENERATE CODE with the live (re-read) URL',
    (tester) async {
      const tab = HttpRequestTabEntity(
        tabId: 'ce1',
        config: HttpRequestConfigEntity(id: 'ce1', url: 'https://old.dev'),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);

      await _pump(tester, bloc, 'ce1');

      // Edit the URL — UrlBar's buildWhen excludes url edits, so the builder
      // snapshot goes stale. The export must re-read the live tab.
      await tester.enterText(
        find.byKey(const ValueKey('url_field')),
        'https://edited.dev/v2',
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('code_export_button')));
      await tester.pumpAndSettle();

      expect(find.text('GENERATE CODE'), findsOneWidget);
      final snippet = tester.widget<SelectableText>(
        find.byKey(const ValueKey('generated_code_text')),
      );
      expect(
        snippet.data,
        contains('https://edited.dev/v2'),
        reason: 'export must use the live config, not the stale snapshot',
      );

      await tester.tap(find.text('CLOSE'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'layout toggle button dispatches UpdateVerticalLayout with the flipped '
    'value',
    (tester) async {
      const tab = HttpRequestTabEntity(
        tabId: 'lt1',
        config: HttpRequestConfigEntity(id: 'lt1', url: 'https://x.dev'),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);

      final settingsBloc = _defaultSettingsBloc(); // isVerticalLayout: false
      await _pump(tester, bloc, 'lt1', settingsBloc: settingsBloc);

      await tester.tap(find.byTooltip('Vertical Layout'));
      await tester.pump();

      verify(
        () => settingsBloc.add(
          const UpdateVerticalLayout(isVerticalLayout: true),
        ),
      ).called(1);

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets('MCP kind shows the MCP connect button instead of SEND', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 'm1',
      config: HttpRequestConfigEntity(
        id: 'm1',
        url: 'https://mcp.example.com',
        kind: RequestKind.mcp,
      ),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    await _pump(tester, bloc, 'm1');

    expect(find.byKey(const ValueKey('mcp_connect_button')), findsOneWidget);
    expect(find.byKey(const ValueKey('send')), findsNothing);
    expect(find.byKey(const ValueKey('realtime_connect_button')), findsNothing);

    await tester.pump(const Duration(seconds: 11));
  });

  group('narrow-width overflow menu', () {
    testWidgets(
      'collapses code/save/layout buttons; SAVE TO COLLECTION invokes onSave',
      (tester) async {
        const tab = HttpRequestTabEntity(
          tabId: 'n1',
          config: HttpRequestConfigEntity(id: 'n1', url: 'https://x.dev'),
        );
        final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
        addTearDown(bloc.close);

        var saved = false;
        await _pump(tester, bloc, 'n1', width: 520, onSave: () => saved = true);

        // The three wide-layout buttons collapse behind "More actions".
        expect(find.byKey(const ValueKey('code_export_button')), findsNothing);
        expect(find.byKey(const ValueKey('save_request_button')), findsNothing);
        expect(find.byTooltip('More actions'), findsOneWidget);

        await tester.tap(find.byTooltip('More actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('SAVE TO COLLECTION'));
        await tester.pumpAndSettle();

        expect(saved, isTrue, reason: 'overflow SAVE must call onSave');

        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets(
      'GENERATE CODE opens the dialog and the layout entry dispatches '
      'UpdateVerticalLayout',
      (tester) async {
        const tab = HttpRequestTabEntity(
          tabId: 'n2',
          config: HttpRequestConfigEntity(id: 'n2', url: 'https://nrw.dev'),
        );
        final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
        addTearDown(bloc.close);

        final settingsBloc = _defaultSettingsBloc(); // isVerticalLayout: false
        await _pump(tester, bloc, 'n2', width: 520, settingsBloc: settingsBloc);

        await tester.tap(find.byTooltip('More actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('GENERATE CODE'));
        await tester.pumpAndSettle();

        expect(find.text('GENERATE CODE'), findsOneWidget);
        final snippet = tester.widget<SelectableText>(
          find.byKey(const ValueKey('generated_code_text')),
        );
        expect(snippet.data, contains('https://nrw.dev'));

        await tester.tap(find.text('CLOSE'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('More actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('VERTICAL LAYOUT'));
        await tester.pumpAndSettle();

        verify(
          () => settingsBloc.add(
            const UpdateVerticalLayout(isVerticalLayout: true),
          ),
        ).called(1);

        await tester.pump(const Duration(seconds: 11));
      },
    );
  });

  testWidgets('hovering a {{var}} token shows the layered resolution popover '
      '(collection var wins over nothing, env label shown)', (tester) async {
    const tab = HttpRequestTabEntity(
      tabId: 'hp1',
      collectionNodeId: 'req1',
      config: HttpRequestConfigEntity(id: 'hp1', url: 'https://{{base}}/path'),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    const folder = CollectionNodeEntity(
      id: 'folder1',
      name: 'Folder',
      variables: {'base': 'collection.example.com'},
      children: [
        CollectionNodeEntity(id: 'req1', name: 'Req', isFolder: false),
      ],
    );
    final collectionsBloc = MockCollectionsBloc();
    when(() => collectionsBloc.state)
        .thenReturn(CollectionsState(collections: const [folder]));
    when(() => collectionsBloc.stream).thenAnswer((_) => const Stream.empty());

    await _pump(tester, bloc, 'hp1', collectionsBloc: collectionsBloc);

    // Drive the highlight controller's hover callback directly (the same
    // sink the field's token hit-testing feeds) — pointer-positioning over
    // a specific painted token is not reproducible across font rasters.
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('url_field')),
    );
    final controller = field.controller! as VariableHighlightController;
    controller.onVariableEnter!('base', const Offset(200, 40));
    await tester.pump();

    expect(find.text('{{base}}'), findsOneWidget);
    expect(find.text('collection.example.com'), findsOneWidget);

    // Leaving the token schedules the delayed hide.
    controller.onVariableExit!();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('{{base}}'), findsNothing);

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('URL hover invalidates a reveal when only its lock changes '
      'and when the address changes', (tester) async {
    const tab = HttpRequestTabEntity(
      tabId: 'hover',
      config: HttpRequestConfigEntity(id: 'hover', url: '{{base}}/path'),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);
    final settings = _defaultSettingsBloc();
    when(() => settings.state).thenReturn(
      const SettingsState(
        settings: SettingsEntity(activeEnvironmentId: 'synthetic'),
      ),
    );
    final env = EnvironmentEntity(
      id: 'synthetic',
      name: 'Sample',
      variables: const {'base': 'https://example.invalid'},
    );
    final envBloc = _defaultEnvBloc();
    final changes = StreamController<EnvironmentsState>.broadcast();
    addTearDown(changes.close);
    when(() => envBloc.stream).thenAnswer((_) => changes.stream);
    when(() => envBloc.state)
        .thenReturn(EnvironmentsState(environments: [env]));
    await _pump(
      tester,
      bloc,
      tab.tabId,
      settingsBloc: settings,
      envBloc: envBloc,
    );
    final url = find.byKey(const ValueKey('url_field'));
    final field = tester.widget<TextField>(url);
    final controller = field.controller! as VariableHighlightController;
    controller.onVariableEnter!('base', const Offset(200, 40));
    await tester.pump();
    final value = find.text('https://example.invalid').hitTestable();
    expect(value, findsOneWidget);

    // Neither the address nor the highlight map changes when a name is locked.
    final next = EnvironmentsState(
      environments: [
        env.copyWith(secretKeys: {'base'}),
      ],
    );
    when(() => envBloc.state).thenReturn(next);
    changes.add(next);
    await tester.idle(); // Deliver the stream event before the first frame.
    await tester.pump();
    expect(find.byType(VariableHoverPopover), findsNothing);
    controller.onVariableEnter!('base', const Offset(200, 40));
    await tester.pump();
    expect(value, findsNothing);
    await tester.tap(find.byIcon(Icons.visibility).hitTestable());
    await tester.pump();
    expect(value, findsOneWidget);

    final unrelated = EnvironmentsState(
      environments: [
        ...next.environments,
        EnvironmentEntity(id: 'another', name: 'Unrelated'),
      ],
    );
    when(() => envBloc.state).thenReturn(unrelated);
    changes.add(unrelated);
    await tester.idle();
    await tester.pump();
    expect(value, findsOneWidget);

    // A fresh hover cannot inherit the previous reveal even if the portal
    // closes and reopens within the same frame.
    controller.onVariableEnter!('base', const Offset(210, 40));
    await tester.pump();
    expect(value, findsNothing);
    expect(find.byIcon(Icons.visibility).hitTestable(), findsOneWidget);
    controller.text = 'edited';
    await tester.pump();
    expect(find.byType(VariableHoverPopover), findsNothing);
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('curl paste with a JSON body prettifies the body off-thread', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 'cb1',
      config: HttpRequestConfigEntity(id: 'cb1'),
    );
    final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
    addTearDown(bloc.close);

    await _pump(tester, bloc, 'cb1');

    await tester.enterText(
      find.byKey(const ValueKey('url_field')),
      'curl -X POST https://example.com -d \'{"a":1}\'',
    );
    await tester.pump();
    // prettify() hops to a REAL isolate via compute(); fake-async pumps never
    // advance it, so poll under real async until the prettified body lands.
    await tester.runAsync(() async {
      for (var i = 0; i < 100; i++) {
        if (bloc.state.tabs.byId('cb1')!.config.body.contains('\n')) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();

    final updated = bloc.state.tabs.byId('cb1')!.config;
    expect(updated.method, 'POST');
    expect(
      updated.body,
      contains('\n'),
      reason: 'the parsed body must arrive prettified, not single-line',
    );
    expect(updated.body, contains('"a": 1'));

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
    'environment/settings/collections emissions re-sync {{var}} highlighting',
    (tester) async {
      const tab = HttpRequestTabEntity(
        tabId: 'ls1',
        config: HttpRequestConfigEntity(
          id: 'ls1',
          url: 'https://{{base}}/path',
        ),
      );
      final bloc = await _loadedBloc(_repository, _sendRequestUseCase, tab);
      addTearDown(bloc.close);

      final envController = StreamController<EnvironmentsState>.broadcast();
      final settingsController = StreamController<SettingsState>.broadcast();
      final collectionsController =
          StreamController<CollectionsState>.broadcast();
      addTearDown(envController.close);
      addTearDown(settingsController.close);
      addTearDown(collectionsController.close);

      final envBloc = MockEnvironmentsBloc();
      when(() => envBloc.state).thenReturn(const EnvironmentsState());
      when(() => envBloc.stream).thenAnswer((_) => envController.stream);

      final settingsBloc = MockSettingsBloc();
      when(() => settingsBloc.state)
          .thenReturn(const SettingsState(settings: SettingsEntity()));
      when(() => settingsBloc.stream)
          .thenAnswer((_) => settingsController.stream);

      final collectionsBloc = MockCollectionsBloc();
      when(() => collectionsBloc.state).thenReturn(CollectionsState());
      when(() => collectionsBloc.stream)
          .thenAnswer((_) => collectionsController.stream);

      await _pump(
        tester,
        bloc,
        'ls1',
        envBloc: envBloc,
        settingsBloc: settingsBloc,
        collectionsBloc: collectionsBloc,
      );

      VariableHighlightController urlController() =>
          tester
                  .widget<TextField>(find.byKey(const ValueKey('url_field')))
                  .controller!
              as VariableHighlightController;

      expect(urlController().variables.containsKey('base'), isFalse);

      // 1. Environments change: the env now exists, but no active id yet.
      final env = EnvironmentEntity(
        id: 'e1',
        name: 'Dev',
        variables: const {'base': 'env.example.com'},
      );
      final envState = EnvironmentsState(environments: [env]);
      when(() => envBloc.state).thenReturn(envState);
      envController.add(envState);
      await tester.pump();
      expect(
        urlController().variables.containsKey('base'),
        isFalse,
        reason: 'no active environment id yet',
      );

      // 2. Settings change: activating the environment must re-sync.
      const activeSettings = SettingsState(
        settings: SettingsEntity(activeEnvironmentId: 'e1'),
      );
      when(() => settingsBloc.state).thenReturn(activeSettings);
      settingsController.add(activeSettings);
      await tester.pump();
      expect(
        urlController().variables['base'],
        'env.example.com',
        reason: 'activating an environment must re-color the URL tokens',
      );

      // 3. Collections change: the listener re-syncs without breaking the
      // already-resolved env layer.
      final collState = CollectionsState(
        collections: const [CollectionNodeEntity(id: 'f1', name: 'F')],
      );
      when(() => collectionsBloc.state).thenReturn(collState);
      collectionsController.add(collState);
      await tester.pump();
      expect(urlController().variables['base'], 'env.example.com');

      await tester.pump(const Duration(seconds: 11));
    },
  );
}
