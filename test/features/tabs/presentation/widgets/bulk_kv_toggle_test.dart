// Widget tests for the row⇄bulk edit toggle on the PARAMS and HEADERS tabs.
//
// Both tab views require a TabsBloc (the canonical value + UpdateTab path),
// plus SettingsBloc + EnvironmentsBloc + CollectionsBloc (read by
// TabVariableContextBuilder even when no environment/collection is active).
// The toggle flips between the row editor (KeyValueListEditor) and the bulk
// editor (BulkKvEditor); both feed the same encode/decode closures, so the
// round-trip is lossless.

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/bulk_kv_editor.dart';
import 'package:getman/core/ui/widgets/key_value_list_editor.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/domain/usecases/environments_usecases.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/bulk_mode_toggle.dart';
import 'package:getman/features/tabs/presentation/widgets/headers_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/params_tab_view.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsRepository extends Mock implements TabsRepository;

class MockSendRequestUseCase extends Mock implements SendRequestUseCase;

class MockSaveSettingsUseCase extends Mock implements SaveSettingsUseCase;

class MockGetEnvironmentsUseCase extends Mock implements GetEnvironmentsUseCase;

class MockSaveEnvironmentsUseCase extends Mock
    implements SaveEnvironmentsUseCase;

class MockPutEnvironmentUseCase extends Mock implements PutEnvironmentUseCase;

class MockDeleteEnvironmentUseCase extends Mock
    implements DeleteEnvironmentUseCase;

class MockGetCollectionsUseCase extends Mock implements GetCollectionsUseCase;

class MockSaveCollectionsUseCase extends Mock implements SaveCollectionsUseCase;

class _FakeConfig extends Fake implements HttpRequestConfigEntity;

class _FakePanel extends Fake implements PanelEntity;

/// A [SettingsBloc] backed by a no-op save, seeded with [settings].
SettingsBloc _settingsBloc(SettingsEntity settings) {
  final saveUseCase = MockSaveSettingsUseCase();
  when(() => saveUseCase(any())).thenAnswer((_) async {});
  return SettingsBloc(
    saveSettingsUseCase: saveUseCase,
    initialSettings: settings,
  );
}

/// An [EnvironmentsBloc] with no environments — the toggle test never asserts
/// on resolution, so an empty set is fine.
EnvironmentsBloc _environmentsBloc() {
  final get = MockGetEnvironmentsUseCase();
  when(get.call).thenAnswer((_) async => const <EnvironmentEntity>[]);
  return EnvironmentsBloc(
    getEnvironmentsUseCase: get,
    saveEnvironmentsUseCase: MockSaveEnvironmentsUseCase(),
    putEnvironmentUseCase: MockPutEnvironmentUseCase(),
    deleteEnvironmentUseCase: MockDeleteEnvironmentUseCase(),
  );
}

/// A [CollectionsBloc] with no collections — required by
/// TabVariableContextBuilder even when the tab has no linked node.
CollectionsBloc _collectionsBloc() {
  final get = MockGetCollectionsUseCase();
  when(get.call).thenAnswer((_) async => const <CollectionNodeEntity>[]);
  return CollectionsBloc(
    getCollectionsUseCase: get,
    saveCollectionsUseCase: MockSaveCollectionsUseCase(),
  );
}

/// Creates and loads a [TabsBloc] whose state contains [tab].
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

  Future<void> pumpTab(
    WidgetTester tester,
    TabsBloc bloc,
    Widget child, {
    bool reduced = false,
  }) async {
    // Build the settings + environments + collections blocs eagerly (their mock
    // use-case stubbing must not run inside a BlocProvider `create:` callback
    // during pump — mocktail forbids calling `when` mid-stub).
    final settingsBloc = _settingsBloc(const SettingsEntity());
    addTearDown(settingsBloc.close);
    final environmentsBloc = _environmentsBloc();
    addTearDown(environmentsBloc.close);
    final collectionsBloc = _collectionsBloc();
    addTearDown(collectionsBloc.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light, reduceEffects: reduced),
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: bloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
              BlocProvider<EnvironmentsBloc>.value(value: environmentsBloc),
              BlocProvider<CollectionsBloc>.value(value: collectionsBloc),
            ],
            child: child,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpHeadersTab(WidgetTester tester) async {
    const tab = HttpRequestTabEntity(
      tabId: 't',
      config: HttpRequestConfigEntity(id: 't', headers: {'Accept': '*/*'}),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    await pumpTab(tester, bloc, const HeadersTabView(tabId: 't'));
  }

  Future<void> pumpParamsTab(WidgetTester tester) async {
    // Params derive from the URL (single source of truth), so seed via query.
    const tab = HttpRequestTabEntity(
      tabId: 't',
      config: HttpRequestConfigEntity(id: 't', url: 'https://x.test/?q=1'),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    await pumpTab(tester, bloc, const ParamsTabView(tabId: 't'));
  }

  for (final headers in [true, false]) {
    for (final reduced in [true, false]) {
      final section = headers ? 'headers' : 'params';
      testWidgets('$section bulk keyboard toggles once, reduced=$reduced', (
        tester,
      ) async {
        const tab = HttpRequestTabEntity(
          tabId: 't',
          config: HttpRequestConfigEntity(
            id: 't',
            headers: {'a': '1', 'b': '2'},
            disabledHeaderKeys: {'b'},
            url: 'https://x.test/?a=1',
            disabledParams: [
              ParkedParamEntity(key: 'b', value: '2', rowIndex: 1),
            ],
          ),
        );
        final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
        addTearDown(bloc.close);
        await pumpTab(
          tester,
          bloc,
          headers
              ? const HeadersTabView(tabId: 't')
              : const ParamsTabView(tabId: 't'),
          reduced: reduced,
        );

        void expectButton(String label) {
          expect(
            tester.getSemantics(find.text(label)),
            isSemantics(
              label: label,
              isButton: true,
              hasTapAction: true,
              isFocused: true,
            ),
          );
        }

        Future<void> hold(LogicalKeyboardKey key) async {
          await tester.sendKeyDownEvent(key);
          await tester.pump();
          await tester.sendKeyRepeatEvent(key);
          await tester.pump();
          await tester.sendKeyUpEvent(key);
        }

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expectButton('Bulk edit');
        await hold(LogicalKeyboardKey.enter);
        expectButton('Edit as rows');
        expect(find.widgetWithText(TextField, 'a: 1\n//b: 2'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        await tester.enterText(find.byType(TextField), 'a: 3\n//b: 2');
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expectButton('Edit as rows');
        await hold(LogicalKeyboardKey.space);
        expectButton('Bulk edit');
        expect(find.byType(BulkKvEditor), findsNothing);
        final expected = headers
            ? tab.config.copyWith(headers: {'a': '3', 'b': '2'})
            : tab.config.copyWith(url: 'https://x.test/?a=3');
        expect(bloc.state.tabs.single.config, expected);
        verifyZeroInteractions(sendRequestUseCase);
        await tester.pump(const Duration(seconds: 11));
      });
    }
  }

  testWidgets(
    'large translated label fits the focused toggle in a narrow pane',
    (tester) async {
      const width = 188.0;
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(
            Brightness.dark,
            isCompact: true,
            reduceEffects: true,
          ),
          locale: const Locale('pt'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                size: Size(width, 560),
                textScaler: TextScaler.linear(2),
              ),
              child: SizedBox(
                width: width,
                child: BulkModeToggle(bulk: true, onToggle: () => taps++),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      const label = 'Editar em linhas';
      final button = find.text(label);
      expect(tester.takeException(), isNull);
      expect(
        tester.getSemantics(button),
        isSemantics(label: label, isFocused: true),
      );
      expect(tester.getRect(button).right, lessThanOrEqualTo(width));
      final target = tester.getRect(find.byTooltip(label));
      await tester.tapAt(target.bottomRight - const Offset(1, 1));
      await tester.pump();
      expect(taps, 1);
      await tester.tapAt(target.topLeft + const Offset(1, 1));
      await tester.pump();
      expect(taps, 2);
    },
  );

  testWidgets('headers tab starts in row mode (no bulk editor)', (
    tester,
  ) async {
    await pumpHeadersTab(tester);
    expect(
      find.byType(KeyValueListEditor<Map<String, String>>),
      findsOneWidget,
    );
    expect(find.byType(BulkKvEditor), findsNothing);
    expect(find.byTooltip('Bulk edit'), findsOneWidget);
  });

  testWidgets('toggling headers to bulk shows the serialized block', (
    tester,
  ) async {
    await pumpHeadersTab(tester);
    await tester.tap(find.byTooltip('Bulk edit'));
    await tester.pumpAndSettle();

    expect(find.byType(BulkKvEditor), findsOneWidget);
    expect(find.byType(KeyValueListEditor<Map<String, String>>), findsNothing);
    // Seeded {'Accept': '*/*'} serialized into the text block.
    expect(find.widgetWithText(TextField, 'Accept: */*'), findsOneWidget);
    // The toggle now offers the reverse action.
    expect(find.byTooltip('Edit as rows'), findsOneWidget);
  });

  testWidgets('editing in bulk mode then back to rows reflects the parse', (
    tester,
  ) async {
    await pumpHeadersTab(tester);
    await tester.tap(find.byTooltip('Bulk edit'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Accept: */*\nX-Token: abc');
    await tester.pump();

    await tester.tap(find.byTooltip('Edit as rows'));
    await tester.pumpAndSettle();

    expect(
      find.byType(KeyValueListEditor<Map<String, String>>),
      findsOneWidget,
    );
    expect(find.text('X-Token'), findsOneWidget);
    expect(find.text('abc'), findsOneWidget);

    // Flush the 10s debounced-save timer the UpdateTab scheduled.
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('params tab also offers the bulk toggle', (tester) async {
    await pumpParamsTab(tester);
    expect(find.byTooltip('Bulk edit'), findsOneWidget);
  });

  testWidgets('headers bulk mode shows disabled rows with a // prefix', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 't',
      config: HttpRequestConfigEntity(
        id: 't',
        headers: {'Accept': '*/*', 'X-Auth': 'token'},
        disabledHeaderKeys: {'X-Auth'},
      ),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    await pumpTab(tester, bloc, const HeadersTabView(tabId: 't'));

    await tester.tap(find.byTooltip('Bulk edit'));
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(TextField, 'Accept: */*\n//X-Auth: token'),
      findsOneWidget,
    );
  });

  testWidgets('typing a // line in headers bulk mode disables that header', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 't',
      config: HttpRequestConfigEntity(id: 't', headers: {'Accept': '*/*'}),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    await pumpTab(tester, bloc, const HeadersTabView(tabId: 't'));

    await tester.tap(find.byTooltip('Bulk edit'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'Accept: */*\n//X-Auth: token',
    );
    await tester.pump();

    final config = bloc.state.tabs.first.config;
    expect(config.headers, {'Accept': '*/*', 'X-Auth': 'token'});
    expect(config.disabledHeaderKeys, {'X-Auth'});
    await tester.pump(const Duration(seconds: 11)); // flush debounced save
  });

  testWidgets('params bulk mode round-trips a parked row as a // line', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 't',
      config: HttpRequestConfigEntity(
        id: 't',
        url: 'https://x.test/?a=1',
        disabledParams: [ParkedParamEntity(key: 'b', value: '2', rowIndex: 1)],
      ),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);
    await pumpTab(tester, bloc, const ParamsTabView(tabId: 't'));

    await tester.tap(find.byTooltip('Bulk edit'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextField, 'a: 1\n//b: 2'), findsOneWidget);

    // Removing the // re-enables the param (URL gains b=2 at its position).
    await tester.enterText(find.byType(TextField), 'a: 1\nb: 2');
    await tester.pump();
    final config = bloc.state.tabs.first.config;
    expect(config.url, 'https://x.test/?a=1&b=2');
    expect(config.disabledParams, isEmpty);
    await tester.pump(const Duration(seconds: 11));
  });
}
