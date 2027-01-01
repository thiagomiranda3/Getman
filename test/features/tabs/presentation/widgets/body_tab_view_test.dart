// Widget tests for BodyTabView: the body-type selector switches the active
// editor and form rows round-trip into config.formFields; the NONE hint,
// the BINARY file picker (mocked platform channel), and the RAW beautify
// button (both format and no-op outcomes).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/json_utils.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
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
import 'package:getman/features/tabs/presentation/widgets/body_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/code_find_panel.dart';
import 'package:getman/features/tabs/presentation/widgets/form_data_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/request_mode_button.dart';
import 'package:getman/main.dart' show buildAppShortcuts;
import 'package:mocktail/mocktail.dart';
import 'package:re_editor/re_editor.dart';

import '../../../../support/test_file_picker.dart';

class MockTabsRepository extends Mock implements TabsRepository;

class MockSendRequestUseCase extends Mock implements SendRequestUseCase;

class _MockSaveSettingsUseCase extends Mock implements SaveSettingsUseCase;

class _MockGetEnvironmentsUseCase extends Mock
    implements GetEnvironmentsUseCase;

class _MockSaveEnvironmentsUseCase extends Mock
    implements SaveEnvironmentsUseCase;

class _MockPutEnvironmentUseCase extends Mock implements PutEnvironmentUseCase;

class _MockDeleteEnvironmentUseCase extends Mock
    implements DeleteEnvironmentUseCase;

class _MockGetCollectionsUseCase extends Mock implements GetCollectionsUseCase;

class _MockSaveCollectionsUseCase extends Mock
    implements SaveCollectionsUseCase;

class _FakeConfig extends Fake implements HttpRequestConfigEntity;

class _FakePanel extends Fake implements PanelEntity;

// Minimal SettingsBloc with no active environment (no env/collection vars;
// dynamic built-ins remain suggestable, so fields still wire autocomplete).
SettingsBloc _settingsBloc() {
  final save = _MockSaveSettingsUseCase();
  when(() => save(any())).thenAnswer((_) async {});
  return SettingsBloc(
    saveSettingsUseCase: save,
    initialSettings: const SettingsEntity(),
  );
}

// Minimal EnvironmentsBloc with no environments.
EnvironmentsBloc _environmentsBloc() {
  final get = _MockGetEnvironmentsUseCase();
  when(get.call).thenAnswer((_) async => const []);
  return EnvironmentsBloc(
    getEnvironmentsUseCase: get,
    saveEnvironmentsUseCase: _MockSaveEnvironmentsUseCase(),
    putEnvironmentUseCase: _MockPutEnvironmentUseCase(),
    deleteEnvironmentUseCase: _MockDeleteEnvironmentUseCase(),
  );
}

// Minimal CollectionsBloc with no collections.
CollectionsBloc _collectionsBloc() {
  final get = _MockGetCollectionsUseCase();
  when(get.call).thenAnswer((_) async => const <CollectionNodeEntity>[]);
  return CollectionsBloc(
    getCollectionsUseCase: get,
    saveCollectionsUseCase: _MockSaveCollectionsUseCase(),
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

Future<CodeLineEditingController> _pump(
  WidgetTester tester,
  TabsBloc bloc,
  String tabId, {
  bool reduced = false,
  Widget Function(Widget)? frame,
}) async {
  final controller = CodeLineEditingController();
  final variablesController = CodeLineEditingController();
  addTearDown(variablesController.dispose);
  // TabVariableContextBuilder (used by FormDataEditor + the body editor)
  // requires all four blocs. Build eagerly — when() stubs must not run inside
  // pumpWidget callbacks. Close via addTearDown so handlers don't outlive it.
  final settingsBloc = _settingsBloc();
  addTearDown(settingsBloc.close);
  final environmentsBloc = _environmentsBloc();
  addTearDown(environmentsBloc.close);
  final collectionsBloc = _collectionsBloc();
  addTearDown(collectionsBloc.close);
  final body = BodyTabView(
    tabId: tabId,
    controller: controller,
    variablesController: variablesController,
  );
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
          child: frame?.call(body) ?? body,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _checkBodyShortcuts(
  WidgetTester tester,
  TabsBloc bloc, {
  required bool useMeta,
}) async {
  var sends = 0;
  final visible = ValueNotifier(true);
  addTearDown(visible.dispose);
  final controller = await _pump(
    tester,
    bloc,
    't',
    frame: (body) => Shortcuts(
      shortcuts: buildAppShortcuts(useMeta: useMeta),
      child: Actions(
        actions: {
          SendRequestIntent: CallbackAction<SendRequestIntent>(
            onInvoke: (_) => sends++,
          ),
        },
        child: ValueListenableBuilder(
          valueListenable: visible,
          child: body,
          builder: (_, active, child) => Offstage(
            offstage: !active,
            child: ExcludeFocus(
              excluding: !active,
              child: TickerMode(enabled: active, child: child!),
            ),
          ),
        ),
      ),
    ),
  );
  addTearDown(controller.dispose);
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.pump();
  expect(tester.getSemantics(find.text('RAW')), isSemantics(isFocused: true));
  final modifier = useMeta
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump();
  expect(sends, 1);
  expect(bloc.state.tabs.single.config.bodyType, BodyType.none);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pump();
  expect(sends, 1);
  final raw = bloc.state.tabs.single;
  expect(raw.config.bodyType, BodyType.raw);

  visible.value = false;
  await tester.pump();
  bloc.add(
    UpdateTab(
      raw.copyWith(config: raw.config.withBodyType(BodyType.urlencoded)),
    ),
  );
  await tester.pump();
  visible.value = true;
  await tester.pump();
  expect(
    tester.getSemantics(find.text('FORM').hitTestable()),
    isSemantics(isSelected: true),
  );
  expect(
    tester.getSemantics(find.text('RAW')),
    isSemantics(isSelected: false, isFocused: false),
  );
  await tester.pump(const Duration(seconds: 11));
}

void main() {
  installTestFilePicker();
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
    // Required by _settingsBloc() → when(() => save(any())) where save takes
    // a SettingsEntity; mocktail needs a fallback for sound null safety.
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

  HttpRequestTabEntity tab(
    BodyType type, {
    List<MultipartFieldEntity> fields = const [],
    String? bodyFilePath,
  }) => HttpRequestTabEntity(
    tabId: 't',
    config: HttpRequestConfigEntity(
      id: 't',
      bodyType: type,
      formFields: fields,
      bodyFilePath: bodyFilePath,
    ),
  );

  /// Stubs file_picker's platform channel so tapping CHOOSE FILE resolves to
  /// [files] (each map needs at least name/path/size) — null means the user
  /// cancelled the native dialog.
  void mockFilePickerChannel(
    WidgetTester tester,
    List<Map<String, Object?>>? files,
  ) {
    const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => files,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
  }

  testWidgets('queued text and custom headers survive a body mode change', (
    tester,
  ) async {
    final tabBefore = tab(BodyType.raw);
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tabBefore);
    addTearDown(bloc.close);
    final editor = await _pump(tester, bloc, 't');
    addTearDown(editor.dispose);
    final button = tester.widget<RequestModeButton>(
      find
          .ancestor(
            of: find.text('GRAPHQL'),
            matching: find.byType(RequestModeButton),
          )
          .first,
    );
    bloc
      ..add(
        UpdateTab(
          tabBefore.copyWith(
            config: tabBefore.config.copyWith(
              headers: const {
                'Content-Type': 'application/example',
                'X-Local': 'latest',
              },
            ),
          ),
        ),
      )
      ..add(const EditTabText('t', TabTextField.body, 'query { updated }'));
    button.onTap();
    await tester.pumpAndSettle();
    final config = bloc.state.activeTab!.config;
    expect(config.bodyType, BodyType.graphql);
    expect(config.body, 'query { updated }');
    expect(config.headers, {
      'Content-Type': 'application/example',
      'X-Local': 'latest',
    });
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('defaults to RAW with the JSON code editor', (tester) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tab(BodyType.raw),
    );
    addTearDown(bloc.close);

    final controller = await _pump(tester, bloc, 't');
    addTearDown(controller.dispose);

    expect(find.text('RAW'), findsOneWidget);
    expect(find.byType(CodeEditor), findsOneWidget);
    expect(find.byType(FormDataEditor), findsNothing);
  });

  for (final meta in [false, true]) {
    testWidgets(
      'body keyboard preserves Send and offstage updates, meta=$meta',
      (tester) async {
        final bloc = await _loadedBloc(
          repository,
          sendRequestUseCase,
          tab(BodyType.none),
        );
        addTearDown(bloc.close);
        await _checkBodyShortcuts(tester, bloc, useMeta: meta);
      },
    );
  }

  for (final reduced in [false, true]) {
    testWidgets('body keyboard reveals wrapped choices, reduced=$reduced', (
      tester,
    ) async {
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        tab(BodyType.none),
      );
      addTearDown(bloc.close);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final controller = await _pump(
        tester,
        bloc,
        't',
        reduced: reduced,
        frame: (child) => Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 284,
            height: 66,
            child: SingleChildScrollView(
              controller: scroll,
              child: SizedBox(height: 540, child: child),
            ),
          ),
        ),
      );
      addTearDown(controller.dispose);
      Finder chip(String id) => find.byKey(ValueKey('bodytype_$id'));
      expect(chip('GRAPHQL').hitTestable(), findsNothing);
      final viewport = tester.getRect(
        find.byWidgetPredicate(
          (w) => w is SingleChildScrollView && w.controller == scroll,
        ),
      );
      void expectVisible(Finder target) {
        expect(target.hitTestable(), findsOneWidget);
        final rect = tester.getRect(target);
        expect(rect.top, greaterThanOrEqualTo(viewport.top));
        expect(rect.bottom, lessThanOrEqualTo(viewport.bottom));
      }

      final focusRing = find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.position == DecorationPosition.foreground &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).border != null,
      );
      const choices = ['NONE', 'RAW', 'FORM', 'MULTIPART', 'BINARY', 'GRAPHQL'];
      for (final id in choices) {
        final target = chip(id);
        final size = tester.getSize(target);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expectVisible(target);
        expect(tester.getSize(target), size);
        expect(focusRing, findsOneWidget);
        expect(
          find.descendant(of: target, matching: focusRing),
          findsOneWidget,
        );
        expect(
          tester.getSemantics(target),
          isSemantics(
            isButton: true,
            hasTapAction: true,
            isFocused: true,
            hasSelectedState: true,
            isSelected: id == 'NONE',
            isInMutuallyExclusiveGroup: true,
          ),
          reason: id,
        );
        if (id == 'NONE') expect(scroll.offset, 0);
      }
      expect(scroll.offset, greaterThan(0));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      for (final id in choices.reversed.skip(1)) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expectVisible(chip(id));
        expect(tester.getSemantics(chip(id)), isSemantics(isFocused: true));
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(bloc.state.tabs.single.config.bodyType, BodyType.none);
      verifyZeroInteractions(sendRequestUseCase);
    });
  }

  testWidgets('body keyboard selects only the focused type and keeps drafts', (
    tester,
  ) async {
    const config = HttpRequestConfigEntity(
      id: 't',
      bodyType: BodyType.none,
      body: '{"draft":true}',
      formFields: [MultipartFieldEntity(name: 'field', value: '{{draft}}')],
      headers: {'Content-Type': 'application/custom'},
    );
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      const HttpRequestTabEntity(tabId: 't', config: config),
    );
    addTearDown(bloc.close);
    final controller = await _pump(tester, bloc, 't');
    addTearDown(controller.dispose);

    for (final (label, key, type) in [
      ('NONE', LogicalKeyboardKey.enter, BodyType.none),
      ('RAW', LogicalKeyboardKey.space, BodyType.raw),
      ('FORM', LogicalKeyboardKey.numpadEnter, BodyType.urlencoded),
      ('MULTIPART', LogicalKeyboardKey.enter, BodyType.multipart),
      ('BINARY', LogicalKeyboardKey.space, BodyType.binary),
      ('GRAPHQL', LogicalKeyboardKey.enter, BodyType.graphql),
    ]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final chip = find.byKey(ValueKey('bodytype_$label'));
      final rect = tester.getRect(chip);
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(bloc.state.tabs.single.config, config.withBodyType(type));
      expect(tester.getRect(chip), rect);
      expect(
        tester.getSemantics(chip),
        isSemantics(isFocused: true, isSelected: true),
      );
      final selected = find.byWidgetPredicate(
        (w) => w is Text && w.style?.decoration == TextDecoration.underline,
      );
      expect(find.descendant(of: chip, matching: selected), findsOneWidget);
    }
    verifyZeroInteractions(sendRequestUseCase);
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('raw JSON syntax advisory follows enabled Content-Type', (
    tester,
  ) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tab(BodyType.raw),
    );
    addTearDown(bloc.close);
    final controller = await _pump(tester, bloc, 't');
    addTearDown(controller.dispose);
    final advisory = find.byKey(const ValueKey('body-json-validation-error'));
    controller.text = '{"broken": ]}';
    await tester.pump(const Duration(milliseconds: 300));
    expect(advisory.hitTestable(), findsOneWidget);

    Future<void> changeHeaders(
      Map<String, String> headers, {
      Set<String> disabled = const {},
    }) async {
      final current = bloc.state.tabs.byId('t')!;
      final changed = current.copyWith(
        config: current.config.copyWith(
          headers: headers,
          disabledHeaderKeys: disabled,
        ),
      );
      final emitted = bloc.stream.firstWhere(
        (state) => state.tabs.byId('t')!.config == changed.config,
      );
      bloc.add(UpdateTab(changed));
      await emitted;
      await tester.pump();
    }

    await changeHeaders({'content-type': 'text/plain'});
    expect(advisory, findsNothing);
    // A disabled explicit header restores the wire's implied JSON default.
    await changeHeaders(
      {'content-type': 'text/plain'},
      disabled: {'content-type'},
    );
    expect(advisory.hitTestable(), findsOneWidget);
    await changeHeaders({
      'CONTENT-TYPE': 'Application/Problem+JSON; charset=utf-8',
    });
    expect(advisory.hitTestable(), findsOneWidget);
    await changeHeaders({'Content-Type': 'application/xml'});
    expect(advisory, findsNothing);
    await changeHeaders({});
    expect(advisory.hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('GraphQL validates VARIABLES while QUERY keeps completion', (
    tester,
  ) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tab(BodyType.graphql),
    );
    addTearDown(bloc.close);
    final queryController = await _pump(tester, bloc, 't');
    addTearDown(queryController.dispose);
    final editors = tester.widgetList<CodeEditor>(find.byType(CodeEditor));
    final variablesController = editors.last.controller!;
    final advisory = find.byKey(const ValueKey('body-json-validation-error'));
    queryController.text = 'query { viewer { id } }';
    variablesController.text = '{"id": ]}';
    await tester.pump(const Duration(milliseconds: 300));
    expect(advisory.hitTestable(), findsOneWidget);
    variablesController.text = '{"id": {{userId}}}';
    await tester.pump(const Duration(milliseconds: 300));
    expect(advisory, findsNothing);
    // Dynamic variables are available without any saved environment or
    // dictionary provider; query completion must use the same live context.
    editors.first.focusNode!.requestFocus();
    await tester.pump();
    queryController
      ..text = '{{'
      ..selection = const CodeLineSelection.collapsed(index: 0, offset: 2);
    await tester.pump();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(find.text(r'$guid').hitTestable(), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    expect(advisory, findsNothing);
  });

  testWidgets('tapping FORM switches the body type and shows FormDataEditor', (
    tester,
  ) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tab(BodyType.raw),
    );
    addTearDown(bloc.close);

    final controller = await _pump(tester, bloc, 't');
    addTearDown(controller.dispose);

    await tester.tap(find.text('FORM'));
    await tester.pumpAndSettle();

    expect(bloc.state.tabs.byId('t')!.config.bodyType, BodyType.urlencoded);
    expect(find.byType(FormDataEditor), findsOneWidget);
    expect(find.byType(CodeEditor), findsNothing);

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('urlencoded form rows round-trip into config.formFields', (
    tester,
  ) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tab(BodyType.urlencoded),
    );
    addTearDown(bloc.close);

    final controller = await _pump(tester, bloc, 't');
    addTearDown(controller.dispose);

    // One empty row → name + value fields.
    expect(find.byType(TextField), findsNWidgets(2));
    await tester.enterText(find.byType(TextField).at(0), 'a');
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(1), 'b');
    await tester.pump();

    expect(bloc.state.tabs.byId('t')!.config.formFields, const [
      MultipartFieldEntity(name: 'a', value: 'b'),
    ]);

    await tester.pump(const Duration(seconds: 11));
  });

  group('Active form rows', () {
    const first = MultipartFieldEntity(name: 'tag', value: 'first');
    const upload = MultipartFieldEntity(
      name: 'photo',
      isFile: true,
      filePath: '/tmp/example.png',
      contentType: 'image/png',
    );
    const second = MultipartFieldEntity(name: 'tag', value: 'second');

    Future<TabsBloc> showForm(WidgetTester tester, {bool form = false}) async {
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        tab(
          form ? BodyType.urlencoded : BodyType.multipart,
          fields: const [first, upload, second],
        ),
      );
      addTearDown(bloc.close);
      final editor = await _pump(tester, bloc, 't');
      addTearDown(editor.dispose);
      return bloc;
    }

    testWidgets('switching to Form hides files without losing their place', (
      tester,
    ) async {
      final bloc = await showForm(tester);
      expect(find.text('example.png').hitTestable(), findsOneWidget);
      await tester.tap(find.text('FORM'));
      await tester.pumpAndSettle();
      expect(find.text('example.png'), findsNothing);
      expect(find.text('photo'), findsNothing);
      expect(find.byIcon(Icons.upload_file), findsNothing);
      expect(find.byType(TextField), findsNWidgets(6));
      await tester.enterText(find.byType(TextField).at(3), 'edited');
      await tester.pumpAndSettle();
      final expected = [first, upload, second.copyWith(value: 'edited')];
      expect(bloc.state.activeTab!.config.formFields, expected);
      await tester.pump(const Duration(seconds: 11));
      final saved =
          verify(() => repository.putTab(captureAny())).captured.last
              as HttpRequestTabEntity;
      expect(saved.config.bodyType, BodyType.urlencoded);
      expect(saved.config.formFields, expected);
      await tester.tap(find.text('MULTIPART'));
      await tester.pumpAndSettle();
      expect(find.text('example.png').hitTestable(), findsOneWidget);
      expect(find.text('edited').hitTestable(), findsOneWidget);
      expect(bloc.state.activeTab!.config.formFields, expected);
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets(
      'a reopened Form deletes and undoes the chosen duplicate only',
      (tester) async {
        final bloc = await showForm(tester, form: true);
        await tester.tap(find.byIcon(Icons.delete_outline).at(1));
        await tester.pumpAndSettle();
        expect(bloc.state.activeTab!.config.formFields, const [first, upload]);
        await tester.enterText(find.byType(TextField).at(1), 'newer');
        await tester.pump();
        await tester.tap(find.text('UNDO').hitTestable());
        await tester.pumpAndSettle();
        expect(bloc.state.activeTab!.config.formFields, [
          first.copyWith(value: 'newer'),
          upload,
          second,
        ]);
        expect(find.text('photo'), findsNothing);
        expect(find.text('second'), findsOneWidget);
        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets('Undo on an attachment restores its metadata and position', (
      tester,
    ) async {
      final bloc = await showForm(tester);
      await tester.tap(find.byIcon(Icons.delete_outline).at(1));
      await tester.pumpAndSettle();
      expect(bloc.state.activeTab!.config.formFields, const [first, second]);
      await tester.tap(find.text('UNDO').hitTestable());
      await tester.pumpAndSettle();
      expect(bloc.state.activeTab!.config.formFields, const [
        first,
        upload,
        second,
      ]);
      expect(find.text('example.png'), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('Form always has a text entry after an unfinished file', (
      tester,
    ) async {
      final bloc = await showForm(tester);
      await tester.tap(find.byIcon(Icons.attach_file).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('FORM'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(6));
      expect(find.text('CHOOSE FILE'), findsNothing);
      await tester.enterText(find.byType(TextField).at(4), 'extra');
      await tester.pump();
      expect(bloc.state.activeTab!.config.formFields, const [
        first,
        upload,
        second,
        MultipartFieldEntity(name: 'extra'),
      ]);
      expect(find.byType(TextField), findsNWidgets(8));
      await tester.pump(const Duration(seconds: 11));
    });
  });

  testWidgets('multipart shows the file-toggle affordance', (tester) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tab(BodyType.multipart),
    );
    addTearDown(bloc.close);

    final controller = await _pump(tester, bloc, 't');
    addTearDown(controller.dispose);

    // multipart rows expose an attach-file toggle (urlencoded does not).
    expect(find.byIcon(Icons.attach_file), findsOneWidget);
  });

  testWidgets('beautify button drops below the find panel while it is open', (
    tester,
  ) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tab(BodyType.raw),
    );
    addTearDown(bloc.close);

    final controller = await _pump(tester, bloc, 't');
    addTearDown(controller.dispose);

    final beautify = find.widgetWithIcon(IconButton, Icons.auto_fix_high);
    final closedTop = tester.getTopLeft(beautify).dy;

    // Open find mode the same way the Cmd/Ctrl+F shortcut does. The editor
    // must expose its find controller for the Beautify overlay to react.
    final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
    expect(
      editor.findController,
      isNotNull,
      reason:
          'the raw body editor owns the find controller so the beautify '
          'button can move out of the way of the find panel',
    );
    editor.findController!.findMode();
    await tester.pumpAndSettle();

    // The panel overlays the editor's top edge; the beautify button must
    // clear it rather than covering its close button.
    final closeButton = find.descendant(
      of: find.byType(CodeFindPanel),
      matching: find.widgetWithIcon(IconButton, Icons.close),
    );
    expect(closeButton, findsOneWidget);
    expect(
      tester.getRect(beautify).overlaps(tester.getRect(closeButton)),
      isFalse,
    );
    expect(
      tester.getTopLeft(beautify).dy,
      greaterThanOrEqualTo(closedTop + kFindPanelHeight),
    );

    // Closing the panel restores the resting position.
    editor.findController!.close();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(beautify).dy, closedTop);
  });

  testWidgets('GRAPHQL shows the query + variables panes', (tester) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tab(BodyType.graphql),
    );
    addTearDown(bloc.close);

    final controller = await _pump(tester, bloc, 't');
    addTearDown(controller.dispose);

    expect(find.text('GRAPHQL'), findsOneWidget);
    expect(find.text('QUERY'), findsOneWidget);
    expect(find.text('VARIABLES (JSON)'), findsOneWidget);
    // Two code editors: query + variables.
    expect(find.byType(CodeEditor), findsNWidgets(2));
  });

  testWidgets('beautify tooltip carries the platform shortcut hint', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;

    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tab(BodyType.raw),
    );
    addTearDown(bloc.close);

    final controller = await _pump(tester, bloc, 't');
    addTearDown(controller.dispose);
    // Reset within the body: the testWidgets invariant check runs before
    // addTearDown, and it forbids a leaked foundation debug override.
    debugDefaultTargetPlatformOverride = null;

    expect(
      find.byTooltip(
        'Beautify JSON — '
        '${shortcutHint(AppShortcutAction.beautifyJson, useMeta: true)}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('NONE shows the empty-body hint and no editor', (tester) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tab(BodyType.none),
    );
    addTearDown(bloc.close);

    final controller = await _pump(tester, bloc, 't');
    addTearDown(controller.dispose);

    expect(find.text('THIS REQUEST HAS NO BODY'), findsOneWidget);
    expect(find.byType(CodeEditor), findsNothing);
    expect(find.byType(FormDataEditor), findsNothing);
  });

  const attachment = MultipartFieldEntity(
    name: 'photo',
    isFile: true,
    filePath: '/old/picture.jpg',
  );
  _filePickerTests(
    attachment,
    (type) => _loadedBloc(
      repository,
      sendRequestUseCase,
      tab(type, bodyFilePath: '/old/photo.bin', fields: const [attachment]),
    ),
  );

  group('BINARY body picker', () {
    testWidgets('with no file selected shows the CHOOSE FILE prompt', (
      tester,
    ) async {
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        tab(BodyType.binary),
      );
      addTearDown(bloc.close);

      final controller = await _pump(tester, bloc, 't');
      addTearDown(controller.dispose);

      expect(find.text('NO FILE SELECTED'), findsOneWidget);
      expect(find.text('CHOOSE FILE'), findsOneWidget);
    });

    testWidgets('with a saved file path shows its basename and CHANGE FILE', (
      tester,
    ) async {
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        tab(BodyType.binary, bodyFilePath: '/tmp/uploads/payload.bin'),
      );
      addTearDown(bloc.close);

      final controller = await _pump(tester, bloc, 't');
      addTearDown(controller.dispose);

      expect(find.text('payload.bin'), findsOneWidget);
      expect(find.text('CHANGE FILE'), findsOneWidget);
      expect(find.text('NO FILE SELECTED'), findsNothing);
    });

    testWidgets('picking a file stores its path on config.bodyFilePath', (
      tester,
    ) async {
      mockFilePickerChannel(tester, [
        {
          'name': 'upload.bin',
          'path': '/tmp/picked/upload.bin',
          'size': 3,
          'bytes': null,
          'identifier': null,
        },
      ]);
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        tab(BodyType.binary),
      );
      addTearDown(bloc.close);

      final controller = await _pump(tester, bloc, 't');
      addTearDown(controller.dispose);

      await tester.tap(find.text('CHOOSE FILE'));
      await tester.pumpAndSettle();

      expect(
        bloc.state.tabs.byId('t')!.config.bodyFilePath,
        '/tmp/picked/upload.bin',
      );
      expect(find.text('upload.bin'), findsOneWidget);
      expect(find.text('CHANGE FILE'), findsOneWidget);

      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('a pathless pick (web) explains and stores nothing', (
      tester,
    ) async {
      mockFilePickerChannel(tester, [
        {
          'name': 'upload.bin',
          'path': null,
          'size': 0,
          'bytes': null,
          'identifier': null,
        },
      ]);
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        tab(BodyType.binary),
      );
      addTearDown(bloc.close);

      final controller = await _pump(tester, bloc, 't');
      addTearDown(controller.dispose);

      await tester.tap(find.text('CHOOSE FILE'));
      await tester.pumpAndSettle();

      expect(
        find.text('Binary bodies need the desktop or mobile app.'),
        findsOneWidget,
      );
      expect(bloc.state.tabs.byId('t')!.config.bodyFilePath, isNull);

      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('cancelling the native dialog leaves the config untouched', (
      tester,
    ) async {
      mockFilePickerChannel(tester, null);
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        tab(BodyType.binary),
      );
      addTearDown(bloc.close);

      final controller = await _pump(tester, bloc, 't');
      addTearDown(controller.dispose);

      await tester.tap(find.text('CHOOSE FILE'));
      await tester.pumpAndSettle();

      expect(bloc.state.tabs.byId('t')!.config.bodyFilePath, isNull);
      expect(find.text('NO FILE SELECTED'), findsOneWidget);
    });
  });

  group('RAW beautify button', () {
    testWidgets('valid JSON formatting speaks for itself in the editor', (
      tester,
    ) async {
      const ugly = '{"a":1,"b":[2,3]}';
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        tab(BodyType.raw),
      );
      addTearDown(bloc.close);

      final controller = await _pump(tester, bloc, 't');
      addTearDown(controller.dispose);
      controller.text = ugly;
      await tester.pump();

      // Keep the editor event and its fold analysis in the test binding's
      // zone. Only worker I/O needs the real event loop.
      final expected = await tester.runAsync(() => JsonUtils.prettify(ugly));
      await tester.tap(find.widgetWithIcon(IconButton, Icons.auto_fix_high));
      for (var i = 0; i < 100 && controller.text == ugly; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(expected, isNot(ugly));
      expect(controller.text, expected);
      expect(find.byType(SnackBar), findsNothing);

      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('format and close cannot change the next editor', (
      tester,
    ) async {
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        tab(BodyType.raw),
      );
      addTearDown(bloc.close);
      final original = await _pump(tester, bloc, 't');
      addTearDown(original.dispose);
      final source = '{"first":"${'x' * 10000}"}';
      original.text = source;
      // Finish the mobile editor's initial cursor setup before the tap.
      // There is no delay between requesting Format and closing the tab.
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(find.widgetWithIcon(IconButton, Icons.auto_fix_high));
      await tester.pumpWidget(const SizedBox());
      final current = await _pump(tester, bloc, 't');
      addTearDown(current.dispose);
      current.text = '{"second":true}';
      await tester.runAsync(() => JsonUtils.prettify(source));
      await tester.pumpAndSettle();
      expect(current.text, '{"second":true}');
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('leaves non-JSON untouched and says so', (tester) async {
      const notJson = 'plain text body';
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        tab(BodyType.raw),
      );
      addTearDown(bloc.close);

      final controller = await _pump(tester, bloc, 't');
      addTearDown(controller.dispose);
      controller.text = notJson;
      await tester.pump();

      // Non-JSON short-circuits before the isolate hop, so a plain tap works.
      await tester.tap(find.widgetWithIcon(IconButton, Icons.auto_fix_high));
      await tester.pumpAndSettle();

      expect(controller.text, notJson);
      expect(find.text('Already formatted or not valid JSON'), findsOneWidget);

      await tester.pump(const Duration(seconds: 11));
    });
  });

  testWidgets('swapping the body controller rebinds editor + find controller', (
    tester,
  ) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tab(BodyType.raw),
    );
    addTearDown(bloc.close);

    final controllerA = CodeLineEditingController();
    addTearDown(controllerA.dispose);
    final controllerB = CodeLineEditingController();
    addTearDown(controllerB.dispose);
    final variablesController = CodeLineEditingController();
    addTearDown(variablesController.dispose);

    final settingsBloc = _settingsBloc();
    addTearDown(settingsBloc.close);
    final environmentsBloc = _environmentsBloc();
    addTearDown(environmentsBloc.close);
    final collectionsBloc = _collectionsBloc();
    addTearDown(collectionsBloc.close);

    Widget build(CodeLineEditingController controller) => MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: bloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<EnvironmentsBloc>.value(value: environmentsBloc),
            BlocProvider<CollectionsBloc>.value(value: collectionsBloc),
          ],
          child: BodyTabView(
            tabId: 't',
            controller: controller,
            variablesController: variablesController,
          ),
        ),
      ),
    );

    await tester.pumpWidget(build(controllerA));
    await tester.pumpAndSettle();
    final before = tester
        .widget<CodeEditor>(find.byType(CodeEditor))
        .findController;

    await tester.pumpWidget(build(controllerB));
    await tester.pumpAndSettle();

    final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
    expect(editor.controller, controllerB);
    expect(
      editor.findController,
      isNot(same(before)),
      reason:
          'didUpdateWidget must recreate the find controller for the new '
          'editing controller',
    );
  });

  testWidgets('switching body type keeps the Content-Type header row in step', (
    tester,
  ) async {
    final bloc = await _loadedBloc(
      repository,
      sendRequestUseCase,
      tab(BodyType.raw),
    );
    addTearDown(bloc.close);
    final controller = await _pump(tester, bloc, 't');
    addTearDown(controller.dispose);

    Map<String, String> headers() => bloc.state.tabs.byId('t')!.config.headers;

    await tester.tap(find.text('MULTIPART'));
    await tester.pumpAndSettle();
    expect(headers()['Content-Type'], 'multipart/form-data');

    await tester.tap(find.text('BINARY'));
    await tester.pumpAndSettle();
    expect(headers()['Content-Type'], 'application/octet-stream');

    await tester.tap(find.text('RAW'));
    await tester.pumpAndSettle();
    expect(headers()['Content-Type'], 'application/json');
    // Row position + the untouched Accept row survive every switch.
    expect(headers().keys.toList(), ['Content-Type', 'Accept']);
    await tester.pump(const Duration(seconds: 11)); // flush debounced save
  });
}

void _filePickerTests(
  MultipartFieldEntity attachment,
  Future<TabsBloc> Function(BodyType) load,
) {
  group('File picker ownership', () {
    const replacement = [
      {'name': 'new.jpg', 'path': '/private/new.jpg', 'size': 0},
    ];
    const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');

    Future<TabsBloc> start(
      WidgetTester tester,
      BodyType type,
      Future<Object?> Function() pick,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) => pick(),
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final bloc = await load(type);
      addTearDown(bloc.close);
      final editor = await _pump(tester, bloc, 't');
      addTearDown(editor.dispose);
      await tester.tap(
        find.text(type == BodyType.binary ? 'CHANGE FILE' : 'picture.jpg'),
      );
      await tester.pump();
      return bloc;
    }

    for (final type in [BodyType.binary, BodyType.multipart]) {
      for (final change in ['switch', 'edit']) {
        testWidgets(
          'late $type selection after $change leaves the draft alone',
          (tester) async {
            final response = Completer<Object?>();
            final bloc = await start(tester, type, () => response.future);
            if (change == 'edit') {
              final current = bloc.state.activeTab!;
              bloc.add(
                UpdateTab(
                  current.copyWith(
                    config: current.config.copyWith(
                      url: 'https://edited.invalid',
                    ),
                  ),
                ),
              );
            } else {
              bloc
                ..add(const AddTab())
                ..add(const ActivateTab('t'));
            }
            await tester.pumpAndSettle();
            final current = bloc.state.activeTab!.config;
            expect(bloc.state.activeTab!.tabId, 't');
            response.complete(replacement);
            await tester.pumpAndSettle();
            expect(bloc.state.activeTab!.config, current);
            expect(find.text('new.jpg'), findsNothing);
            await tester.pump(const Duration(seconds: 11));
          },
        );
      }

      testWidgets('repeated $type clicks open one picker per draft', (
        tester,
      ) async {
        final response = Completer<Object?>();
        var attempts = 0;
        await start(tester, type, () {
          attempts++;
          return response.future;
        });
        await tester.tap(
          find.text(type == BodyType.binary ? 'CHANGE FILE' : 'picture.jpg'),
        );
        await tester.pump();
        response.complete(replacement);
        await tester.pumpAndSettle();
        expect(attempts, 1);
        expect(find.text('new.jpg'), findsOneWidget);
        await tester.pump(const Duration(seconds: 11));
      });

      testWidgets('a failed $type picker preserves the choice and can retry', (
        tester,
      ) async {
        var attempts = 0;
        final bloc = await start(tester, type, () async {
          if (++attempts == 1) {
            throw PlatformException(
              code: 'unavailable',
              message: '/private/path.txt',
            );
          }
          return replacement;
        });
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.text('Could not select a file. Try again.'),
          findsOneWidget,
        );
        expect(find.textContaining('/private'), findsNothing);
        expect(bloc.state.activeTab!.config.bodyFilePath, '/old/photo.bin');
        expect(bloc.state.activeTab!.config.formFields.single, attachment);
        await tester.tap(
          find.text(type == BodyType.binary ? 'CHANGE FILE' : 'picture.jpg'),
        );
        await tester.pumpAndSettle();
        expect(find.text('new.jpg'), findsOneWidget);
        await tester.pump(const Duration(seconds: 11));
      });
    }

    testWidgets(
      'removing a row discards picker errors and leaves Undo available',
      (tester) async {
        final response = Completer<Object?>();
        final bloc = await start(
          tester,
          BodyType.multipart,
          () => response.future,
        );
        await tester.tap(find.byIcon(Icons.delete_outline).first);
        await tester.pumpAndSettle();
        response.completeError(PlatformException(code: 'unavailable'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Could not select a file. Try again.'), findsNothing);
        expect(bloc.state.activeTab!.config.formFields, isEmpty);
        await tester.tap(find.text('UNDO'));
        await tester.pumpAndSettle();
        expect(bloc.state.activeTab!.config.formFields.single, attachment);
        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets('a late file cannot change a hidden multipart field', (
      tester,
    ) async {
      final response = Completer<Object?>();
      final bloc = await start(
        tester,
        BodyType.multipart,
        () => response.future,
      );
      await tester.tap(find.text('FORM'));
      await tester.pumpAndSettle();
      response.complete(replacement);
      await tester.pumpAndSettle();
      expect(bloc.state.activeTab!.config.formFields.single, attachment);
      expect(bloc.state.activeTab!.config.bodyType, BodyType.urlencoded);
      await tester.pump(const Duration(seconds: 11));
    });
  });
}
