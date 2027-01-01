// Widget tests for AuthTabView: scheme selection reveals the right fields and
// edits round-trip into the tab's config.auth map. Uses a real TabsBloc fed by
// a mocked repository + use case alongside SettingsBloc, EnvironmentsBloc, and
// CollectionsBloc (required by TabVariableContextBuilder).

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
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
import 'package:getman/features/tabs/presentation/widgets/auth_tab_view.dart';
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

SettingsBloc _settingsBloc(SettingsEntity settings) {
  final save = MockSaveSettingsUseCase();
  when(() => save(any())).thenAnswer((_) async {});
  return SettingsBloc(saveSettingsUseCase: save, initialSettings: settings);
}

EnvironmentsBloc _environmentsBloc([
  List<EnvironmentEntity> environments = const [],
]) {
  final get = MockGetEnvironmentsUseCase();
  when(get.call).thenAnswer((_) async => environments);
  return EnvironmentsBloc(
    getEnvironmentsUseCase: get,
    saveEnvironmentsUseCase: MockSaveEnvironmentsUseCase(),
    putEnvironmentUseCase: MockPutEnvironmentUseCase(),
    deleteEnvironmentUseCase: MockDeleteEnvironmentUseCase(),
    initialEnvironments: environments,
  );
}

CollectionsBloc _collectionsBloc() {
  final get = MockGetCollectionsUseCase();
  when(get.call).thenAnswer((_) async => const <CollectionNodeEntity>[]);
  return CollectionsBloc(
    getCollectionsUseCase: get,
    saveCollectionsUseCase: MockSaveCollectionsUseCase(),
  );
}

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

Future<void> _pump(
  WidgetTester tester,
  TabsBloc bloc,
  String tabId, {
  List<EnvironmentEntity> environments = const [],
  String? activeEnvironmentId,
  ValueNotifier<bool>? visible,
}) async {
  final editor = AuthTabView(tabId: tabId);
  final settingsBloc = _settingsBloc(
    SettingsEntity(activeEnvironmentId: activeEnvironmentId),
  );
  addTearDown(settingsBloc.close);
  final environmentsBloc = _environmentsBloc(environments);
  addTearDown(environmentsBloc.close);
  final collectionsBloc = _collectionsBloc();
  addTearDown(collectionsBloc.close);

  await tester.pumpWidget(
    MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: bloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<EnvironmentsBloc>.value(value: environmentsBloc),
            BlocProvider<CollectionsBloc>.value(value: collectionsBloc),
          ],
          child: visible == null
              ? editor
              : ValueListenableBuilder(
                  valueListenable: visible,
                  child: editor,
                  builder: (_, shown, child) => Offstage(
                    offstage: !shown,
                    child: TickerMode(enabled: shown, child: child!),
                  ),
                ),
        ),
      ),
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

  HttpRequestTabEntity tabWithAuth(String tabId, Map<String, String> auth) =>
      HttpRequestTabEntity(
        tabId: tabId,
        config: HttpRequestConfigEntity(id: tabId, auth: auth),
      );

  testWidgets('queued URL and a new collection link survive a field edit', (
    tester,
  ) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tabWithAuth('t', const {'type': 'bearer', 'token': 'old'}),
    );
    addTearDown(bloc.close);
    await _pump(tester, bloc, 't');
    final input = tester.widget<TextField>(
      find.byKey(const ValueKey('auth_field_TOKEN')),
    );
    final original = bloc.state.activeTab!;
    bloc
      ..add(
        UpdateTab(
          original.copyWith(
            collectionNodeId: 'saved',
            collectionName: 'Example',
          ),
        ),
      )
      ..add(
        const EditTabText('t', TabTextField.url, 'https://updated.invalid/'),
      );
    input.controller!.text = 'edited';
    input.onChanged!('edited');
    await tester.pumpAndSettle();
    final current = bloc.state.activeTab!;
    expect(current.config.authConfig.token, 'edited');
    expect(current.config.url, 'https://updated.invalid/');
    expect(current.collectionNodeId, 'saved');
    expect(current.collectionName, 'Example');
    await tester.pump(const Duration(seconds: 11));
  });

  for (final (type, id, key) in [
    ('basic', 'USERNAME', 'username'),
    ('bearer', 'TOKEN', 'token'),
    ('apikey', 'VALUE', 'value'),
    ('oauth2', 'clientId', 'clientId'),
  ]) {
    testWidgets('auth $id keeps IME and focus through consecutive edits', (
      tester,
    ) async {
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        tabWithAuth('t', {'type': type, key: 'initial'}),
      );
      addTearDown(bloc.close);
      await _pump(tester, bloc, 't');
      final target = find.byKey(ValueKey('auth_field_$id'));
      await tester.showKeyboard(target);
      final field = tester.widget<TextField>(target);
      final controller = field.controller!;
      final focus = field.focusNode!;
      expect(focus.hasPrimaryFocus, isTrue);
      const editing = TextEditingValue(
        text: 'lápis',
        selection: TextSelection(baseOffset: 4, extentOffset: 1),
        composing: TextRange(start: 1, end: 4),
      );
      controller.text = 'láp';
      field.onChanged!(controller.text);
      controller.value = editing;
      field.onChanged!(editing.text);
      await tester.pump();

      expect(bloc.state.tabs.single.config.auth[key], editing.text);
      final current = tester.widget<TextField>(target.hitTestable());
      expect(current.controller, same(controller));
      expect(current.controller!.value, editing);
      expect(current.focusNode, same(focus));
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.pump(const Duration(seconds: 11));
    });
  }

  testWidgets('an auth restore wins after consecutive edits and offstage', (
    tester,
  ) async {
    HttpRequestTabEntity tab(String value) => tabWithAuth('t', {
      'type': 'basic',
      'username': value,
      'password': 'other',
    });
    final original = tab('base');
    final bloc = await _loadedBloc(repository, sendRequestUseCase, original);
    addTearDown(bloc.close);
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    await _pump(tester, bloc, 't', visible: visible);
    final target = find.byKey(const ValueKey('auth_field_USERNAME'));
    await tester.showKeyboard(target);
    final field = tester.widget<TextField>(target);
    for (final value in ['draft', 'latest']) {
      field.controller!.text = value;
      field.onChanged!(value);
    }
    bloc.add(UpdateTab(original));
    await tester.pump();
    expect(bloc.state.tabs.single.config.auth, original.config.auth);
    expect(tester.widget<TextField>(target).controller!.text, 'base');

    visible.value = false;
    await tester.pump();
    bloc.add(UpdateTab(tab('draft')));
    await tester.pump();
    visible.value = true;
    await tester.pump();
    expect(
      tester.widget<TextField>(target.hitTestable()).controller!.text,
      'draft',
    );
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('an external template can replace a focused auth field', (
    tester,
  ) async {
    final original = tabWithAuth('t', const {
      'type': 'basic',
      'username': 'base',
    });
    final bloc = await _loadedBloc(repository, sendRequestUseCase, original);
    addTearDown(bloc.close);
    await _pump(
      tester,
      bloc,
      't',
      environments: [
        EnvironmentEntity(
          id: 'e',
          name: 'Test',
          variables: const {'host': 'example.invalid'},
        ),
      ],
      activeEnvironmentId: 'e',
    );
    final target = find.byKey(const ValueKey('auth_field_USERNAME'));
    await tester.showKeyboard(target);
    bloc.add(
      UpdateTab(tabWithAuth('t', const {'type': 'basic', 'username': '{{ho'})),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tester.widget<TextField>(target).controller!.text, '{{ho');
    expect(tester.widget<TextField>(target).focusNode!.hasPrimaryFocus, isTrue);
    expect(
      tester.widget<TextField>(target).controller!.selection,
      const TextSelection.collapsed(offset: 4),
    );
    final suggestion = find.text('host').hitTestable();
    expect(suggestion, findsOneWidget);
    await tester.tap(suggestion);
    await tester.pump();
    expect(bloc.state.tabs.single.config.auth['username'], '{{host}}');
    await tester.pump(const Duration(seconds: 11));
  }, variant: TargetPlatformVariant.all());

  testWidgets('OAuth credentials and PKCE settings round trip', (tester) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tabWithAuth('t', const {}),
    );
    addTearDown(bloc.close);
    await _pump(tester, bloc, 't');
    await tester.tap(find.text('NO AUTH'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OAuth 2.0').last);
    await tester.pumpAndSettle();
    final id = find.byKey(const ValueKey('auth_field_clientId'));
    await tester.enterText(id, '{{client}}');
    await tester.pump();
    expect(
      bloc.state.tabs.byId('t')!.config.authConfig.oauth2.clientId,
      '{{client}}',
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('auth_field_clientSecret')),
          )
          .obscureText,
      isTrue,
    );
    await tester.tap(find.text('Client credentials').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Authorization code (PKCE)').last);
    await tester.pumpAndSettle();
    final config = bloc.state.tabs.byId('t')!.config.authConfig.oauth2;
    expect(config.pkce, isTrue);
    expect(config.clientId, '{{client}}');
    expect(
      find.byKey(const ValueKey('auth_field_redirect_uri')),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('defaults to NO AUTH with no credential fields', (tester) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tabWithAuth('t', const {}),
    );
    addTearDown(bloc.close);

    await _pump(tester, bloc, 't');

    expect(find.text('NO AUTH'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('selecting Bearer reveals the token field and edits round-trip', (
    tester,
  ) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tabWithAuth('t', const {}),
    );
    addTearDown(bloc.close);

    await _pump(tester, bloc, 't');

    // Open the type dropdown and pick Bearer.
    await tester.tap(find.text('NO AUTH'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('BEARER TOKEN').last);
    await tester.pumpAndSettle();

    // Token field is now present.
    expect(find.byType(TextField), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'sk-123');
    await tester.pump();

    expect(bloc.state.tabs.byId('t')!.config.auth, {
      'type': 'bearer',
      'token': 'sk-123',
    });

    // Let the bloc's 10s debounced-save timer fire so no timer is pending
    // when the widget tree is torn down.
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('renders an existing bearer token prefilled', (tester) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tabWithAuth('t', const {'type': 'bearer', 'token': 'preset'}),
    );
    addTearDown(bloc.close);

    await _pump(tester, bloc, 't');

    expect(find.text('BEARER TOKEN'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'preset'), findsOneWidget);
  });

  testWidgets('api key in query mode round-trips addTo=query', (tester) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tabWithAuth('t', const {}),
    );
    addTearDown(bloc.close);

    await _pump(tester, bloc, 't');

    await tester.tap(find.text('NO AUTH'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('API KEY').last);
    await tester.pumpAndSettle();

    // KEY + VALUE fields present.
    expect(find.byType(TextField), findsNWidgets(2));
    await tester.enterText(find.byType(TextField).at(0), 'api_key');
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(1), 'v');
    await tester.pump();

    // Switch ADD TO -> QUERY PARAM.
    await tester.tap(find.text('HEADER'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('QUERY PARAM').last);
    await tester.pumpAndSettle();

    expect(bloc.state.tabs.byId('t')!.config.auth, {
      'type': 'apikey',
      'key': 'api_key',
      'value': 'v',
      'addTo': 'query',
    });

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
    'a later external change equal to a stale past emission is not wrongly '
    'suppressed — regression guard (A7)',
    (tester) async {
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        tabWithAuth('t', const {'type': 'bearer', 'token': ''}),
      );
      addTearDown(bloc.close);

      await _pump(tester, bloc, 't');

      // 1. The widget emits token='X' itself (sets internal _lastEmitted).
      await tester.enterText(
        find.byKey(const ValueKey('auth_field_TOKEN')),
        'X',
      );
      await tester.pump();
      expect(bloc.state.tabs.byId('t')!.config.auth['token'], 'X');

      // 2. A genuinely external change to token='Y' arrives (e.g. collection
      // link resolved, or another widget updated the tab). The listener
      // applies it (Y != stale _lastEmitted 'X').
      final afterX = bloc.state.tabs.byId('t')!;
      bloc.add(
        UpdateTab(
          afterX.copyWith(
            config: afterX.config.copyWith(
              auth: const {'type': 'bearer', 'token': 'Y'},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.widgetWithText(TextField, 'Y'),
        findsOneWidget,
        reason: 'the genuinely external Y change must be reflected',
      );

      // 3. A further external change reverts token back to 'X' — the SAME
      // value as the widget's old (stale) emission. This must still be
      // applied, not suppressed as if it were an echo of step 1.
      final afterY = bloc.state.tabs.byId('t')!;
      bloc.add(
        UpdateTab(
          afterY.copyWith(
            config: afterY.config.copyWith(
              auth: const {'type': 'bearer', 'token': 'X'},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.widgetWithText(TextField, 'X'),
        findsOneWidget,
        reason:
            '_lastEmitted must be cleared after applying the external Y '
            'change, or this later external X change is wrongly suppressed '
            'as a stale echo',
      );

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'TOKEN field shows {{var}} autocomplete overlay and accepts suggestion',
    (tester) async {
      final env = EnvironmentEntity(
        id: 'env1',
        name: 'Test',
        variables: const {'host': 'example.com'},
      );
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        tabWithAuth('t', const {'type': 'bearer', 'token': ''}),
      );
      addTearDown(bloc.close);

      await _pump(
        tester,
        bloc,
        't',
        environments: [env],
        activeEnvironmentId: 'env1',
      );

      // Enter text that triggers autocomplete for the 'host' variable.
      await tester.enterText(
        find.byKey(const ValueKey('auth_field_TOKEN')),
        '{{ho',
      );
      await tester.pumpAndSettle();

      // The 'host' suggestion must appear in the overlay.
      expect(find.text('host'), findsOneWidget);

      // Tap the suggestion to accept it.
      await tester.tap(find.text('host'));
      await tester.pumpAndSettle();

      // The token in the bloc state should be fully completed.
      expect(bloc.state.tabs.byId('t')!.config.auth['token'], '{{host}}');

      // Flush the debounced-save timer.
      await tester.pump(const Duration(seconds: 11));
    },
  );

  group('secret masking (B3)', () {
    TextField fieldByKey(WidgetTester tester, String key) =>
        tester.widget<TextField>(find.byKey(ValueKey(key)));

    testWidgets(
      'bearer TOKEN is obscured by default; the eye toggle reveals and '
      're-hides without touching the value',
      (tester) async {
        final bloc = await _loadedBloc(
          repository,
          sendRequestUseCase,
          tabWithAuth('t', const {'type': 'bearer', 'token': 'sk-secret'}),
        );
        addTearDown(bloc.close);

        await _pump(tester, bloc, 't');

        expect(fieldByKey(tester, 'auth_field_TOKEN').obscureText, isTrue);

        await tester.tap(find.byKey(const ValueKey('auth_reveal_TOKEN')));
        await tester.pump();
        expect(fieldByKey(tester, 'auth_field_TOKEN').obscureText, isFalse);

        await tester.tap(find.byKey(const ValueKey('auth_reveal_TOKEN')));
        await tester.pump();
        expect(fieldByKey(tester, 'auth_field_TOKEN').obscureText, isTrue);

        expect(
          bloc.state.tabs.byId('t')!.config.auth['token'],
          'sk-secret',
          reason: 'reveal toggling must never mutate the stored value',
        );

        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets(
      'basic PASSWORD is obscured with a reveal toggle; USERNAME stays '
      'plain',
      (tester) async {
        final bloc = await _loadedBloc(
          repository,
          sendRequestUseCase,
          tabWithAuth('t', const {
            'type': 'basic',
            'username': 'u',
            'password': 'p',
          }),
        );
        addTearDown(bloc.close);

        await _pump(tester, bloc, 't');

        expect(fieldByKey(tester, 'auth_field_USERNAME').obscureText, isFalse);
        expect(fieldByKey(tester, 'auth_field_PASSWORD').obscureText, isTrue);
        expect(
          find.byKey(const ValueKey('auth_reveal_USERNAME')),
          findsNothing,
        );

        await tester.tap(find.byKey(const ValueKey('auth_reveal_PASSWORD')));
        await tester.pump();
        expect(fieldByKey(tester, 'auth_field_PASSWORD').obscureText, isFalse);

        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets(
      'api key VALUE is obscured with a reveal toggle; KEY stays plain',
      (tester) async {
        final bloc = await _loadedBloc(
          repository,
          sendRequestUseCase,
          tabWithAuth('t', const {'type': 'apikey', 'key': 'k', 'value': 'v'}),
        );
        addTearDown(bloc.close);

        await _pump(tester, bloc, 't');

        expect(fieldByKey(tester, 'auth_field_KEY').obscureText, isFalse);
        expect(fieldByKey(tester, 'auth_field_VALUE').obscureText, isTrue);

        await tester.tap(find.byKey(const ValueKey('auth_reveal_VALUE')));
        await tester.pump();
        expect(fieldByKey(tester, 'auth_field_VALUE').obscureText, isFalse);

        await tester.pump(const Duration(seconds: 11));
      },
    );
  });
}
