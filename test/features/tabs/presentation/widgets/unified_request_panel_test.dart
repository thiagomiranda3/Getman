// Widget tests for UnifiedRequestPanel's auto-jump-to-RESPONSE listener.
//
// Regression guard (A4): the listenWhen used to treat any isSending
// true→false transition with a non-null response as "send completed", but a
// cancelled request also flips isSending false while leaving the *same*
// (unchanged) response in place — tabs_bloc only clears isSending on cancel.
// That wrongly auto-jumped the phone layout to RESPONSE on cancel. The fix
// additionally requires the response instance to have changed
// (`!identical(prev?.response, next?.response)`).
//
// Uses a fake TabsBloc whose state can be pushed directly (bypassing the real
// send/cancel machinery) so the exact prev/next response identity can be
// controlled precisely.

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/domain/usecases/environments_usecases.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/features/tabs/presentation/widgets/response_area.dart';
import 'package:getman/features/tabs/presentation/widgets/unified_request_panel.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:re_editor/re_editor.dart';

import '../../../../support/saved_collections_bloc.dart';

class _MockSaveSettingsUseCase extends Mock implements SaveSettingsUseCase;

class _MockGetEnvironmentsUseCase extends Mock
    implements GetEnvironmentsUseCase;

class _MockSaveEnvironmentsUseCase extends Mock
    implements SaveEnvironmentsUseCase;

class _MockPutEnvironmentUseCase extends Mock implements PutEnvironmentUseCase;

class _MockDeleteEnvironmentUseCase extends Mock
    implements DeleteEnvironmentUseCase;

class _FakeHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  new() : super(const HistoryState());
}

/// A controllable fake TabsBloc: tests push states directly instead of going
/// through the real send/cancel machinery, so the exact prev/next response
/// identity is fully under test control.
class _FakeTabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  new(super._state);

  void push(TabsState next) => emit(next);

  @override
  bool get canReopenClosedTab => false;

  @override
  Future<void> flushPendingSaves() async {}
}

SettingsBloc _settingsBloc() {
  final save = _MockSaveSettingsUseCase();
  when(() => save(any())).thenAnswer((_) async {});
  return SettingsBloc(
    saveSettingsUseCase: save,
    initialSettings: const SettingsEntity(),
  );
}

EnvironmentsBloc _environmentsBloc() {
  final get = _MockGetEnvironmentsUseCase();
  when(get.call).thenAnswer((_) async => const <EnvironmentEntity>[]);
  return EnvironmentsBloc(
    getEnvironmentsUseCase: get,
    saveEnvironmentsUseCase: _MockSaveEnvironmentsUseCase(),
    putEnvironmentUseCase: _MockPutEnvironmentUseCase(),
    deleteEnvironmentUseCase: _MockDeleteEnvironmentUseCase(),
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(const SettingsEntity());
  });

  const tabId = 'panel_a4';
  const respA = HttpResponseEntity(
    statusCode: 200,
    body: 'first',
    headers: {},
    durationMs: 5,
  );

  HttpRequestTabEntity tabWith({
    required bool isSending,
    HttpResponseEntity? response,
  }) => HttpRequestTabEntity(
    tabId: tabId,
    config: const HttpRequestConfigEntity(id: tabId),
    isSending: isSending,
    response: response,
  );

  Future<_FakeTabsBloc> pumpPanel(
    WidgetTester tester,
    _FakeTabsBloc tabsBloc,
  ) async {
    final bodyController = CodeLineEditingController();
    addTearDown(bodyController.dispose);
    final variablesController = CodeLineEditingController();
    addTearDown(variablesController.dispose);
    final responseController = CodeLineEditingController();
    addTearDown(responseController.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<TabsBloc>.value(value: tabsBloc),
              BlocProvider<SettingsBloc>(create: (_) => _settingsBloc()),
              BlocProvider<EnvironmentsBloc>(
                create: (_) => _environmentsBloc(),
              ),
              BlocProvider<CollectionsBloc>(
                create: (_) => SavedCollectionsBloc(),
              ),
              BlocProvider<HistoryBloc>(create: (_) => _FakeHistoryBloc()),
            ],
            child: ChangeNotifierProvider<RequestSectionIndex>(
              create: (_) => RequestSectionIndex(),
              child: UnifiedRequestPanel(
                tabId: tabId,
                bodyController: bodyController,
                variablesController: variablesController,
                responseController: responseController,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    return tabsBloc;
  }

  testWidgets('the compact ribbon owns progress even on the RESPONSE tab', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final tab = tabWith(isSending: false);
    final tabs = _FakeTabsBloc(TabsState(tabs: [tab]));
    addTearDown(tabs.close);
    await pumpPanel(tester, tabs);
    final response = find.text('RESPONSE');
    await tester.ensureVisible(response);
    await tester.pumpAndSettle();
    await tester.tap(response);
    await tester.pumpAndSettle();
    expect(find.byType(ResponseArea), findsOneWidget);
    final live = find.semantics.byPredicate(
      (node) => node.flagsCollection.isLiveRegion,
    );
    Future<void> show(HttpRequestTabEntity next) async {
      tabs.push(TabsState(tabs: [next]));
      await tester.idle();
      await tester.pump();
    }

    await show(tab.copyWith(isSending: true, executionId: 'first'));
    expect(live.evaluate().single.label, 'Sending request…');
    final ribbon = live.evaluate().single.id;
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('PRINTING…').hitTestable(), findsOneWidget);
    expect(live, findsOneWidget);
    expect(live.evaluate().single.id, ribbon);
    await show(tab);
    expect(live, findsNothing);
    await show(tab.copyWith(isSending: true, executionId: 'retry'));
    expect(live.evaluate().single.label, 'Sending request…');
    await show(tab.copyWith(response: respA));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('PRINTING…'), findsNothing);
    expect(live, findsNothing);
    expect(find.text('200').hitTestable(), findsOneWidget);
  });

  testWidgets('the phone ribbon replaces sending with a local failure', (
    tester,
  ) async {
    final tabsBloc = _FakeTabsBloc(
      TabsState(tabs: [tabWith(isSending: false)]),
    );
    addTearDown(tabsBloc.close);
    await pumpPanel(tester, tabsBloc);
    tabsBloc.push(TabsState(tabs: [tabWith(isSending: true)]));
    await tester.idle(); // Deliver the bloc event before the first frame.
    await tester.pump();
    expect(find.text('Sending request…').hitTestable(), findsOneWidget);
    tabsBloc.push(
      TabsState(
        tabs: [
          tabWith(
            isSending: false,
            response: const HttpResponseEntity(
              statusCode: 0,
              body: 'Connection refused',
              headers: {},
              durationMs: 0,
            ),
          ),
        ],
      ),
    );
    await tester.idle(); // Deliver the bloc event before the first frame.
    await tester.pump();
    expect(find.text('Connection refused').hitTestable(), findsOneWidget);
    expect(find.text('0 ms'), findsNothing);
    expect(find.text('Sending request…'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('CONNECTION_REFUSED').hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('body_toggle_RAW')), findsNothing);
  });

  // Nested tab strips exist inside RESPONSE (ResponseSection has its own
  // TabBarView) — the outer one (this panel's PARAMS/AUTH/.../RESPONSE
  // strip) is the first in the tree.
  int tabControllerIndex(WidgetTester tester) => tester
      .widget<TabBarView>(find.byType(TabBarView).first)
      .controller!
      .index;

  testWidgets(
    'interrupted input keeps PARAMS focused and explains the first unsent '
    'request in the phone ribbon',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(320, 700);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final tab = tabWith(isSending: false);
      final tabs = _FakeTabsBloc(TabsState(tabs: [tab]));
      addTearDown(tabs.close);
      await pumpPanel(tester, tabs);

      Future<void> show(HttpRequestTabEntity state) async {
        tabs.push(TabsState(tabs: [state]));
        await tester.idle();
        await tester.pump();
      }

      final field = find.byType(EditableText).hitTestable().first;
      await tester.showKeyboard(field);
      final focus = tester.widget<EditableText>(field).focusNode;
      expect(focus.hasPrimaryFocus, isTrue);
      await show(tab.copyWith(isSending: true));
      final before = tester.getRect(field);
      const interrupted = ExecuteRequestResult.cancelled(
        inputInterrupted: true,
      );
      await show(tab.copyWith(scriptExecutionResult: interrupted));
      const detail =
          'Request not sent. Send again to enter the required value.';
      expect(find.text('Not sent').hitTestable(), findsOneWidget);
      expect(find.byTooltip(detail), findsOneWidget);
      expect(find.bySemanticsLabel(detail), findsOneWidget);
      expect(tester.getRect(field), before);
      expect(focus.hasPrimaryFocus, isTrue);
      expect(tabControllerIndex(tester), 0);
      expect(tabs.state.tabs.single.responseHistory, isEmpty);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Not sent').hitTestable(), findsOneWidget);
      expect(focus.hasPrimaryFocus, isTrue);
      expect(tabControllerIndex(tester), 0);

      // The cancelled flag stays true. Deliberate cancellation must clear
      // this explanation even if a short send wasn't visible for a frame.
      await show(
        tab.copyWith(
          scriptExecutionResult: const ExecuteRequestResult.cancelled(),
        ),
      );
      expect(find.text('Not sent'), findsNothing);
      expect(find.byTooltip(detail), findsNothing);
      expect(tabControllerIndex(tester), 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cancelling a request (isSending true→false, response unchanged) does '
    'NOT auto-jump to RESPONSE — regression guard (A4)',
    (tester) async {
      final tabsBloc = _FakeTabsBloc(
        TabsState(tabs: [tabWith(isSending: false, response: respA)]),
      );
      addTearDown(tabsBloc.close);

      await pumpPanel(tester, tabsBloc);
      expect(tabControllerIndex(tester), 0, reason: 'starts on PARAMS');

      // Send starts: isSending flips true, response stays the same instance.
      tabsBloc.push(
        TabsState(tabs: [tabWith(isSending: true, response: respA)]),
      );
      await tester.pump();

      // Cancelled: isSending flips back to false, response is STILL the same
      // instance (tabs_bloc's cancel path only clears isSending).
      tabsBloc.push(
        TabsState(tabs: [tabWith(isSending: false, response: respA)]),
      );
      await tester.pumpAndSettle();

      expect(
        tabControllerIndex(tester),
        0,
        reason: 'a cancelled send must not steal focus to RESPONSE',
      );
    },
  );

  testWidgets(
    'a genuinely completed send (new response instance) DOES auto-jump to '
    'RESPONSE',
    (tester) async {
      final tabsBloc = _FakeTabsBloc(
        TabsState(tabs: [tabWith(isSending: false)]),
      );
      addTearDown(tabsBloc.close);

      await pumpPanel(tester, tabsBloc);
      expect(tabControllerIndex(tester), 0, reason: 'starts on PARAMS');

      tabsBloc.push(TabsState(tabs: [tabWith(isSending: true)]));
      await tester.pump();

      // Completed: a brand-new HttpResponseEntity instance is recorded.
      tabsBloc.push(
        TabsState(
          tabs: [
            tabWith(
              isSending: false,
              response: const HttpResponseEntity(
                statusCode: 200,
                body: 'done',
                headers: {},
                durationMs: 5,
              ),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tabControllerIndex(tester),
        5,
        reason: 'a real completed send must still auto-jump to RESPONSE',
      );
    },
  );

  for (final cancel in [false, true]) {
    testWidgets('phone shows the HTTP result during post, cancel=$cancel', (
      tester,
    ) async {
      final sending = tabWith(isSending: true);
      final bloc = _FakeTabsBloc(TabsState(tabs: [sending]));
      addTearDown(bloc.close);
      await pumpPanel(tester, bloc);
      final running = sending.copyWith(
        response: respA,
        scriptExecutionPhase: ScriptExecutionPhase.postResponse,
        scriptExecutionResult: const ExecuteRequestResult(response: respA),
      );
      bloc.push(TabsState(tabs: [running]));
      await tester.idle();
      await tester.pump();
      expect(tabControllerIndex(tester), 0);
      expect(find.text('200').hitTestable(), findsOneWidget);
      expect(find.text('Previous response'), findsNothing);

      bloc.push(
        TabsState(
          tabs: [
            running.copyWith(
              isSending: false,
              scriptExecutionPhase: ScriptExecutionPhase.idle,
              scriptExecutionResult: ExecuteRequestResult(
                response: respA,
                cancelled: cancel,
              ),
            ),
          ],
        ),
      );
      await tester.idle();
      await tester.pumpAndSettle();
      expect(tabControllerIndex(tester), cancel ? 0 : 5);
      expect(find.text('200').hitTestable(), findsOneWidget);
      expect(find.byIcon(Icons.cancel_outlined), findsNothing);
    });
  }

  testWidgets('a section chosen during a send wins over completion', (
    tester,
  ) async {
    final tab = tabWith(isSending: false);
    final tabsBloc = _FakeTabsBloc(TabsState(tabs: [tab]));
    addTearDown(tabsBloc.close);
    await pumpPanel(tester, tabsBloc);
    tabsBloc.push(TabsState(tabs: [tab.copyWith(isSending: true)]));
    await tester.idle();
    await tester.pump();
    await tester.tap(find.text('HEADERS'));
    await tester.pumpAndSettle();
    expect(tabControllerIndex(tester), 2);
    tabsBloc.push(TabsState(tabs: [tab.copyWith(response: respA)]));
    await tester.idle();
    await tester.pump();
    expect(tabControllerIndex(tester), 2);

    // The next send gets its own decision.
    tabsBloc.push(
      TabsState(tabs: [tab.copyWith(isSending: true, response: respA)]),
    );
    await tester.idle();
    await tester.pump();
    tabsBloc.push(
      TabsState(tabs: [tab.copyWith(response: respA.copyWithBody('next'))]),
    );
    await tester.idle();
    await tester.pump();
    expect(tabControllerIndex(tester), 5);
    await tester.pumpAndSettle();
  });

  testWidgets('interacting without editing also keeps the current section', (
    tester,
  ) async {
    final tab = tabWith(isSending: true);
    final tabsBloc = _FakeTabsBloc(TabsState(tabs: [tab]));
    addTearDown(tabsBloc.close);
    await pumpPanel(tester, tabsBloc);
    await tester.tap(find.text('PARAMS'));
    await tester.pump();
    tabsBloc.push(
      TabsState(tabs: [tab.copyWith(isSending: false, response: respA)]),
    );
    await tester.idle();
    await tester.pump();
    expect(tabControllerIndex(tester), 0);
    expect(find.text('200').hitTestable(), findsOneWidget);
  });

  testWidgets('editing a URL mid-flight keeps the current request section', (
    tester,
  ) async {
    final tab = tabWith(isSending: true);
    final tabsBloc = _FakeTabsBloc(TabsState(tabs: [tab]));
    addTearDown(tabsBloc.close);
    await pumpPanel(tester, tabsBloc);
    final edited = tab.copyWith(
      config: tab.config.copyWith(url: 'https://other.test'),
    );
    tabsBloc.push(TabsState(tabs: [edited]));
    await tester.idle();
    await tester.pump();
    tabsBloc.push(
      TabsState(tabs: [edited.copyWith(isSending: false, response: respA)]),
    );
    await tester.idle();
    await tester.pump();
    expect(tabControllerIndex(tester), 0);
    expect(find.text('200').hitTestable(), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets(
    'send completing while the panel is OFFSTAGE still lands on RESPONSE, '
    'correct on the first frame back on stage',
    (tester) async {
      final tabsBloc = _FakeTabsBloc(
        TabsState(tabs: [tabWith(isSending: false)]),
      );
      addTearDown(tabsBloc.close);
      final bodyController = CodeLineEditingController();
      addTearDown(bodyController.dispose);
      final variablesController = CodeLineEditingController();
      addTearDown(variablesController.dispose);
      final responseController = CodeLineEditingController();
      addTearDown(responseController.dispose);

      // Mimics TabContentStack: the panel stays alive offstage with muted
      // tickers while the user is on another request tab.
      Widget page({required bool onStage}) => MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<TabsBloc>.value(value: tabsBloc),
              BlocProvider<SettingsBloc>(create: (_) => _settingsBloc()),
              BlocProvider<EnvironmentsBloc>(
                create: (_) => _environmentsBloc(),
              ),
              BlocProvider<CollectionsBloc>(
                create: (_) => SavedCollectionsBloc(),
              ),
              BlocProvider<HistoryBloc>(create: (_) => _FakeHistoryBloc()),
            ],
            child: ChangeNotifierProvider<RequestSectionIndex>(
              create: (_) => RequestSectionIndex(),
              child: Offstage(
                offstage: !onStage,
                child: TickerMode(
                  enabled: onStage,
                  child: UnifiedRequestPanel(
                    tabId: tabId,
                    bodyController: bodyController,
                    variablesController: variablesController,
                    responseController: responseController,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(page(onStage: true));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      expect(tabControllerIndex(tester), 0, reason: 'starts on PARAMS');

      // User switches to another request tab mid-send.
      await tester.pumpWidget(page(onStage: false));
      await tester.pump();

      tabsBloc.push(TabsState(tabs: [tabWith(isSending: true)]));
      await tester.pump();
      final interrupted = tabWith(isSending: false).copyWith(
        scriptExecutionResult: const ExecuteRequestResult.cancelled(
          inputInterrupted: true,
        ),
      );
      tabsBloc.push(TabsState(tabs: [interrupted]));
      await tester.idle();
      await tester.pump();
      expect(find.text('Not sent'), findsNothing);
      await tester.pumpWidget(page(onStage: true));
      expect(find.text('Not sent').hitTestable(), findsOneWidget);
      expect(tabControllerIndex(tester), 0);

      // The next explicit send can still advance to its new response.
      await tester.pumpWidget(page(onStage: false));
      tabsBloc.push(TabsState(tabs: [tabWith(isSending: true)]));
      await tester.pump();
      tabsBloc.push(
        TabsState(tabs: [tabWith(isSending: false, response: respA)]),
      );
      await tester.pump();

      // Back on stage: the FIRST frame must already show the RESPONSE tab —
      // no stalled mid-warp content from the muted-ticker period.
      await tester.pumpWidget(page(onStage: true));
      await tester.pump();

      expect(tabControllerIndex(tester), 5);
      expect(find.byType(ResponseArea).hitTestable(), findsOneWidget);

      // Drain the theme's one-shot status-reaction timers so the test binding
      // ends with no pending timers (assertions above already ran first-frame).
      await tester.pumpAndSettle();
    },
  );
}
