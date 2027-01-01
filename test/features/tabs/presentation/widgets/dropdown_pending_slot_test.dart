// Tests that the response-pending skeleton routes through the pendingIndicator
// slot and fills the panel correctly (no RenderFlex overflow).
//
// RequestKindMethodSelector and PanelSelector are intentionally NOT routed
// through AppDropdown/select — see B7 report for rationale.

import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_components.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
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

/// Creates a [TabsBloc] pre-loaded with a single panel containing [tab].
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
  await bloc.stream.firstWhere((s) => !s.isLoading && s.tabs.isNotEmpty);
  return bloc;
}

/// Pumps [ResponseSection] inside a themed app with all required blocs.
Future<void> _pump(
  WidgetTester tester, {
  required TabsBloc bloc,
  required String tabId,
  required CodeLineEditingController controller,
  Duration elapsed = const Duration(milliseconds: 250),
}) async {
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
          child: ResponseSection(tabId: tabId, responseController: controller),
        ),
      ),
    ),
  );
  // A quick send should never expose the deferred loading status.
  await tester.pump();
  expect(find.byType(BrutalPressIndicator), findsNothing);
  expect(_liveLabels(), isEmpty);
  await tester.pump(elapsed);
}

Iterable<String> _liveLabels() => find.semantics
    .byPredicate((node) => node.flagsCollection.isLiveRegion)
    .evaluate()
    .map((node) => node.label);

// A failed assertion must also release the mocked send before bloc.close().
void _cancel(Completer<HttpResponseEntity> request) {
  if (!request.isCompleted) {
    request.completeError(
      const NetworkFailure('cancelled', type: NetworkFailureType.cancelled),
    );
  }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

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
  // Pending shimmer routes through the pendingIndicator slot.
  //
  // Strategy: dispatch SendRequest with a Completer-backed mock so the tab
  // enters isSending:true. The completer is completed with a NetworkFailure
  // (cancelled) at the END of the test body — before the test framework's
  // tearDown runs bloc.close() — so the bloc's in-flight handler can drain
  // cleanly without hanging.
  //
  // Note: LoadTabs resets isSending→false by design
  // (docs/architecture/tabs-and-panels.md).
  // -------------------------------------------------------------------------

  testWidgets(
    'a slow send shows the themed indicator with one accessible status',
    (tester) async {
      const tabId = 'tabPending';
      final completer = Completer<HttpResponseEntity>();
      when(
        () => sendRequestUseCase(
          config: any(named: 'config'),
          envVars: any(named: 'envVars'),
          cancelHandle: any(named: 'cancelHandle'),
        ),
      ).thenAnswer((_) => completer.future);

      const tab = HttpRequestTabEntity(
        tabId: tabId,
        config: HttpRequestConfigEntity(id: tabId),
      );
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);
      addTearDown(() => _cancel(completer));

      // Trigger isSending:true by dispatching SendRequest.
      bloc.add(const SendRequest(tabId: tabId));
      // Wait for isSending:true to propagate in the stream.
      await bloc.stream.firstWhere((s) {
        final t = s.tabs.firstWhere(
          (x) => x.tabId == tabId,
          orElse: () => const HttpRequestTabEntity(
            tabId: '_none',
            config: HttpRequestConfigEntity(id: '_none'),
          ),
        );
        return t.isSending;
      });

      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);

      try {
        await _pump(tester, bloc: bloc, tabId: tabId, controller: controller);
        expect(find.byType(BrutalPressIndicator), findsOneWidget);
        expect(find.text('PRINTING…').hitTestable(), findsOneWidget);
        // The mock never advances beyond the initial script phase.
        expect(_liveLabels(), ['Running pre-request script']);
        expect(find.semantics.byLabel('PRINTING…'), findsNothing);
        await tester.pump(const Duration(milliseconds: 450));
        expect(_liveLabels(), ['Running pre-request script']);
        expect(tester.takeException(), isNull);
      } finally {
        // Finish under the tester clock before teardown closes the bloc.
        _cancel(completer);
        await tester.idle();
        await tester.pump();
      }
      expect(_liveLabels(), isEmpty);
    },
  );

  testWidgets('a fast failure exposes only its localized guidance', (
    tester,
  ) async {
    const tabId = 'tabPendingSem';
    final completer = Completer<HttpResponseEntity>();
    when(
      () => sendRequestUseCase(
        config: any(named: 'config'),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).thenAnswer((_) => completer.future);

    const tab = HttpRequestTabEntity(
      tabId: tabId,
      config: HttpRequestConfigEntity(id: tabId),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    addTearDown(() => _cancel(completer));

    bloc.add(const SendRequest(tabId: tabId));
    await bloc.stream.firstWhere((s) {
      final t = s.tabs.firstWhere(
        (x) => x.tabId == tabId,
        orElse: () => const HttpRequestTabEntity(
          tabId: '_none',
          config: HttpRequestConfigEntity(id: '_none'),
        ),
      );
      return t.isSending;
    });

    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);

    try {
      await _pump(
        tester,
        bloc: bloc,
        tabId: tabId,
        controller: controller,
        elapsed: const Duration(milliseconds: 80),
      );
      expect(_liveLabels(), isEmpty);
    } finally {
      completer.completeError(
        const NetworkFailure(
          'private',
          type: NetworkFailureType.receiveTimeout,
        ),
      );
      await tester.idle();
      await tester.pump();
    }
    expect(_liveLabels(), ['Response timed out']);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(BrutalPressIndicator), findsNothing);
    expect(_liveLabels(), ['Response timed out']);
  });
}
