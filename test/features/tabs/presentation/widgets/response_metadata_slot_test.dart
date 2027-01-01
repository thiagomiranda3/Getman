// Widget tests for the statusBadge / metric component slots as routed from
// ResponseSection. Verifies that the default slot implementations produce the
// correct label text ("STATUS: ", "TIME: ", "SIZE: ") and status-code value,
// with no exceptions, using a real brutalist theme (which uses
// defaultAppComponents).

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/request_inspection.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/history/domain/usecases/history_usecases.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/execute_request_use_case.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/request_input.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_summary.dart';
import 'package:getman/features/tabs/presentation/widgets/response_section.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';
import 'package:re_editor/re_editor.dart';

import '../../../../support/saved_collections_bloc.dart';
import '../../support/script_execution_harness.dart';

// ---------------------------------------------------------------------------
// Mocks
// ---------------------------------------------------------------------------

class _Journal extends Mock implements RequestJournal;

class _RecordHistory extends Mock implements AddToHistoryUseCase;

class _Tabs extends Mock implements TabsBloc;

class MockTabsRepository extends Mock implements TabsRepository;

class MockSendRequestUseCase extends Mock implements SendRequestUseCase;

class MockSaveSettingsUseCase extends Mock implements SaveSettingsUseCase;

class _FakeConfig extends Fake implements HttpRequestConfigEntity;

class _FakePanel extends Fake implements PanelEntity;

class _FakeHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  new() : super(const HistoryState());
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

SettingsBloc _settingsBloc() {
  final saveUseCase = MockSaveSettingsUseCase();
  when(() => saveUseCase(any())).thenAnswer((_) async {});
  return SettingsBloc(
    saveSettingsUseCase: saveUseCase,
    initialSettings: const SettingsEntity(),
  );
}

/// Creates and loads a [TabsBloc] whose active panel contains [tab].
Future<TabsBloc> _loadedBloc(
  MockTabsRepository repository,
  SendRequestUseCase useCase,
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

const _created = HttpResponseEntity(
  statusCode: 201,
  body: 'created',
  headers: {},
  durationMs: 4,
);
const _accepted = HttpResponseEntity(
  statusCode: 202,
  body: 'accepted',
  headers: {},
  durationMs: 10,
);
const _historyTab = HttpRequestTabEntity(
  tabId: 'history',
  config: HttpRequestConfigEntity(
    id: 'history',
    method: 'POST',
    url: 'https://example.invalid/check',
    headers: {'X-Code': r'{{$prompt:OTP}}'},
  ),
  response: _created,
  viewedHistoryEntryId: 'older',
  responseHistory: [
    ResponseHistoryEntry(id: 'latest', capturedAt: 2, response: _accepted),
    ResponseHistoryEntry(id: 'older', capturedAt: 1, response: _created),
  ],
);

Future<void> _interruptPost(
  WidgetTester tester,
  MockTabsRepository repository,
) async {
  final harness = ScriptExecutionHarness();
  final history = _RecordHistory();
  final send = SendRequestUseCase(
    tabsRepository: repository,
    addToHistoryUseCase: history,
    getSettingsUseCase: () async => const SettingsEntity(),
  );
  final execute = ExecuteRequestUseCase(
    sendRequest: send,
    runtime: harness.runtime,
    environments: harness.environment,
    trust: harness.trust,
    registry: harness.registry,
  );
  const tab = _historyTab;
  final tabs = await _loadedBloc(repository, send, tab, execute: execute);
  addTearDown(tabs.close);
  final settings = _settingsBloc();
  addTearDown(settings.close);
  final filter = FocusNode();
  addTearDown(filter.dispose);
  final controller = CodeLineEditingController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: tabs),
            BlocProvider.value(value: settings),
            BlocProvider<CollectionsBloc>(
              create: (_) => SavedCollectionsBloc(),
            ),
            BlocProvider<HistoryBloc>(create: (_) => _FakeHistoryBloc()),
          ],
          child: Column(
            children: [
              TextField(focusNode: filter),
              Expanded(
                child: ResponseSection(
                  tabId: tab.tabId,
                  responseController: controller,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final headers = find.byKey(const ValueKey('resptab_tab_HEADERS'));
  await tester.tap(headers);
  await tester.pumpAndSettle();
  final area = find.byType(TabBarView);
  final before = tester.getRect(area);
  final navigator = Navigator.of(tester.element(headers));
  SendRequest attempt() => SendRequest(
    tabId: tab.tabId,
    prompt: promptForRequest(
      tabId: tab.tabId,
      tabs: tabs,
      settings: settings,
      navigator: navigator,
    ),
  );
  final pending = attempt();
  filter.requestFocus();
  FocusManager.instance.applyFocusChangesIfNeeded();
  tabs.add(pending);
  await tester.idle();
  await tester.pump();
  final warning = find.text('Not sent').hitTestable();
  final prompt = find.byKey(const ValueKey('name_prompt_field'));
  expect(prompt, findsNothing);
  expect(warning, findsOneWidget);
  expect(filter.hasPrimaryFocus, isTrue);
  expect(tester.getRect(area), before);
  expect(DefaultTabController.of(tester.element(area)).index, 1);
  expect(find.text('201').hitTestable(), findsOneWidget);
  expect(find.text(english.historyIndex(2)).hitTestable(), findsOneWidget);
  expect(tabs.state.activeTab!.viewedHistoryEntryId, 'older');
  final execution = tabs.state.activeTab!.executionId;
  expect(execution, isNotNull);
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.pump();
  expect(filter.hasPrimaryFocus, isFalse);
  expect(
    FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<TabBar>(),
    isNotNull,
  );
  expect(find.byIcon(Icons.manage_search), findsNothing);
  await tester.tap(find.byKey(const ValueKey('response_history_button')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(english.latest).hitTestable());
  await tester.pumpAndSettle();
  expect(warning, findsOneWidget);
  expect(find.text('202').hitTestable(), findsOneWidget);
  expect(tabs.state.activeTab!.executionId, execution);
  expect(tabs.state.activeTab!.viewedHistoryEntryId, isNull);

  // Only an explicit new send opens the prompt. Esc is a deliberate cancel.
  tabs.add(attempt());
  await tester.pumpAndSettle();
  expect(warning, findsNothing);
  expect(prompt.hitTestable(), findsOneWidget);
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
  expect(warning, findsNothing);
  expect(find.text('202').hitTestable(), findsOneWidget);
  expect(
    tabs.state.activeTab!.scriptExecutionResult?.inputInterrupted,
    isFalse,
  );
  expect(tabs.state.activeTab!.responseHistory, tab.responseHistory);
  verifyNever(
    () => repository.sendRequest(
      any(),
      envVars: any(named: 'envVars'),
      cancelHandle: any(named: 'cancelHandle'),
    ),
  );
  verifyNever(() => history(any(), any()));
  expect(tester.takeException(), isNull);
}

// ---------------------------------------------------------------------------
// Slot-level tests: render the default slot closures directly
// ---------------------------------------------------------------------------

/// Wraps a slot widget in a full theme + scaffold without blocs.
Future<void> _pumpSlot(WidgetTester tester, Widget widget) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(body: Center(child: widget)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  late MockTabsRepository repository;
  late MockSendRequestUseCase sendRequestUseCase;

  setUpAll(() {
    registerFallbackValue(_FakeConfig());
    registerFallbackValue(_FakePanel());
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
  // statusBadge slot — direct render
  // -------------------------------------------------------------------------

  group('statusBadge default slot', () {
    testWidgets('renders STATUS: label and the status code, no exception', (
      tester,
    ) async {
      await _pumpSlot(
        tester,
        Builder(
          builder: (context) =>
              Theme.of(context)
                  .extension<AppComponents>()!
                  .statusBadge(context, statusCode: 200),
        ),
      );

      expect(find.text('STATUS: '), findsOneWidget);
      expect(find.text('200'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders a 404 status code correctly', (tester) async {
      await _pumpSlot(
        tester,
        Builder(
          builder: (context) =>
              Theme.of(context)
                  .extension<AppComponents>()!
                  .statusBadge(context, statusCode: 404),
        ),
      );

      expect(find.text('STATUS: '), findsOneWidget);
      expect(find.text('404'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // -------------------------------------------------------------------------
  // metric slot — direct render
  // -------------------------------------------------------------------------

  group('metric default slot', () {
    testWidgets('renders TIME label and value, no exception', (tester) async {
      await _pumpSlot(
        tester,
        Builder(
          builder: (context) =>
              Theme.of(context)
                  .extension<AppComponents>()!
                  .metric(context, label: 'TIME', value: '42 ms'),
        ),
      );

      expect(find.text('TIME: '), findsOneWidget);
      expect(find.text('42 ms'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders SIZE label and value, no exception', (tester) async {
      await _pumpSlot(
        tester,
        Builder(
          builder: (context) =>
              Theme.of(context)
                  .extension<AppComponents>()!
                  .metric(context, label: 'SIZE', value: '1.2 KB'),
        ),
      );

      expect(find.text('SIZE: '), findsOneWidget);
      expect(find.text('1.2 KB'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('appends unit to value when unit is provided', (tester) async {
      await _pumpSlot(
        tester,
        Builder(
          builder: (context) =>
              Theme.of(context)
                  .extension<AppComponents>()!
                  .metric(context, label: 'TIME', value: '100', unit: 'ms'),
        ),
      );

      expect(find.text('TIME: '), findsOneWidget);
      expect(find.text('100 ms'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // -------------------------------------------------------------------------
  // ResponseSection integration — slot output appears in the metadata row
  // -------------------------------------------------------------------------

  group('Omitted response sizes', () {
    const missing = HttpResponseEntity(
      statusCode: 201,
      body: kHistoryBodyNotKeptPlaceholder,
      headers: {},
      durationMs: 25,
    );
    const measured = HttpResponseEntity(
      statusCode: 202,
      body: kResponseBodyTooLargePlaceholder,
      headers: {'Content-Length': '2097152'},
      durationMs: 75,
    );
    const tab = HttpRequestTabEntity(
      tabId: 'entry',
      config: HttpRequestConfigEntity(id: 'cfg', method: 'POST'),
      response: missing,
      viewedHistoryEntryId: 'older',
      responseHistory: [
        ResponseHistoryEntry(id: 'new', capturedAt: 2, response: measured),
        ResponseHistoryEntry(id: 'older', capturedAt: 1, response: missing),
      ],
    );

    for (final compact in [true, false]) {
      testWidgets('summary preserves real metrics (compact: $compact)', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: brutalistTheme(Brightness.light),
            home: Scaffold(
              body: ResponseSummary(tab: tab, compact: compact),
            ),
          ),
        );
        expect(find.text('201').hitTestable(), findsOneWidget);
        expect(find.text('25 ms').hitTestable(), findsOneWidget);
        expect(find.text('—').hitTestable(), findsOneWidget);
      });
    }

    testWidgets('timeline distinguishes an unknown size from Content-Length', (
      tester,
    ) async {
      await _pumpSlot(tester, const ResponseSummary(tab: tab));
      await tester.tap(find.byKey(const ValueKey('response_history_button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('75 ms · 2.0 MB · '), findsOneWidget);
      expect(find.textContaining('25 ms · — · '), findsOneWidget);
    });

    testWidgets('insights keep durations and skip just the unknown size bar', (
      tester,
    ) async {
      final journal = _Journal();
      when(() => journal.baseline(tab.config.id)).thenAnswer((_) async => null);
      await _pumpSlot(
        tester,
        RepositoryProvider<RequestJournal>.value(
          value: journal,
          child: const ResponseSummary(tab: tab),
        ),
      );
      await tester.tap(find.byTooltip('Response insights'));
      await tester.pump();
      // The response sample list is calculated in a worker.
      final mean = find.textContaining('Average · 50 ms');
      for (var i = 0; i < 100 && mean.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(mean, findsOneWidget);
      expect(find.text('TIME · 25 ms'), findsOneWidget);
      expect(find.text('SIZE · —'), findsOneWidget);
      expect(find.text('SIZE · 2.0 MB'), findsOneWidget);
      // Two status bars, two timings and just one known byte count.
      expect(find.byType(LinearProgressIndicator), findsNWidgets(5));
    });
  });

  testWidgets(
    'compact history retains its index with large text in a narrow split',
    (tester) async {
      const response = HttpResponseEntity(
        statusCode: 200,
        body: 'test',
        headers: {},
        durationMs: 32500,
        timingUs: [12000, 32500000],
      );
      const tab = HttpRequestTabEntity(
        tabId: 'history',
        config: HttpRequestConfigEntity(id: 'history'),
        response: response,
        viewedHistoryEntryId: 'older',
        responseHistory: [
          ResponseHistoryEntry(id: 'new', capturedAt: 2, response: response),
          ResponseHistoryEntry(id: 'older', capturedAt: 1, response: response),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: const Scaffold(
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(1.5)),
              child: SizedBox(width: 128, child: ResponseSummary(tab: tab)),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('#2').hitTestable(), findsOneWidget);
      expect(find.byTooltip('HISTORY: #2'), findsOneWidget);
    },
  );

  testWidgets(
    'focus change before POST leaves the split reader and timeline in place '
    'until a deliberate retry',
    (tester) => _interruptPost(tester, repository),
  );

  for (final (language, width, label) in [
    ('pt', 128.0, 'Não enviado'),
    ('es', 320.0, 'No enviado'),
    ('en', 800.0, 'Not sent'),
  ]) {
    testWidgets(
      'unsent request is distinct from selected history at $width ($language)',
      (tester) async {
        const tab = _historyTab;
        final strings = lookupAppLocalizations(Locale(language));
        final timeline = find.byKey(const ValueKey('response_history_button'));
        final index = width < 400 ? '#2' : strings.historyIndex(2);
        final summary = find.byType(ResponseSummary);
        Future<void> show(HttpRequestTabEntity next) async {
          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: Locale(language),
              theme: brutalistTheme(Brightness.light),
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(
                    textScaler: TextScaler.linear(width == 128 ? 1.5 : 1),
                  ),
                  child: SizedBox(
                    width: width,
                    child: ResponseSummary(tab: next, compact: width == 320),
                  ),
                ),
              ),
            ),
          );
        }

        await show(tab.copyWith(isSending: true));
        final before = tester.getRect(summary);
        final menuRect = tester.getRect(timeline);
        const interrupted = ExecuteRequestResult.cancelled(
          inputInterrupted: true,
        );
        await show(tab.copyWith(scriptExecutionResult: interrupted));
        expect(find.text(label).hitTestable(), findsOneWidget);
        final detail =
            '${strings.inputInterrupted}\n${strings.previousResponse} · 7 B';
        expect(find.byTooltip(detail), findsOneWidget);
        expect(find.bySemanticsLabel(detail), findsOneWidget);
        expect(find.text('201').hitTestable(), findsOneWidget);
        expect(find.text(index).hitTestable(), findsOneWidget);
        expect(tester.getRect(timeline), menuRect);
        expect(tester.getRect(summary), before);
        expect(
          tester.widget<PopupMenuButton<String>>(timeline).enabled,
          isTrue,
        );
        expect(tester.takeException(), isNull);

        await show(
          tab.copyWith(
            viewedHistoryEntryId: null,
            response: _accepted,
            scriptExecutionResult: interrupted,
          ),
        );
        expect(find.text(label).hitTestable(), findsOneWidget);
        expect(find.text('202').hitTestable(), findsOneWidget);
        expect(find.text(index), findsNothing);
        expect(timeline.hitTestable(), findsOneWidget);

        await show(
          tab.copyWith(
            scriptExecutionResult: const ExecuteRequestResult.cancelled(),
          ),
        );
        expect(find.text(label), findsNothing);
        expect(find.byTooltip(detail), findsNothing);
        expect(find.text(index).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a new send has its own full grace period after cancellation', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 'rapid',
      config: HttpRequestConfigEntity(id: 'rapid'),
    );
    final tabs = _Tabs();
    final stream = StreamController<TabsState>.broadcast();
    addTearDown(stream.close);
    var state = const TabsState(tabs: [tab]);
    when(() => tabs.state).thenAnswer((_) => state);
    when(() => tabs.stream).thenAnswer((_) => stream.stream);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: BlocProvider<TabsBloc>.value(
            value: tabs,
            child: ResponseSection(
              tabId: tab.tabId,
              responseController: controller,
            ),
          ),
        ),
      ),
    );
    Future<void> show(HttpRequestTabEntity next) async {
      stream.add(state = TabsState(tabs: [next]));
      await tester.idle();
      await tester.pump();
    }

    final status = find.text('Sending request…');
    await show(tab.copyWith(isSending: true, executionId: 'first'));
    await tester.pump(const Duration(milliseconds: 200));
    await show(tab);
    await show(tab.copyWith(isSending: true, executionId: 'second'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(status, findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    expect(status.hitTestable(), findsOneWidget);
    await show(
      tab.copyWith(
        scriptExecutionResult: const ExecuteRequestResult.cancelled(
          inputInterrupted: true,
        ),
      ),
    );
    expect(find.text(english.inputInterrupted).hitTestable(), findsOneWidget);
    expect(find.byIcon(Icons.manage_search), findsNothing);
    await show(tab);
    expect(status, findsNothing);
    await show(tab.copyWith(isSending: true, executionId: 'third'));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
  });

  for (final width in [280.0, 800.0]) {
    testWidgets('response context fits without moving the reader at $width', (
      tester,
    ) async {
      const result = HttpResponseEntity(
        statusCode: 200,
        body: 'ok',
        headers: {},
        durationMs: 4,
      );
      const origin = (
        revision: 1,
        environmentId: 'internal-id',
        environmentName: 'Staging',
      );
      const tab = HttpRequestTabEntity(
        tabId: 't',
        config: HttpRequestConfigEntity(id: 't'),
        response: result,
        requestRevision: 1,
        responseOrigin: origin,
        responseHistory: [
          ResponseHistoryEntry(
            id: 'last',
            response: result,
            capturedAt: 1,
            origin: origin,
          ),
        ],
      );
      final settings = _settingsBloc()
        ..add(const UpdateActiveEnvironmentId('internal-id'));
      addTearDown(settings.close);
      await tester.idle();
      final summary = find.byType(ResponseSummary);
      final notice = find.byKey(const ValueKey('response_context'));
      Future<void> show(HttpRequestTabEntity state) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: brutalistTheme(Brightness.light),
            home: Scaffold(
              body: BlocProvider.value(
                value: settings,
                child: SizedBox(
                  width: width,
                  child: ResponseSummary(tab: state),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
      }

      await show(tab);
      expect(find.byTooltip('Sent with Staging'), findsOneWidget);
      expect(notice, findsNothing);
      final before = tester.getRect(summary);
      settings.add(const UpdateActiveEnvironmentId('another-id'));
      await tester.pumpAndSettle();
      expect(notice, findsOneWidget);
      expect(find.byIcon(Icons.swap_horiz), findsOneWidget);
      expect(tester.getRect(summary), before);
      expect(find.textContaining('internal-id'), findsNothing);
      settings.add(const UpdateActiveEnvironmentId('internal-id'));
      await tester.pumpAndSettle();
      expect(notice, findsNothing);
      await show(tab.copyWith(requestRevision: 2));
      expect(notice, findsOneWidget);
      expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
      expect(tester.getRect(summary), before);
      await show(
        tab.copyWith(
          scriptExecutionResult: const ExecuteRequestResult.cancelled(),
        ),
      );
      expect(notice, findsOneWidget);
      expect(find.byIcon(Icons.cancel_outlined), findsOneWidget);
      expect(tester.getRect(summary), before);
      await show(tab.copyWith(responseHistory: const [], requestRevision: 2));
      expect(notice, findsOneWidget);
      expect(
        find.byKey(const ValueKey('response_history_button')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final (width, scale) in [
    (340.0, 1.0),
    (800.0, 1.0),
    (340.0, 1.35),
    (800.0, 1.35),
    (520.0, 1.0),
    (660.0, 1.0),
  ]) {
    final size = '$width × $scale';
    testWidgets('resend keeps controls, tabs and body in place at $size', (
      tester,
    ) async {
      const first = HttpResponseEntity(
        statusCode: 200,
        body: 'hello',
        headers: {},
        durationMs: 5,
        timingUs: [100, 5000],
      );
      final inspection = RequestInspection();
      inspection.hops.add((
        url: 'https://sample.test',
        method: 'GET',
        status: 200,
        body: '',
        headers: {},
        previewOnly: false,
      ));
      final tab = HttpRequestTabEntity(
        tabId: 'one',
        config: const HttpRequestConfigEntity(id: 'one'),
        response: first,
        inspection: inspection,
        responseHistory: const [
          ResponseHistoryEntry(id: 'entry2', capturedAt: 2, response: first),
          ResponseHistoryEntry(id: 'entry1', capturedAt: 1, response: first),
        ],
      );
      final tabs = _Tabs();
      final stream = StreamController<TabsState>.broadcast();
      addTearDown(stream.close);
      var state = TabsState(tabs: [tab]);
      when(() => tabs.state).thenAnswer((_) => state);
      when(() => tabs.stream).thenAnswer((_) => stream.stream);
      final journal = _Journal();
      final baseline = Completer<HttpResponseEntity?>();
      when(() => journal.baseline('one')).thenAnswer((_) => baseline.future);
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          // Exercise the wider Portuguese labels in a real locale.
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('pt'),
          home: Scaffold(
            body: MultiBlocProvider(
              providers: [
                BlocProvider<TabsBloc>.value(value: tabs),
                BlocProvider<SettingsBloc>(create: (_) => _settingsBloc()),
                BlocProvider<CollectionsBloc>(
                  create: (_) => SavedCollectionsBloc(),
                ),
                BlocProvider<HistoryBloc>(create: (_) => _FakeHistoryBloc()),
              ],
              child: RepositoryProvider<RequestJournal>.value(
                value: journal,
                child: SizedBox(
                  width: width,
                  child: ResponseSection(
                    tabId: tab.tabId,
                    responseController: controller,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final flag = find.byKey(const ValueKey('response_baseline'));
      if (width == 800 && scale == 1) {
        // Crossing the compact breakpoint during a pending baseline read
        // must preserve this exact button and its in-flight work.
        final original = tester.element(flag);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.binding.setSurfaceSize(const Size(340, 600));
        await tester.pump();
        expect(tester.element(flag), same(original));
        await tester.binding.setSurfaceSize(null);
        await tester.pump();
        expect(tester.element(flag), same(original));
        verify(() => journal.baseline('one')).called(1);
      }
      final inspector = find.byTooltip('Inspetor de requisição');
      final timeline = find.byKey(const ValueKey('response_history_button'));
      expect(
        tester.getCenter(timeline).dy,
        tester.getCenter(flag).dy,
        reason: 'History should share the same line as other tools.',
      );
      final timing = find.byIcon(Icons.waterfall_chart);
      final timingRect = tester.getRect(timing);
      if (width == 800) {
        expect(tester.getCenter(timing).dy, tester.getCenter(flag).dy);
      }
      final sizePosition = tester.getCenter(find.text('5 B')).dx;
      final area = find.byType(TabBarView);
      final strip = find.byType(TabBar);
      final before = [
        for (final f in [strip, area, flag, inspector, timeline])
          tester.getRect(f),
      ];
      void checkPosition() {
        for (final f in [strip, area, flag, inspector, timeline]) {
          expect(f, findsOneWidget);
        }
        expect([
          for (final f in [strip, area, flag, inspector, timeline])
            tester.getRect(f),
        ], before);
      }

      Future<void> show(HttpRequestTabEntity next) async {
        stream.add(state = TabsState(tabs: [next]));
        await tester.idle();
        await tester.pump();
      }

      // The first response already has a stable toolbar position before
      // the second response makes the history picker available.
      await show(tab.copyWith(responseHistory: [tab.responseHistory.first]));
      expect(timeline.hitTestable(), findsNothing);
      expect(tester.getRect(area), before[1]);
      expect(tester.getRect(flag), before[2]);
      await show(tab);
      checkPosition();
      await show(tab.copyWith(isSending: true, inspection: null));
      checkPosition();
      expect(find.text('Resposta anterior').hitTestable(), findsOneWidget);
      expect(tester.widget<IconButton>(flag).onPressed, isNull);
      expect(tester.widget<PopupMenuButton<String>>(timeline).enabled, isFalse);
      baseline.complete();
      await tester.pump();
      checkPosition();

      final interrupted = tab.copyWith(
        inspection: null,
        scriptExecutionResult: const ExecuteRequestResult.cancelled(
          inputInterrupted: true,
        ),
      );
      await show(interrupted);
      expect(find.text('Não enviado').hitTestable(), findsOneWidget);
      expect(inspector.hitTestable(), findsNothing);
      expect(find.bySemanticsLabel('Inspetor de requisição'), findsNothing);
      expect(
        Focus.of(tester.element(find.byIcon(Icons.manage_search)))
            .canRequestFocus,
        isFalse,
      );
      expect(tester.getRect(area), before[1]);
      expect(tester.getRect(flag), before[2]);
      expect(tester.getRect(timeline), before[4]);
      // No frame may be rendered between the trigger and the focus move.
      await show(tab);
      await show(interrupted);
      expect(tester.getRect(flag), before[2]);
      expect(tester.getRect(timeline), before[4]);
      await show(tab);
      await show(tab.copyWith(isSending: true, inspection: null));
      checkPosition();

      await show(
        tab.copyWith(
          response: const HttpResponseEntity(
            statusCode: 201,
            body: 'hello',
            headers: {'Content-Length': '12000'},
            durationMs: 1024,
            timingUs: [100, 1024000],
          ),
        ),
      );
      checkPosition();
      expect(find.text('Resposta anterior'), findsNothing);
      expect(find.text('1024 ms').hitTestable(), findsOneWidget);
      expect(tester.getRect(timing), timingRect);
      if (width == 340) {
        expect(tester.getCenter(find.text('11.7 KB')).dx, sizePosition);
      }
      await tester.pump();
      checkPosition();
      expect(tester.widget<IconButton>(flag).onPressed, isNotNull);
      // Let the editor finish its scheduled initial cursor blink.
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('legacy DNS details stay private on locale change and copy', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 'failure',
      config: HttpRequestConfigEntity(
        id: 'failure',
        url: 'https://private.invalid/photo.png',
      ),
      networkFailure: NetworkFailureType.sendTimeout,
      viewedHistoryEntryId: 'older',
      response: HttpResponseEntity(
        statusCode: 0,
        body: 'The connection errored: Failed host lookup: private.invalid',
        headers: {},
        durationMs: 0,
      ),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);
    String? copied;
    final messages = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<Object?, Object?>)['text']! as String;
        }
        return null;
      });
    addTearDown(
      () => messages.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    for (final (language, title) in [
      ('en', 'Host not found'),
      ('pt', 'Servidor não encontrado'),
      ('es', 'Servidor no encontrado'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale(language),
          home: Scaffold(
            body: MultiBlocProvider(
              providers: [
                BlocProvider<TabsBloc>.value(value: bloc),
                BlocProvider<SettingsBloc>(create: (_) => _settingsBloc()),
                BlocProvider<CollectionsBloc>(
                  create: (_) => SavedCollectionsBloc(),
                ),
                BlocProvider<HistoryBloc>(create: (_) => _FakeHistoryBloc()),
              ],
              child: SizedBox(
                width: 340,
                child: ResponseSection(
                  tabId: tab.tabId,
                  responseController: controller,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text(title).hitTestable(), findsOneWidget);
      expect(find.text('DNS_LOOKUP_FAILED').hitTestable(), findsOneWidget);
      expect(find.byType(CodeEditor), findsNothing);
      expect(find.textContaining('private.invalid'), findsNothing);
      expect(find.byKey(const ValueKey('response_more_actions')), findsNothing);
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.byTooltip('Copiar respuesta'));
    await tester.pump();
    expect(copied, contains('Servidor no encontrado'));
    expect(copied, contains('DNS_LOOKUP_FAILED'));
    expect(copied, isNot(contains('private.invalid')));
    await tester.pumpAndSettle();
    // The interruption can use the previous diagnostic's space, never
    // its raw data. The diagnostic itself stays readable in the body.
    bloc.add(
      UpdateTab(
        tab.copyWith(
          scriptExecutionResult: const ExecuteRequestResult.cancelled(
            inputInterrupted: true,
          ),
        ),
      ),
    );
    await tester.idle();
    await tester.pump();
    final strings = lookupAppLocalizations(const Locale('es'));
    final detail =
        '${strings.inputInterrupted}\n'
        '${strings.previousResponse} · Servidor no encontrado';
    expect(find.byTooltip(detail), findsOneWidget);
    expect(find.bySemanticsLabel(detail), findsOneWidget);
    expect(find.text('No enviado').hitTestable(), findsOneWidget);
    expect(find.text('DNS_LOOKUP_FAILED').hitTestable(), findsOneWidget);
    expect(find.textContaining('private.invalid'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a real HTTP error keeps its matching body and timing', (
    tester,
  ) async {
    const local = HttpRequestTabEntity(
      tabId: 'failure',
      config: HttpRequestConfigEntity(id: 'failure'),
      response: HttpResponseEntity(
        statusCode: 0,
        body: 'RECEIVE_TIMEOUT',
        headers: {},
        durationMs: 0,
      ),
    );
    final journal = _Journal();
    when(() => journal.baseline(local.config.id)).thenAnswer((_) async => null);
    final bloc = await _loadedBloc(repository, sendRequestUseCase, local);
    addTearDown(bloc.close);
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              RepositoryProvider<RequestJournal>.value(value: journal),
              BlocProvider<TabsBloc>.value(value: bloc),
              BlocProvider<SettingsBloc>(create: (_) => _settingsBloc()),
              BlocProvider<CollectionsBloc>(
                create: (_) => SavedCollectionsBloc(),
              ),
              BlocProvider<HistoryBloc>(create: (_) => _FakeHistoryBloc()),
            ],
            child: ResponseSection(
              tabId: local.tabId,
              responseController: controller,
            ),
          ),
        ),
      ),
    );
    expect(find.text('Response timed out').hitTestable(), findsOneWidget);
    expect(find.byType(CodeEditor), findsNothing);
    final flag = find.byKey(const ValueKey('response_baseline'));
    final pages = find.byIcon(Icons.skip_next);
    IconButton pageButton() => tester.widget<IconButton>(
      find.ancestor(of: pages, matching: find.byType(IconButton)),
    );
    expect(tester.widget<IconButton>(flag).onPressed, isNull);
    expect(pageButton().onPressed, isNull);
    verifyNever(() => journal.baseline(local.config.id));
    bloc.add(
      UpdateTab(
        local.copyWith(
          response: const HttpResponseEntity(
            statusCode: 503,
            // Same bytes as the local result, now received over HTTP.
            body: 'RECEIVE_TIMEOUT',
            headers: {},
            durationMs: 37,
          ),
        ),
      ),
    );
    await tester.idle();
    await tester.pump();
    expect(find.text('503').hitTestable(), findsOneWidget);
    expect(find.text('37 ms').hitTestable(), findsOneWidget);
    expect(find.text('Response timed out'), findsNothing);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CodeEditor), findsOneWidget);
    expect(controller.text, 'RECEIVE_TIMEOUT');
    verify(() => journal.baseline(local.config.id)).called(1);
    expect(tester.widget<IconButton>(flag).onPressed, isNotNull);
    expect(pageButton().onPressed, isNotNull);
    expect(
      find.byKey(const ValueKey('response_more_actions')).hitTestable(),
      findsOneWidget,
    );
  });

  group('ResponseSection metadata row via slots', () {
    testWidgets('STATUS, TIME, SIZE labels all appear in the metadata row', (
      tester,
    ) async {
      const tabId = 'slotTab1';
      const tab = HttpRequestTabEntity(
        tabId: tabId,
        config: HttpRequestConfigEntity(id: tabId),
        response: HttpResponseEntity(
          statusCode: 201,
          body: '{"ok":true}',
          headers: {},
          durationMs: 55,
        ),
      );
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
                BlocProvider<SettingsBloc>(create: (_) => _settingsBloc()),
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
      await tester.pumpAndSettle();

      // The three slot labels must all be present.
      expect(find.text('STATUS: '), findsOneWidget);
      expect(find.text('TIME: '), findsOneWidget);
      expect(find.text('SIZE: '), findsOneWidget);
      // Status code value.
      expect(find.text('201'), findsOneWidget);
      expect(tester.takeException(), isNull);

      bloc.add(
        UpdateTab(
          tab.copyWith(
            response: const HttpResponseEntity(
              statusCode: 0,
              body: 'Connection refused',
              headers: {},
              durationMs: 0,
            ),
          ),
        ),
      );
      await tester.idle(); // Deliver the bloc event before the first frame.
      await tester.pump();
      expect(find.text('Connection refused').hitTestable(), findsOneWidget);
      expect(find.text('STATUS: '), findsNothing);
      expect(find.text('TIME: '), findsNothing);
      expect(find.text('SIZE: '), findsNothing);
      expect(find.byTooltip('Copy response'), findsOneWidget);
      await tester.pumpAndSettle();
    });
  });
}
