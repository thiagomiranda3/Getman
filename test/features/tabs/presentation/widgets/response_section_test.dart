// Widget tests for _ResponseBodyView large-response rendering.
//
// _ResponseBodyView is not exported; we exercise it through ResponseSection
// (which wraps it) with a real TabsBloc fed by a mocked repository and use
// case — the same construction pattern as tabs_bloc_test.dart.

import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/theme/themes/classic/classic_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/scripting/domain/entities/script_error.dart';
import 'package:getman/features/scripting/domain/entities/script_error_kind.dart';
import 'package:getman/features/scripting/domain/entities/script_output.dart';
import 'package:getman/features/scripting/domain/entities/script_phase.dart';
import 'package:getman/features/scripting/domain/entities/script_test_result.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_tree_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/large_response_text_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response_section.dart';
import 'package:mocktail/mocktail.dart';
import 'package:re_editor/re_editor.dart';

import '../../../../support/saved_collections_bloc.dart';

// ---------------------------------------------------------------------------
// Mocks
// ---------------------------------------------------------------------------

class MockTabsRepository extends Mock implements TabsRepository;

class MockSendRequestUseCase extends Mock implements SendRequestUseCase;

class MockSaveSettingsUseCase extends Mock implements SaveSettingsUseCase;

// A MockBloc for TabsBloc so we can seed arbitrary states (including
// isSending: true) without going through LoadTabs (which resets isSending).
class _MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class _FakeTabsEvent extends Fake implements TabsEvent;

class _FakeConfig extends Fake implements HttpRequestConfigEntity;

class _FakePanel extends Fake implements PanelEntity;

// Minimal blocs so the response pane's Compare button (which reads
// CollectionsBloc/HistoryBloc state in its builder) finds them in scope. Seeded
// empty -> no compare targets -> the button renders disabled, which is the
// correct state for these large-response/metadata tests.
class _FakeHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  new() : super(const HistoryState());
}

/// A [SettingsBloc] backed by a no-op save, seeded with [settings].
SettingsBloc _settingsBloc(SettingsEntity settings) {
  final saveUseCase = MockSaveSettingsUseCase();
  when(() => saveUseCase(any())).thenAnswer((_) async {});
  return SettingsBloc(
    saveSettingsUseCase: saveUseCase,
    initialSettings: settings,
  );
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

String _body(int chars) => 'x' * chars;

HttpResponseEntity _okResponse({required String body}) => HttpResponseEntity(
  statusCode: 200,
  body: body,
  headers: const {},
  durationMs: 10,
);

HttpRequestTabEntity _tabWithBody(String tabId, String body) =>
    HttpRequestTabEntity(
      tabId: tabId,
      config: HttpRequestConfigEntity(id: tabId),
      response: HttpResponseEntity(
        statusCode: 200,
        body: body,
        headers: const {},
        durationMs: 10,
      ),
    );

// ---------------------------------------------------------------------------
// Harness
// ---------------------------------------------------------------------------

/// Pumps a [ResponseSection] inside a fully themed [MaterialApp] with a
/// [BlocProvider<TabsBloc>] pre-loaded with `initialTabs`.
///
/// Uses `runAsync` so that the compute isolate's message can land on the
/// Dart event loop while we wait for it.
Future<void> _pump(
  WidgetTester tester, {
  required TabsBloc bloc,
  required String tabId,
  CodeLineEditingController? controller,
  SettingsEntity settings = const SettingsEntity(),
  double? width,
  bool showMetadata = false,
}) async {
  final section = ResponseSection(
    tabId: tabId,
    responseController: controller,
    showMetadata: showMetadata,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: bloc),
            BlocProvider<SettingsBloc>(create: (_) => _settingsBloc(settings)),
            BlocProvider<CollectionsBloc>(
              create: (_) => SavedCollectionsBloc(),
            ),
            BlocProvider<HistoryBloc>(create: (_) => _FakeHistoryBloc()),
          ],
          // A narrow [width] reproduces the squeezed-toolbar overflow: the
          // PRETTY/RAW toggle (left) and the copy/save/compare cluster (right)
          // share one row, and a narrow pane forces the toggle below its
          // intrinsic width.
          child: width == null
              ? section
              : Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(width: width, child: section),
                ),
        ),
      ),
    ),
  );
  // Allow async _syncBody (compute round-trip) to complete.
  // runAsync lets real async IO (isolate messages) settle; pumpAndSettle
  // drains the resulting frame queue.
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 300)),
  );
  await _settleResponseWork(tester);
}

/// Builds a [TabsState] with a single tab whose [isSending] and [response]
/// match the given arguments.  Used to seed a [_MockTabsBloc] without going
/// through [LoadTabs] (which resets isSending to false).
TabsState _sendingState({
  required bool isSending,
  HttpResponseEntity? response,
}) {
  const tabId = 'sending_tab';
  final tab = HttpRequestTabEntity(
    tabId: tabId,
    config: const HttpRequestConfigEntity(id: tabId),
    isSending: isSending,
    response: response,
  );
  final panel = PanelEntity(
    id: 'p1',
    name: 'Panel 1',
    tabs: [tab],
    activeTabId: tabId,
  );
  return TabsState(panels: [panel], activePanelId: 'p1', tabs: [tab]);
}

/// Pumps a [ResponseSection] for a tab in a given [isSending] / [response]
/// state.  Uses classic theme so the pending indicator slot uses the default
/// Shimmer-based widget keyed with
/// `ValueKey('response_pending_indicator')`.
///
/// Uses a fixed `pump` duration instead of `pumpAndSettle` because the
/// Shimmer-based pending indicator animates indefinitely.
Future<void> pumpResponseSection(
  WidgetTester tester, {
  required bool isSending,
  required HttpResponseEntity? response,
}) async {
  const tabId = 'sending_tab';
  final bloc = _MockTabsBloc();
  when(() => bloc.state)
      .thenReturn(_sendingState(isSending: isSending, response: response));
  // No events will be dispatched, so no stream stub is needed.

  final controller = CodeLineEditingController();
  addTearDown(controller.dispose);

  // Use classicTheme so pendingIndicator = _defaultPendingIndicator
  // (keyed with ValueKey('response_pending_indicator')).
  await tester.pumpWidget(
    MaterialApp(
      theme: classicTheme(Brightness.light),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider<TabsBloc>.value(value: bloc),
            BlocProvider<SettingsBloc>(
              create: (_) => _settingsBloc(const SettingsEntity()),
            ),
            BlocProvider<CollectionsBloc>(
              create: (_) => SavedCollectionsBloc(),
            ),
            BlocProvider<HistoryBloc>(create: (_) => _FakeHistoryBloc()),
          ],
          child: ResponseSection(
            tabId: tabId,
            responseController: controller,
            showMetadata: false,
          ),
        ),
      ),
    ),
  );
  // Use pump(duration) not pumpAndSettle: the Shimmer animates forever.
  await tester.pump(const Duration(milliseconds: 100));
}

/// Creates and loads a [TabsBloc] whose active panel contains [tab].
/// Uses [LoadTabs] + a mocked `repository.getPanels` — same pattern as
/// tabs_bloc_test.dart.
Future<TabsBloc> _loadedBloc(
  MockTabsRepository repository,
  MockSendRequestUseCase useCase,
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
  // Wait until loading finishes.
  await bloc.stream.firstWhere((s) => !s.isLoading && s.tabs.isNotEmpty);
  return bloc;
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------

// Isolate messages need real event-loop turns; fake-time pumpAndSettle alone
// cannot complete formatting followed by the viewer's background chunk index.
Future<void> _settleResponseWork(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        find.text('FORMATTING…').evaluate().isEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

void main() {
  late MockTabsRepository repository;
  late MockSendRequestUseCase sendRequestUseCase;

  setUpAll(() {
    registerFallbackValue(_FakeConfig());
    registerFallbackValue(_FakePanel());
    registerFallbackValue(_FakeTabsEvent());
    registerFallbackValue(
      const HttpRequestTabEntity(
        tabId: 'fallback',
        config: HttpRequestConfigEntity(id: 'fallback'),
      ),
    );
    registerFallbackValue(const SettingsEntity());
  });

  setUp(() {
    repository = MockTabsRepository();
    sendRequestUseCase = MockSendRequestUseCase();
    when(() => repository.saveTabs(any())).thenAnswer((_) async {});
    when(() => repository.putTab(any())).thenAnswer((_) async {});
    when(() => repository.deleteTabs(any())).thenAnswer((_) async {});
    when(() => repository.saveTabOrder(any())).thenAnswer((_) async {});
    when(() => repository.putPanel(any())).thenAnswer((_) async {});
    when(() => repository.deletePanels(any())).thenAnswer((_) async {});
    when(() => repository.savePanelMeta(any(), any())).thenAnswer((_) async {});
  });

  // -------------------------------------------------------------------------
  testWidgets('unmounted BODY releases its document before the next reply', (
    tester,
  ) async {
    const tabId = 'leave-body';
    final first = _tabWithBody(tabId, 'old line\n' * 20000);
    var state = TabsState(tabs: [first]);
    final stream = StreamController<TabsState>.broadcast();
    addTearDown(stream.close);
    final bloc = _MockTabsBloc();
    when(() => bloc.state).thenAnswer((_) => state);
    when(() => bloc.stream).thenAnswer((_) => stream.stream);
    await _pump(tester, bloc: bloc, tabId: tabId);

    final body = find.byType(ResponseBodyView, skipOffstage: false);
    final original = tester.widget<ResponseBodyView>(body).responseController;
    expect(original.codeLines.length, 20001);
    await tester.tap(find.text('HEADERS'));
    await tester.pumpAndSettle();
    expect(body, findsNothing);
    // An evicted page must not hold on to the old editor while HEADERS
    // remains selected. A disposed ChangeNotifier rejects new listeners.
    expect(() => original.addListener(() {}), throwsFlutterError);

    state = TabsState(tabs: [_tabWithBody(tabId, 'current')]);
    stream.add(state);
    await tester.pump();
    expect(body, findsNothing);
    await tester.tap(find.text('BODY'));
    await _settleResponseWork(tester);
    final active = tester.widget<ResponseBodyView>(body).responseController;
    expect(active, isNot(same(original)));
    expect(active.text, 'current');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the first response hint asks for a URL before suggesting Send', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 'blank',
      config: HttpRequestConfigEntity(id: 'request'),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);
    await _pump(tester, bloc: bloc, tabId: tab.tabId, controller: controller);
    final hint = find.text('Enter a URL or paste a cURL command.');
    final send = find.text('Send request');
    final themedTitle = find.text('HIT SEND TO GET A RESPONSE');
    expect(hint.hitTestable(), findsOneWidget);
    expect(themedTitle, findsNothing);
    expect(send, findsNothing);

    Future<void> edit(String url) async {
      final current = bloc.state.activeTab!;
      bloc.add(
        UpdateTab(current.copyWith(config: current.config.copyWith(url: url))),
      );
      await tester.idle();
      await tester.pump();
    }

    await edit('https://example.invalid');
    expect(hint, findsNothing);
    expect(themedTitle.hitTestable(), findsOneWidget);
    expect(send.hitTestable(), findsOneWidget);
    final label = tester.widget<Text>(send);
    await edit('https://example.invalid/path');
    expect(tester.widget<Text>(send), same(label));
    await edit('   ');
    expect(hint.hitTestable(), findsOneWidget);
    expect(themedTitle, findsNothing);
    expect(send, findsNothing);
    verifyZeroInteractions(sendRequestUseCase);
  });

  for (final captured in [false, true]) {
    testWidgets(
      'history makes capture explicit without another send ($captured)',
      (tester) async {
        const result = HttpResponseEntity(
          statusCode: 201,
          headers: {},
          durationMs: 3,
          body: 'order created',
        );
        final tab = HttpRequestTabEntity(
          tabId: 'saved',
          config: const HttpRequestConfigEntity(id: 'fresh'),
          response: captured ? result : null,
          viewedHistoryEntryId: 'history',
        );
        final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
        addTearDown(bloc.close);
        final controller = CodeLineEditingController();
        addTearDown(controller.dispose);
        await _pump(
          tester,
          bloc: bloc,
          tabId: tab.tabId,
          controller: controller,
          showMetadata: true,
        );
        if (captured) {
          expect(
            find.byKey(const ValueKey('response_context')),
            findsOneWidget,
          );
          expect(
            find.byTooltip(
              'Saved in History. Opening this tab did not send a request.',
            ),
            findsOneWidget,
          );
          expect(controller.text, 'order created');
        } else {
          expect(
            find.text('No response was saved with this history entry.'),
            findsOneWidget,
          );
        }
        verifyZeroInteractions(sendRequestUseCase);
      },
    );
  }

  // Test 1: Large body → banner + virtualized text, no CodeEditor
  // -------------------------------------------------------------------------
  testWidgets(
    'response over threshold shows banner and virtualized text, not CodeEditor',
    (tester) async {
      const tabId = 'tab1';
      final body = _body(kLargeResponseViewerChars + 1);
      final tab = _tabWithBody(tabId, body);
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);

      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);

      await _pump(tester, bloc: bloc, tabId: tabId, controller: controller);

      // Banner must be present.
      expect(find.textContaining('LARGE RESPONSE'), findsOneWidget);
      expect(find.textContaining('HIGHLIGHTING DISABLED'), findsOneWidget);

      // Virtualized plain text must be present.
      expect(find.byType(LargeResponseTextView), findsOneWidget);

      // The re_editor CodeEditor must NOT be present.
      expect(find.byType(CodeEditor), findsNothing);
    },
  );

  // -------------------------------------------------------------------------
  // Test 2: Body over preview limit is truncated; SHOW FULL reveals the rest
  // -------------------------------------------------------------------------
  testWidgets(
    'body over preview limit is truncated until SHOW FULL is tapped',
    (tester) async {
      const tabId = 'tab2';
      // Exceed both thresholds: body > viewer threshold, and body > preview
      // limit.
      final body = _body(kLargeResponseViewerChars + 1024);
      final tab = _tabWithBody(tabId, body);
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);

      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);

      await _pump(tester, bloc: bloc, tabId: tabId, controller: controller);

      // Before SHOW FULL: truncated text is rendered.
      final selectableTextBefore = tester.widget<LargeResponseTextView>(
        find.byType(LargeResponseTextView),
      );
      expect(
        selectableTextBefore.text.length,
        lessThanOrEqualTo(kLargeResponsePreviewChars),
      );

      // SHOW FULL button must be present.
      expect(find.text('SHOW FULL'), findsOneWidget);

      // Tap SHOW FULL.
      await tester.tap(find.text('SHOW FULL'));
      await _settleResponseWork(tester);

      // After SHOW FULL: full body length is rendered.
      final selectableTextAfter = tester.widget<LargeResponseTextView>(
        find.byType(LargeResponseTextView),
      );
      expect(selectableTextAfter.text.length, equals(body.length));

      // SHOW FULL button gone after full body is shown.
      expect(find.text('SHOW FULL'), findsNothing);
    },
  );

  // -------------------------------------------------------------------------
  // Test 3: PRETTIFY ANYWAY switches to editor path (CodeEditor appears)
  // -------------------------------------------------------------------------
  testWidgets('tapping PRETTIFY ANYWAY shows the CodeEditor', (tester) async {
    const tabId = 'tab3';
    final body = _body(kLargeResponseViewerChars + 1);
    final tab = _tabWithBody(tabId, body);
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);

    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);

    await _pump(tester, bloc: bloc, tabId: tabId, controller: controller);

    // Sanity: we start in large mode.
    expect(find.byType(LargeResponseTextView), findsOneWidget);
    expect(find.byType(CodeEditor), findsNothing);

    // Tap PRETTIFY ANYWAY.
    expect(find.text('PRETTIFY ANYWAY'), findsOneWidget);
    await tester.tap(find.text('PRETTIFY ANYWAY'));
    // runAsync lets the compute isolate message land before we pump frames.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await _settleResponseWork(tester);

    // After opt-in: CodeEditor should be visible.
    expect(find.byType(CodeEditor), findsOneWidget);

    // The virtualized plain-text viewer should be gone.
    expect(find.byType(LargeResponseTextView), findsNothing);
  });

  // -------------------------------------------------------------------------
  // Test 3b: alwaysPrettifyLargeResponses auto-shows the editor for big bodies
  // -------------------------------------------------------------------------
  testWidgets(
    'alwaysPrettifyLargeResponses renders the CodeEditor for a large body',
    (tester) async {
      const tabId = 'tab3b';
      // A large but valid JSON body (over the 512 KiB viewer threshold).
      final body = '[${List.filled(200000, '"x"').join(',')}]';
      expect(body.length, greaterThan(kLargeResponseViewerChars));
      final tab = _tabWithBody(tabId, body);
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);

      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);

      await _pump(
        tester,
        bloc: bloc,
        tabId: tabId,
        controller: controller,
        settings: const SettingsEntity(alwaysPrettifyLargeResponses: true),
      );

      // Editor is shown (auto opt-in), not the virtualized plain-text viewer.
      expect(find.byType(CodeEditor), findsOneWidget);
      expect(find.byType(LargeResponseTextView), findsNothing);
      // The banner still reports the size, now flagged as highlighting enabled.
      expect(find.textContaining('HIGHLIGHTING ENABLED'), findsOneWidget);
      // No opt-in button needed anymore.
      expect(find.text('PRETTIFY ANYWAY'), findsNothing);
    },
  );

  // -------------------------------------------------------------------------
  // Test 4: Small response renders the editor directly (no banner)
  // -------------------------------------------------------------------------
  testWidgets(
    'small response renders CodeEditor directly with no large-mode banner',
    (tester) async {
      const tabId = 'tab4';
      const body = '{"ok": true}';
      final tab = _tabWithBody(tabId, body);
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);

      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);

      await _pump(tester, bloc: bloc, tabId: tabId, controller: controller);

      // CodeEditor must be present.
      expect(find.byType(CodeEditor), findsOneWidget);

      // No banner, no large-response viewer.
      expect(find.textContaining('LARGE RESPONSE'), findsNothing);
      expect(find.byType(LargeResponseTextView), findsNothing);
    },
  );

  // -------------------------------------------------------------------------
  // Test 5: small response exposes the Pretty/Raw toggle and stays an editor
  // -------------------------------------------------------------------------
  testWidgets('small response shows the Pretty/Raw toggle', (tester) async {
    const tabId = 'tab5';
    final tab = _tabWithBody(tabId, '{"ok":true}');
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);

    await _pump(tester, bloc: bloc, tabId: tabId, controller: controller);

    expect(find.text('PRETTY'), findsOneWidget);
    expect(find.text('RAW'), findsOneWidget);

    await tester.tap(find.text('RAW'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await _settleResponseWork(tester);

    // Still an editor after switching to raw.
    expect(find.byType(CodeEditor), findsOneWidget);
  });

  testWidgets('TREE toggle renders a collapsible JSON tree', (tester) async {
    const tabId = 'tab5b';
    final tab = _tabWithBody(tabId, '{"ok":true}');
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);

    await _pump(tester, bloc: bloc, tabId: tabId, controller: controller);
    // Let the async body decode complete so TREE becomes available.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await _settleResponseWork(tester);

    expect(find.text('TREE'), findsOneWidget);
    await tester.tap(find.text('TREE'));
    await _settleResponseWork(tester);

    expect(find.byType(JsonTreeView), findsOneWidget);
    expect(find.text('ok'), findsOneWidget);
  });

  testWidgets('copy button puts the body on the clipboard and shows feedback', (
    tester,
  ) async {
    const tabId = 'tabCopy';
    final tab = _tabWithBody(tabId, '{"ok":true}');
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);

    await _pump(tester, bloc: bloc, tabId: tabId, controller: controller);

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.tap(find.byTooltip('Copy response'));
    await tester.pump();

    expect(copied, isNotNull);
    expect(copied, contains('"ok"'));
    final check = find.descendant(
      of: find.byTooltip('Copy response'),
      matching: find.byIcon(Icons.check),
    );
    expect(check.hitTestable(), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('save-to-file button is shown next to copy', (tester) async {
    const tabId = 'tabSave';
    final tab = _tabWithBody(tabId, '{"ok":true}');
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);

    await _pump(tester, bloc: bloc, tabId: tabId, controller: controller);

    expect(find.byTooltip('Save response to file'), findsOneWidget);
    expect(find.byTooltip('Copy response'), findsOneWidget);
  });

  // -------------------------------------------------------------------------
  // Test 6: COOKIES tab lists cookies parsed from the set-cookie header
  // -------------------------------------------------------------------------
  testWidgets('COOKIES tab lists parsed cookies', (tester) async {
    const tabId = 'tab6';
    const tab = HttpRequestTabEntity(
      tabId: tabId,
      config: HttpRequestConfigEntity(id: tabId),
      response: HttpResponseEntity(
        statusCode: 200,
        body: '{"ok":true}',
        headers: {'set-cookie': 'sid=abc123; Path=/; HttpOnly'},
        durationMs: 5,
      ),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);

    await _pump(tester, bloc: bloc, tabId: tabId, controller: controller);

    await tester.tap(find.text('COOKIES'));
    await _settleResponseWork(tester);

    expect(find.text('sid'), findsOneWidget);
  });

  // -------------------------------------------------------------------------
  // Test 7: the SIZE metadata item renders when metadata is shown
  // -------------------------------------------------------------------------
  testWidgets('SIZE appears in the metadata row', (tester) async {
    const tabId = 'tab7';
    final tab = _tabWithBody(tabId, '{"ok":true}');
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: bloc),
              BlocProvider<SettingsBloc>(
                create: (_) => _settingsBloc(const SettingsEntity()),
              ),
              BlocProvider<CollectionsBloc>(
                create: (_) => SavedCollectionsBloc(),
              ),
              BlocProvider<HistoryBloc>(create: (_) => _FakeHistoryBloc()),
            ],
            child: ResponseSection(
              tabId: tabId,
              responseController: controller,
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await _settleResponseWork(tester);

    expect(find.text('SIZE: '), findsOneWidget);
  });

  // -------------------------------------------------------------------------
  // Test 7b (G2): time-travel between VALUE-EQUAL responses must not be
  // swallowed by ResponseSection's buildWhen — the viewed-entry id is the only
  // thing that changes, and the timeline badge must still flip to #2.
  // -------------------------------------------------------------------------
  testWidgets(
    'picking a history entry value-equal to the latest still flips the '
    'HISTORY badge (viewedHistoryEntryId in buildWhen)',
    (tester) async {
      const tabId = 'tab7b';
      const same = HttpResponseEntity(
        statusCode: 200,
        body: '{"ok":true}',
        headers: {},
        durationMs: 7,
      );
      final head = ResponseHistoryEntry(
        id: 'eq-head',
        response: same,
        capturedAt: DateTime(2024, 1, 2).millisecondsSinceEpoch,
      );
      final older = ResponseHistoryEntry(
        id: 'eq-older',
        response: same,
        capturedAt: DateTime(2024).millisecondsSinceEpoch,
      );
      final tab = HttpRequestTabEntity(
        tabId: tabId,
        config: const HttpRequestConfigEntity(id: tabId),
        response: same,
        responseHistory: [head, older],
      );
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);

      // Metadata row shown (default showMetadata: true) — it hosts the
      // timeline.
      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: Scaffold(
            body: MultiBlocProvider(
              providers: [
                BlocProvider.value(value: bloc),
                BlocProvider<SettingsBloc>(
                  create: (_) => _settingsBloc(const SettingsEntity()),
                ),
                BlocProvider<CollectionsBloc>(
                  create: (_) => SavedCollectionsBloc(),
                ),
                BlocProvider<HistoryBloc>(create: (_) => _FakeHistoryBloc()),
              ],
              child: ResponseSection(
                tabId: tabId,
                responseController: controller,
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await _settleResponseWork(tester);
      expect(find.text('HISTORY'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('response_history_button')));
      await _settleResponseWork(tester);
      await tester.tap(find.textContaining('#2'));
      await tester.pump(); // dismiss starts
      await tester.pump(); // first frame after the bloc emission

      // Value-equal responses: without viewedHistoryEntryId in the entity
      // props AND in ResponseSection.buildWhen this badge never flipped.
      expect(find.text('HISTORY: #2'), findsOneWidget);
      await _settleResponseWork(tester);
      for (final label in ['TESTS', 'CONSOLE']) {
        await tester.tap(find.text(label));
        await _settleResponseWork(tester);
        expect(
          find.text('Return to Latest to see script results.'),
          findsOneWidget,
        );
      }
      await tester.tap(find.byKey(const ValueKey('response_history_button')));
      await _settleResponseWork(tester);
      await tester.tap(find.text('Latest'));
      await _settleResponseWork(tester);
      expect(
        find.text('Return to Latest to see script results.'),
        findsNothing,
      );
      expect(bloc.state.activeTab!.viewedHistoryEntryId, isNull);

      // Drain the bloc's 10s debounced-save timer before teardown.
      await tester.pump(const Duration(seconds: 11));
    },
  );

  // -------------------------------------------------------------------------
  // Test 8: TESTS tab renders assertion results, a summary, and captures
  // -------------------------------------------------------------------------
  testWidgets('TESTS tab shows script test results and summary', (
    tester,
  ) async {
    const tabId = 'tab8';
    final tab = HttpRequestTabEntity(
      tabId: tabId,
      config: const HttpRequestConfigEntity(id: tabId),
      response: const HttpResponseEntity(
        statusCode: 200,
        body: '{}',
        headers: {},
        durationMs: 5,
      ),
      scriptExecutionResult: ExecuteRequestResult(
        postResponse: ScriptOutput(
          tests: const [
            ScriptTestResult(
              id: '1',
              name: 'status = 200',
              phase: ScriptPhase.postResponse,
              passed: true,
            ),
            ScriptTestResult(
              id: '2',
              name: 'status = 201',
              phase: ScriptPhase.postResponse,
              passed: false,
              message: 'Expected 201',
            ),
          ],
        ),
      ),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);

    await _pump(tester, bloc: bloc, tabId: tabId, controller: controller);

    await tester.tap(find.text('TESTS'));
    await _settleResponseWork(tester);

    expect(find.text('1/2 passed'), findsOneWidget);
    expect(find.textContaining('POST-RESPONSE: status = 200'), findsOneWidget);
    expect(find.textContaining('POST-RESPONSE: status = 201'), findsOneWidget);
    expect(find.text('Expected 201'), findsOneWidget);
  });

  // -------------------------------------------------------------------------
  // Test 9: a narrow response pane must not overflow the BODY toolbar
  // (the PRETTY/RAW toggle + copy/save/compare cluster share one row).
  // -------------------------------------------------------------------------
  testWidgets('narrow response pane does not overflow the PRETTY/RAW toggle', (
    tester,
  ) async {
    const tabId = 'tab9';
    // A small (sub-threshold) body keeps the BODY tab in small mode, where
    // the PRETTY/RAW toggle row lives.
    final tab = _tabWithBody(tabId, '{"a":1}');
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);

    await _pump(
      tester,
      bloc: bloc,
      tabId: tabId,
      controller: controller,
      width: 240,
    );

    // The toggle is present...
    expect(find.byKey(const ValueKey('body_toggle_PRETTY')), findsOneWidget);
    expect(find.byKey(const ValueKey('body_toggle_RAW')), findsOneWidget);
    // ...and nothing in the squeezed toolbar overflowed.
    expect(tester.takeException(), isNull);
  });

  // Test 9b: dragging the splitter past the point where the toggle and the
  // action cluster collide must reflow (toggle/cluster onto separate lines,
  // segments/icons onto separate lines) rather than throw a RenderFlex
  // overflow. 80px is narrower than the toggle's own intrinsic width.
  testWidgets(
    'extremely narrow response pane reflows the BODY toolbar without overflow',
    (tester) async {
      const tabId = 'tab9b';
      final tab = _tabWithBody(tabId, '{"a":1}');
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);

      await _pump(
        tester,
        bloc: bloc,
        tabId: tabId,
        controller: controller,
        width: 80,
      );

      expect(find.byKey(const ValueKey('body_toggle_PRETTY')), findsOneWidget);
      expect(find.byKey(const ValueKey('body_toggle_RAW')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  // -------------------------------------------------------------------------
  // Test 10: keeps the previous response visible while re-sending
  // -------------------------------------------------------------------------
  testWidgets('keeps the previous response visible while re-sending', (
    tester,
  ) async {
    // tab.isSending == true AND tab.response != null
    await pumpResponseSection(
      tester,
      isSending: true,
      response: _okResponse(body: 'PREVIOUS'),
    );
    // The response body editor must be visible — CodeEditor is the
    // canvas-based widget that re_editor uses; text inside it is not
    // discoverable via find.text, but its presence proves the response pane
    // is shown rather than the pending indicator.
    // CodeEditor's presence proves the response pane is shown.
    expect(find.byType(CodeEditor), findsOneWidget);
    // The themed pending/skeleton indicator must NOT replace it.
    expect(
      find.byKey(const ValueKey('response_pending_indicator')),
      findsNothing,
    );
  });

  testWidgets('stopping a post script keeps the status and body on screen', (
    tester,
  ) async {
    const received = HttpResponseEntity(
      statusCode: 201,
      body: 'created',
      headers: {},
      durationMs: 4,
    );
    const tab = HttpRequestTabEntity(
      tabId: 'created',
      config: HttpRequestConfigEntity(id: 'create', method: 'POST'),
      response: received,
      isSending: true,
      scriptExecutionPhase: ScriptExecutionPhase.postResponse,
      scriptExecutionResult: ExecuteRequestResult(response: received),
    );
    var state = const TabsState(tabs: [tab]);
    final stream = StreamController<TabsState>.broadcast();
    addTearDown(stream.close);
    final bloc = _MockTabsBloc();
    when(() => bloc.state).thenAnswer((_) => state);
    when(() => bloc.stream).thenAnswer((_) => stream.stream);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);
    await _pump(
      tester,
      bloc: bloc,
      tabId: tab.tabId,
      controller: controller,
      showMetadata: true,
    );
    expect(controller.text, 'created');
    expect(find.text('201').hitTestable(), findsOneWidget);
    expect(find.text('Previous response'), findsNothing);
    expect(find.byTooltip('Running post-response script'), findsOneWidget);
    final status = tester.getRect(find.text('201'));
    state = TabsState(
      tabs: [
        tab.copyWith(
          isSending: false,
          scriptExecutionPhase: ScriptExecutionPhase.idle,
          scriptExecutionResult: const ExecuteRequestResult(
            response: received,
            cancelled: true,
          ),
        ),
      ],
    );
    stream.add(state);
    await tester.idle();
    await tester.pump();
    const detail = 'Response received. Post-response script stopped.';
    expect(find.byTooltip(detail), findsOneWidget);
    expect(tester.getRect(find.text('201')), status);
    expect(controller.text, 'created');
    expect(find.text('CANCELLED'), findsNothing);
    await tester.tap(find.text('CONSOLE'));
    await tester.pumpAndSettle();
    expect(find.text(detail).hitTestable(), findsOneWidget);
    expect(find.text('CANCELLED'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('preserves the selected response tab across another send', (
    tester,
  ) async {
    const tabId = 'resend';
    final tab = _tabWithBody(tabId, 'PREVIOUS').copyWith(executionId: 'first');
    var state = TabsState(tabs: [tab]);
    final stream = StreamController<TabsState>.broadcast();
    addTearDown(stream.close);
    final bloc = _MockTabsBloc();
    when(() => bloc.state).thenAnswer((_) => state);
    when(() => bloc.stream).thenAnswer((_) => stream.stream);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);
    await _pump(tester, bloc: bloc, tabId: tabId, controller: controller);
    await tester.tap(find.text('HEADERS'));
    await tester.pumpAndSettle();
    final tabs = DefaultTabController.of(
      tester.element(find.byType(TabBarView)),
    );
    expect(tabs.index, 1);

    final sending = tab.copyWith(
      executionId: 'second',
      isSending: true,
      scriptExecutionPhase: ScriptExecutionPhase.network,
    );
    state = TabsState(tabs: [sending]);
    stream.add(state);
    await tester.pump();
    expect(
      DefaultTabController.of(tester.element(find.byType(TabBarView))).index,
      1,
      reason: 'Sending must keep the selected HEADERS tab visible.',
    );
    expect(find.text('NO RESPONSE HEADERS').hitTestable(), findsOneWidget);

    state = TabsState(
      tabs: [
        sending.copyWith(
          isSending: false,
          response: _okResponse(body: 'NEXT'),
          scriptExecutionPhase: ScriptExecutionPhase.idle,
          scriptExecutionResult: const ExecuteRequestResult(),
        ),
      ],
    );
    stream.add(state);
    await tester.pump();
    expect(
      DefaultTabController.of(tester.element(find.byType(TabBarView))),
      same(tabs),
      reason:
          'A successful response must preserve the response tab controller.',
    );
    expect(tabs.index, 1);
    expect(find.text('NO RESPONSE HEADERS').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('each new script failure opens CONSOLE from selected HEADERS', (
    tester,
  ) async {
    const tabId = 'repeated-script-failure';
    var tab = _tabWithBody(tabId, 'PREVIOUS');
    var state = TabsState(tabs: [tab]);
    final stream = StreamController<TabsState>.broadcast();
    addTearDown(stream.close);
    final bloc = _MockTabsBloc();
    when(() => bloc.state).thenAnswer((_) => state);
    when(() => bloc.stream).thenAnswer((_) => stream.stream);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);
    await _pump(tester, bloc: bloc, tabId: tabId, controller: controller);

    const failure = ExecuteRequestResult(
      error: ScriptError(
        kind: ScriptErrorKind.runtime,
        phase: ScriptPhase.preRequest,
        message: 'Preparation stopped',
        line: 2,
      ),
    );
    final diagnostic = find.text(
      'PRE-REQUEST: runtime at line 2: Preparation stopped',
    );
    for (final executionId in ['first-failure', 'second-failure']) {
      // A user can leave the previous failure's CONSOLE for HEADERS before
      // retrying; the next failure must reveal its diagnostic again.
      await tester.tap(find.text('HEADERS'));
      await tester.pumpAndSettle();
      expect(find.text('NO RESPONSE HEADERS').hitTestable(), findsOneWidget);
      expect(diagnostic.hitTestable(), findsNothing);

      tab = tab.copyWith(
        executionId: executionId,
        isSending: true,
        scriptExecutionPhase: ScriptExecutionPhase.preRequest,
        scriptExecutionResult: null,
      );
      state = TabsState(tabs: [tab]);
      stream.add(state);
      await tester.pump();

      // The real pipeline emits the failed stage while the send is still
      // active. Assert this first frame before its final completion emission.
      tab = tab.copyWith(scriptExecutionResult: failure);
      state = TabsState(tabs: [tab]);
      stream.add(state);
      await tester.pump();
      expect(diagnostic.hitTestable(), findsOneWidget);
      expect(find.text('NO RESPONSE HEADERS').hitTestable(), findsNothing);

      tab = tab.copyWith(
        isSending: false,
        scriptExecutionPhase: ScriptExecutionPhase.idle,
      );
      state = TabsState(tabs: [tab]);
      stream.add(state);
      await tester.pump();
      expect(diagnostic.hitTestable(), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  // -------------------------------------------------------------------------
  // Test 11: shows the pending indicator when sending with no prior response
  // -------------------------------------------------------------------------
  testWidgets(
    'shows the pending indicator while sending with no previous response',
    (tester) async {
      await pumpResponseSection(tester, isSending: true, response: null);
      final placeholder = find.byKey(
        const ValueKey('response_pending_indicator'),
      );
      expect(
        placeholder,
        findsNothing,
        reason: 'A quick send should not flash a skeleton',
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(placeholder, findsOneWidget);
    },
  );
}
