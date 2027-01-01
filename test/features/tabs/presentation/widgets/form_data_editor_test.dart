// Widget tests for FormDataEditor: value-field variable autocomplete, the
// file-row toggle + file picking (mocked platform channel), external-update
// row rebuilds vs echo suppression, row deletion, and contentType survival.
//
// Verifies that non-file VALUE fields in FormDataEditor offer {{var}}
// autocomplete (via VariableTextField) while the KEY/name field remains a
// plain TextField with no autocomplete overlay.
//
// Uses the same four-bloc harness as bulk_kv_toggle_test.dart because
// TabVariableContextBuilder reads SettingsBloc + EnvironmentsBloc +
// CollectionsBloc + TabsBloc.

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/domain/usecases/environments_usecases.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/home/presentation/widgets/tab_content_stack.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/body_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/form_data_editor.dart';
import 'package:mocktail/mocktail.dart';
import 'package:re_editor/re_editor.dart' show CodeLineEditingController;

import '../../../../support/test_file_picker.dart';

class _MockTabsRepository extends Mock implements TabsRepository;

class _MockSendRequestUseCase extends Mock implements SendRequestUseCase;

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

// A pre-built environment with a single variable so we can assert on it.
final _env = EnvironmentEntity(
  id: 'env1',
  name: 'Test',
  variables: const {'host': 'example.com'},
);

SettingsBloc _settingsBloc() {
  final save = _MockSaveSettingsUseCase();
  when(() => save(any())).thenAnswer((_) async {});
  return SettingsBloc(
    saveSettingsUseCase: save,
    initialSettings: const SettingsEntity().copyWith(
      activeEnvironmentId: 'env1',
    ),
  );
}

EnvironmentsBloc _environmentsBloc() {
  final get = _MockGetEnvironmentsUseCase();
  when(get.call).thenAnswer((_) async => [_env]);
  return EnvironmentsBloc(
    getEnvironmentsUseCase: get,
    saveEnvironmentsUseCase: _MockSaveEnvironmentsUseCase(),
    putEnvironmentUseCase: _MockPutEnvironmentUseCase(),
    deleteEnvironmentUseCase: _MockDeleteEnvironmentUseCase(),
    initialEnvironments: [_env],
  );
}

CollectionsBloc _collectionsBloc() {
  final get = _MockGetCollectionsUseCase();
  when(get.call).thenAnswer((_) async => const <CollectionNodeEntity>[]);
  return CollectionsBloc(
    getCollectionsUseCase: get,
    saveCollectionsUseCase: _MockSaveCollectionsUseCase(),
  );
}

Future<TabsBloc> _loadedBloc(
  _MockTabsRepository repository,
  _MockSendRequestUseCase useCase,
  HttpRequestTabEntity tab, {
  bool withPeers = false,
}) async {
  when(() => repository.getPanels()).thenAnswer(
    (_) async => [
      PanelEntity(
        id: 'p1',
        name: 'Panel 1',
        tabs: [
          tab,
          if (withPeers)
            for (var i = 1; i <= kMaxLiveTabViews; i++)
              HttpRequestTabEntity(
                tabId: 'peer_$i',
                config: HttpRequestConfigEntity(id: 'peer_$i'),
              ),
        ],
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

// Use the real offstage and LRU policy. Only the request under test needs
// a mounted body. Its peers have no editor work of their own.
Widget _formStack(
  CodeLineEditingController body,
  CodeLineEditingController variables,
) => BlocBuilder<TabsBloc, TabsState>(
  buildWhen: (before, after) =>
      before.activeIndex != after.activeIndex ||
      !identical(before.openings, after.openings),
  builder: (_, state) => TabContentStack(
    tabs: state.tabs,
    activeIndex: state.activeIndex,
    childBuilder: (id) => id == 't'
        ? BodyTabView(
            tabId: id,
            controller: body,
            variablesController: variables,
          )
        : Text(id),
  ),
);

void main() {
  installTestFilePicker();
  late _MockTabsRepository repository;
  late _MockSendRequestUseCase sendRequestUseCase;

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

  Future<void> pumpEditor(
    WidgetTester tester,
    TabsBloc bloc, {
    bool allowFiles = true,
    Widget? stack,
    ValueNotifier<bool>? visible,
  }) async {
    final editor = FormDataEditor(tabId: 't', allowFiles: allowFiles);
    final settingsBloc = _settingsBloc();
    addTearDown(settingsBloc.close);
    final environmentsBloc = _environmentsBloc();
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
                ? stack ?? editor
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

  // Finds a TextField whose InputDecoration hint text matches [hint].
  Finder fieldByHint(String hint) => find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.hintText == hint,
    description: '$hint text field',
  );

  /// Stubs file_picker's platform channel so the row file picker resolves to
  /// [files] (null = the user cancelled the native dialog).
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

  Future<TabsBloc> loadedWithFields(List<MultipartFieldEntity> fields) =>
      _loadedBloc(
        repository,
        sendRequestUseCase,
        HttpRequestTabEntity(
          tabId: 't',
          config: HttpRequestConfigEntity(id: 't', formFields: fields),
        ),
      );

  group('form eviction', () {
    Future<TabsBloc> mount(
      WidgetTester tester,
      BodyType type, {
      List<MultipartFieldEntity> fields = const [],
    }) async {
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        HttpRequestTabEntity(
          tabId: 't',
          config: HttpRequestConfigEntity(
            id: 'request',
            bodyType: type,
            formFields: fields,
          ),
        ),
        withPeers: true,
      );
      addTearDown(bloc.close);
      final body = CodeLineEditingController();
      final variables = CodeLineEditingController();
      addTearDown(body.dispose);
      addTearDown(variables.dispose);
      await pumpEditor(tester, bloc, stack: _formStack(body, variables));
      return bloc;
    }

    Future<void> visit(WidgetTester tester, TabsBloc bloc, int index) async {
      bloc.add(SetActiveIndex(index));
      await tester.idle();
      await tester.pump();
    }

    Future<void> evict(WidgetTester tester, TabsBloc bloc) async {
      for (var i = 1; i <= kMaxLiveTabViews; i++) {
        await visit(tester, bloc, i);
      }
      expect(find.byType(FormDataEditor, skipOffstage: false), findsNothing);
    }

    TextEditingController editor(WidgetTester tester, Finder finder) =>
        tester.widget<TextField>(finder).controller!;

    _formUndoTests(
      mount: mount,
      evict: evict,
      visit: visit,
      fieldByHint: fieldByHint,
      mockPicker: mockFilePickerChannel,
    );

    for (final type in [BodyType.multipart, BodyType.urlencoded]) {
      testWidgets('$type restores keyless values and selections in place', (
        tester,
      ) async {
        const first = MultipartFieldEntity(name: 'tag', value: 'first');
        const second = MultipartFieldEntity(name: 'tag', value: 'middle');
        const third = MultipartFieldEntity(name: 'tag', value: 'last');
        final bloc = await mount(
          tester,
          type,
          fields: const [first, second, third],
        );
        final keys = fieldByHint('KEY');
        final values = fieldByHint('VALUE');
        await tester.enterText(keys.at(1), '');
        await tester.pump();
        await tester.enterText(values.last, 'unfinished');
        final previous = editor(tester, values.last);
        const selected = TextSelection(baseOffset: 9, extentOffset: 2);
        previous.value = previous.value.copyWith(
          selection: selected,
          composing: const TextRange(start: 2, end: 9),
        );
        await tester.pump();
        expect(bloc.state.activeTab!.config.formFields, const [first, third]);
        await evict(tester, bloc);
        await tester.pump(const Duration(seconds: 11));
        final stored = verify(() => repository.putTab(captureAny())).captured;
        expect(stored, isNotEmpty);
        for (final tab in stored.cast<HttpRequestTabEntity>()) {
          expect(tab.config.formFields, const [first, third]);
        }
        verifyZeroInteractions(sendRequestUseCase);
        await visit(tester, bloc, 0);
        expect(values, findsNWidgets(4));
        expect(editor(tester, values.at(1)).text, 'middle');
        expect(editor(tester, values.at(2)).text, 'last');
        final back = editor(tester, values.last);
        expect(back, isNot(same(previous)));
        expect(back.text, 'unfinished');
        expect(back.selection, selected);
        expect(back.value.composing, TextRange.empty);
        expect(bloc.state.activeTab!.config.activeFormFields, const [
          first,
          third,
        ]);
        await tester.enterText(keys.at(1), 'tag');
        await tester.pump();
        expect(bloc.state.activeTab!.config.formFields, const [
          first,
          second,
          third,
        ]);
        await tester.enterText(keys.last, 'ready');
        await tester.pump();
        expect(bloc.state.activeTab!.config.formFields, const [
          first,
          second,
          third,
          MultipartFieldEntity(name: 'ready', value: 'unfinished'),
        ]);
        await tester.pump(const Duration(seconds: 11));
      });
    }

    testWidgets(
      'a long form restores the scrolled position on its first frame',
      (tester) async {
        final bloc = await mount(
          tester,
          BodyType.urlencoded,
          fields: [
            for (var i = 0; i < 28; i++) MultipartFieldEntity(name: 'item_$i'),
          ],
        );
        ScrollController list() => tester
            .widget<ListView>(
              find.descendant(
                of: find.byType(FormDataEditor),
                matching: find.byType(ListView),
              ),
            )
            .controller!;
        list().jumpTo(list().position.maxScrollExtent);
        await tester.pumpAndSettle();
        await tester.enterText(fieldByHint('VALUE').last, 'near the end');
        await tester.pumpAndSettle();
        final offset = list().offset;
        expect(offset, greaterThan(0));
        await evict(tester, bloc);
        await visit(tester, bloc, 0);
        expect(list().offset, closeTo(offset, 1));
        expect(find.text('near the end').hitTestable(), findsOneWidget);
        bloc
          ..add(const RemoveTab('t'))
          ..add(const ReopenClosedTab());
        await tester.idle();
        await tester.pump();
        expect(list().offset, 0);
        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets('an equal form survives a URL edit and first save while away', (
      tester,
    ) async {
      const fields = [
        MultipartFieldEntity(name: '', value: 'imported'),
        MultipartFieldEntity(name: 'x', value: 'same'),
      ];
      final bloc = await mount(tester, BodyType.multipart, fields: fields);
      await tester.enterText(fieldByHint('VALUE').last, 'unfinished');
      await tester.pump();
      await evict(tester, bloc);
      final original = bloc.state.findTab('t')!;
      bloc.add(
        UpdateTab(
          original.copyWith(
            collectionNodeId: 'first',
            config: original.config.copyWith(
              url: 'https://example.invalid',
              formFields: [...fields],
            ),
          ),
        ),
      );
      await visit(tester, bloc, 0);
      expect(find.text('unfinished'), findsOneWidget);
      expect(find.text('imported'), findsOneWidget);
      expect(bloc.state.activeTab!.config.formFields, fields);
      expect(bloc.state.activeTab!.collectionNodeId, 'first');
      await evict(tester, bloc);
      bloc.add(
        UpdateTab(bloc.state.findTab('t')!.copyWith(collectionNodeId: 'other')),
      );
      await visit(tester, bloc, 0);
      expect(find.text('unfinished'), findsNothing);
      await tester.pump(const Duration(seconds: 11));
    });

    for (final evicted in [false, true]) {
      for (final change in ['fields', 'request', 'reopen']) {
        testWidgets('$change replaces a draft with eviction=$evicted', (
          tester,
        ) async {
          final bloc = await mount(tester, BodyType.multipart);
          await tester.enterText(fieldByHint('VALUE'), 'unfinished');
          await tester.pump();
          if (evicted) {
            await evict(tester, bloc);
          } else {
            await visit(tester, bloc, 1);
          }
          final original = bloc.state.findTab('t')!;
          switch (change) {
            case 'fields':
              bloc.add(
                const EditTabForm('t', [
                  MultipartFieldEntity(name: 'saved', value: 'other'),
                ]),
              );
            case 'request':
              bloc.add(
                UpdateTab(
                  original.copyWith(config: original.config.withId('other')),
                ),
              );
            case 'reopen':
              bloc
                ..add(const RemoveTab('t'))
                ..add(const ReopenClosedTab());
          }
          await tester.idle();
          await tester.pump();
          await visit(tester, bloc, 0);
          expect(bloc.state.activeTab!.tabId, 't');
          expect(find.text('unfinished'), findsNothing);
          if (change == 'fields') expect(find.text('other'), findsOneWidget);
          if (change == 'request') {
            expect(bloc.state.activeTab!.config.id, 'other');
          }
          await tester.pump(const Duration(seconds: 11));
        });
      }
    }

    for (final type in ['FORM', 'NONE']) {
      testWidgets('switching to $type and back starts a fresh draft', (
        tester,
      ) async {
        final bloc = await mount(tester, BodyType.multipart);
        await tester.enterText(fieldByHint('VALUE'), 'unfinished');
        await tester.tap(find.text(type));
        await tester.pumpAndSettle();
        expect(find.text('unfinished'), findsNothing);
        await tester.tap(find.text('MULTIPART'));
        await tester.pumpAndSettle();
        expect(fieldByHint('VALUE'), findsOneWidget);
        expect(find.text('unfinished'), findsNothing);
        expect(bloc.state.activeTab!.config.formFields, isEmpty);
        await tester.pump(const Duration(seconds: 11));
      });
    }

    testWidgets('a type change during eviction cannot revive an old row', (
      tester,
    ) async {
      final bloc = await mount(tester, BodyType.multipart);
      await tester.enterText(fieldByHint('VALUE'), 'old multipart');
      await evict(tester, bloc);
      bloc.add(const EditTabBodyType('t', BodyType.none));
      await visit(tester, bloc, 0);
      expect(find.byType(FormDataEditor), findsNothing);
      await tester.tap(find.text('MULTIPART'));
      await tester.pumpAndSettle();
      expect(find.text('old multipart'), findsNothing);
      await tester.pump(const Duration(seconds: 11));
    });

    for (final race in ['value', 'key', 'reopen', 'type']) {
      testWidgets('finishing a draft respects a queued change, $race', (
        tester,
      ) async {
        const original = MultipartFieldEntity(name: 'key', value: 'old');
        const newer = MultipartFieldEntity(name: 'key', value: 'new');
        final bloc = await mount(
          tester,
          BodyType.multipart,
          fields: const [original],
        );
        await tester.enterText(fieldByHint('VALUE').last, 'local');
        await evict(tester, bloc);
        await visit(tester, bloc, 0);
        final name = race != 'value';
        final field = tester.widget<TextField>(
          fieldByHint(name ? 'KEY' : 'VALUE').last,
        );
        switch (race) {
          case 'reopen':
            bloc
              ..add(const RemoveTab('t'))
              ..add(const ReopenClosedTab());
          case 'type':
            bloc.add(const EditTabBodyType('t', BodyType.none));
          default:
            bloc.add(const EditTabForm('t', [newer]));
        }
        // A platform edit can arrive before the next frame of the BLoC.
        final text = name ? 'ready' : 'updated';
        field.controller!.text = text;
        field.onChanged!(text);
        await tester.pumpAndSettle();
        expect(bloc.state.activeTab!.config.formFields, [
          if (race == 'reopen' || race == 'type') original else newer,
        ]);
        expect(find.text('local'), findsNothing);
        expect(find.text('updated'), findsNothing);
        await tester.pump(const Duration(seconds: 11));
      });
    }

    testWidgets('an attachment before its key stays local until named', (
      tester,
    ) async {
      mockFilePickerChannel(tester, const [
        {'name': 'visible.txt', 'path': '/synthetic/part.txt', 'size': 0},
      ]);
      final bloc = await mount(tester, BodyType.multipart);
      await tester.enterText(fieldByHint('VALUE'), 'before switching to file');
      await tester.tap(find.byIcon(Icons.attach_file));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CHOOSE FILE'));
      await tester.pumpAndSettle();
      expect(find.text('visible.txt'), findsOneWidget);
      await evict(tester, bloc);
      await tester.pump(const Duration(seconds: 11));
      await visit(tester, bloc, 0);
      expect(find.text('visible.txt').hitTestable(), findsOneWidget);
      expect(bloc.state.activeTab!.config.activeFormFields, isEmpty);
      verifyNever(() => repository.putTab(any()));
      verifyZeroInteractions(sendRequestUseCase);
      await tester.tap(find.byIcon(Icons.text_fields));
      await tester.pump();
      expect(find.text('before switching to file'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.attach_file));
      await tester.pump();
      expect(find.text('visible.txt'), findsOneWidget);
      await tester.enterText(fieldByHint('KEY'), 'part');
      await tester.pump();
      expect(bloc.state.activeTab!.config.formFields, const [
        MultipartFieldEntity(
          name: 'part',
          isFile: true,
          filePath: '/synthetic/part.txt',
        ),
      ]);
      await tester.pump(const Duration(seconds: 11));
    });
  });

  testWidgets('queued URL and a new collection link survive a field edit', (
    tester,
  ) async {
    final bloc = await loadedWithFields(const [
      MultipartFieldEntity(name: 'field', value: 'old'),
    ]);
    addTearDown(bloc.close);
    await pumpEditor(tester, bloc);
    final input = tester.widget<TextField>(fieldByHint('VALUE').first);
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
    expect(current.config.formFields.single.value, 'edited');
    expect(current.config.url, 'https://updated.invalid/');
    expect(current.collectionNodeId, 'saved');
    expect(current.collectionName, 'Example');
    await tester.pump(const Duration(seconds: 11));
  });

  for (final hint in ['KEY', 'VALUE']) {
    testWidgets('form $hint keeps IME and focus through consecutive edits', (
      tester,
    ) async {
      const file = MultipartFieldEntity(
        name: 'attachment',
        filePath: 'demo.txt',
        isFile: true,
      );
      const row = MultipartFieldEntity(name: 'tag', value: 'first');
      const second = MultipartFieldEntity(name: 'tag', value: 'second');
      final bloc = await loadedWithFields(const [file, row, second]);
      addTearDown(bloc.close);
      await pumpEditor(tester, bloc, allowFiles: false);
      final target = fieldByHint(hint).first;
      await tester.showKeyboard(target);
      final field = tester.widget<TextField>(target);
      final controller = field.controller!;
      final focus = field.focusNode!;
      expect(focus.hasPrimaryFocus, isTrue);

      // Both input callbacks run before the next frame. Replaying the first
      // would replace every row, including the focused one.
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

      expect(bloc.state.tabs.single.config.formFields, [
        file,
        if (hint == 'KEY')
          row.copyWith(name: editing.text)
        else
          row.copyWith(value: editing.text),
        second,
      ]);
      final current = tester.widget<TextField>(target.hitTestable());
      expect(current.controller, same(controller));
      expect(current.controller!.value, editing);
      expect(current.focusNode, same(focus));
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.pump(const Duration(seconds: 11));
    });
  }

  testWidgets('a new multipart name and value share the same live row', (
    tester,
  ) async {
    final bloc = await loadedWithFields(const []);
    addTearDown(bloc.close);
    await pumpEditor(tester, bloc);
    final name = tester.widget<TextField>(fieldByHint('KEY').first);
    final value = tester.widget<TextField>(fieldByHint('VALUE').first);
    name.controller!.text = 'item';
    name.onChanged!('item');
    value.controller!.text = 'note';
    value.onChanged!('note');
    await tester.pump();

    expect(bloc.state.tabs.single.config.formFields, const [
      MultipartFieldEntity(name: 'item', value: 'note'),
    ]);
    expect(fieldByHint('KEY'), findsNWidgets(2));
    expect(
      tester.widget<TextField>(fieldByHint('KEY').first).controller,
      same(name.controller),
    );
    expect(
      tester.widget<TextField>(fieldByHint('VALUE').first).controller,
      same(value.controller),
    );
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('a form restore wins after consecutive edits and offstage', (
    tester,
  ) async {
    const row = MultipartFieldEntity(name: 'tag', value: 'base');
    final bloc = await loadedWithFields(const [row]);
    addTearDown(bloc.close);
    final original = bloc.state.tabs.single;
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    await pumpEditor(tester, bloc, visible: visible);
    final target = fieldByHint('VALUE').first;
    await tester.showKeyboard(target);
    final field = tester.widget<TextField>(target);
    for (final value in ['draft', 'latest']) {
      field.controller!.text = value;
      field.onChanged!(value);
    }
    bloc.add(UpdateTab(original));
    await tester.pump();
    expect(bloc.state.tabs.single.config.formFields, const [row]);
    expect(tester.widget<TextField>(target).controller!.text, 'base');

    visible.value = false;
    await tester.pump();
    bloc.add(
      UpdateTab(
        original.copyWith(
          config: original.config.copyWith(
            formFields: [row.copyWith(value: 'draft')],
          ),
        ),
      ),
    );
    await tester.pump();
    visible.value = true;
    await tester.pump();
    expect(
      tester.widget<TextField>(target.hitTestable()).controller!.text,
      'draft',
    );
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('consecutive key edits keep the value of an unnamed draft', (
    tester,
  ) async {
    final bloc = await loadedWithFields(const []);
    addTearDown(bloc.close);
    await pumpEditor(tester, bloc);
    await tester.enterText(fieldByHint('VALUE').first, 'draft');
    await tester.pump();
    final target = fieldByHint('KEY').first;
    await tester.showKeyboard(target);
    final key = tester.widget<TextField>(target);
    key.controller!.text = 'n';
    key.onChanged!('n');
    key.controller!.clear();
    key.onChanged!('');
    await tester.pump();

    expect(bloc.state.tabs.single.config.formFields, isEmpty);
    final value = tester.widget<TextField>(fieldByHint('VALUE').first);
    expect(value.controller!.text, 'draft');
    expect(tester.widget<TextField>(target).focusNode!.hasPrimaryFocus, isTrue);
    await tester.enterText(target, 'new');
    await tester.pump();
    expect(bloc.state.tabs.single.config.formFields, const [
      MultipartFieldEntity(name: 'new', value: 'draft'),
    ]);
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
    'value field shows variable suggestion when typing {{ho and accepts it',
    (tester) async {
      const tab = HttpRequestTabEntity(
        tabId: 't',
        config: HttpRequestConfigEntity(
          id: 't',
          formFields: [MultipartFieldEntity(name: 'param')],
        ),
      );
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);

      await pumpEditor(tester, bloc);

      // Enter partial variable name into the first VALUE field.
      // tap first so the FocusNode is focused before the text change arrives.
      final valueFields = fieldByHint('VALUE');
      expect(valueFields, findsAtLeastNWidgets(1));
      await tester.tap(valueFields.first);
      await tester.enterText(valueFields.first, '{{ho');
      await tester.pumpAndSettle();

      // The autocomplete overlay must show the 'host' suggestion.
      expect(find.text('host'), findsOneWidget);

      // Tapping the suggestion completes the token.
      await tester.tap(find.text('host'));
      await tester.pumpAndSettle();

      // The VALUE controller text is now the completed variable.
      final tf = tester.widget<TextField>(valueFields.first);
      expect(tf.controller?.text, '{{host}}');

      // Flush the 10 s debounced-save timer.
      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'deleting the trailing blank row (with a non-empty row remaining) '
    'still leaves an "add new row" affordance',
    (tester) async {
      // Repro (A2): rows [param=<blank name>, <blank>] where the first row
      // already has a name. Deleting the trailing blank row must not strand
      // the editor with zero blank rows to add a new field into.
      const tab = HttpRequestTabEntity(
        tabId: 't',
        config: HttpRequestConfigEntity(
          id: 't',
          formFields: [MultipartFieldEntity(name: 'param')],
        ),
      );
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);

      await pumpEditor(tester, bloc);

      final nameFields = fieldByHint('KEY');
      expect(nameFields, findsNWidgets(2));

      // Delete the trailing (blank) row.
      await tester.tap(find.byIcon(Icons.delete_outline).last);
      await tester.pump();

      expect(
        fieldByHint('KEY'),
        findsNWidgets(2),
        reason:
            'a blank trailing row must survive so the user can still '
            'add a new field',
      );

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets('name (KEY) field does not show variable autocomplete overlay', (
    tester,
  ) async {
    const tab = HttpRequestTabEntity(
      tabId: 't',
      config: HttpRequestConfigEntity(id: 't'),
    );
    final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
    addTearDown(bloc.close);

    await pumpEditor(tester, bloc);

    // Type a variable prefix into the KEY field.
    final nameFields = fieldByHint('KEY');
    expect(nameFields, findsAtLeastNWidgets(1));
    await tester.enterText(nameFields.first, '{{');
    await tester.pumpAndSettle();

    // No autocomplete overlay — the KEY field is a plain TextField.
    expect(find.text('host'), findsNothing);

    // Flush the debounced-save timer triggered by the name-field onChanged.
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
    'an external formFields update (import/revert) rebuilds the rows',
    (tester) async {
      final bloc = await loadedWithFields(const [
        MultipartFieldEntity(name: 'old', value: '1'),
      ]);
      addTearDown(bloc.close);

      await pumpEditor(tester, bloc);
      expect(
        tester.widget<TextField>(fieldByHint('KEY').first).controller?.text,
        'old',
      );

      // Simulate a change that did NOT originate from this editor.
      final tab = bloc.state.tabs.byId('t')!;
      bloc.add(
        UpdateTab(
          tab.copyWith(
            config: tab.config.copyWith(
              formFields: const [
                MultipartFieldEntity(name: 'fresh', value: '9'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final keyTexts = tester
          .widgetList<TextField>(fieldByHint('KEY'))
          .map((w) => w.controller?.text)
          .toList();
      expect(keyTexts, ['fresh', '']);

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'typing does not bounce the rows back through the bloc (echo suppression)',
    (tester) async {
      final bloc = await loadedWithFields(const []);
      addTearDown(bloc.close);

      await pumpEditor(tester, bloc);

      await tester.enterText(fieldByHint('KEY').first, 'token');
      await tester.pumpAndSettle();

      // The emission round-trips through the bloc; the editor must keep the
      // live row controllers (text intact, a fresh trailing blank row added)
      // instead of rebuilding from state mid-keystroke.
      final keyTexts = tester
          .widgetList<TextField>(fieldByHint('KEY'))
          .map((w) => w.controller?.text)
          .toList();
      expect(keyTexts, ['token', '']);
      expect(bloc.state.tabs.byId('t')!.config.formFields, const [
        MultipartFieldEntity(name: 'token'),
      ]);

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'the file toggle swaps VALUE for a picker and back, keeping the text',
    (tester) async {
      final bloc = await loadedWithFields(const [
        MultipartFieldEntity(name: 'doc', value: 'v1'),
      ]);
      addTearDown(bloc.close);

      await pumpEditor(tester, bloc);

      // → file mode: the row emits as a (pathless) file field.
      await tester.tap(find.byIcon(Icons.attach_file).first);
      await tester.pumpAndSettle();

      expect(find.text('CHOOSE FILE'), findsOneWidget);
      expect(
        bloc.state.tabs.byId('t')!.config.formFields.single,
        const MultipartFieldEntity(name: 'doc', isFile: true),
      );

      // → back to text mode: the typed value survives the round trip.
      await tester.tap(find.byIcon(Icons.text_fields).first);
      await tester.pumpAndSettle();

      expect(find.text('CHOOSE FILE'), findsNothing);
      expect(
        bloc.state.tabs.byId('t')!.config.formFields.single,
        const MultipartFieldEntity(name: 'doc', value: 'v1'),
      );

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets('a stored file row shows the file basename as its label', (
    tester,
  ) async {
    final bloc = await loadedWithFields(const [
      MultipartFieldEntity(
        name: 'photo',
        isFile: true,
        filePath: '/tmp/shots/holiday.png',
      ),
    ]);
    addTearDown(bloc.close);

    await pumpEditor(tester, bloc);

    expect(find.text('holiday.png'), findsOneWidget);
    expect(find.text('CHOOSE FILE'), findsNothing);
  });

  testWidgets('picking a file stores its path and shows its name', (
    tester,
  ) async {
    mockFilePickerChannel(tester, [
      {
        'name': 'contract.pdf',
        'path': '/tmp/picked/contract.pdf',
        'size': 7,
        'bytes': null,
        'identifier': null,
      },
    ]);
    final bloc = await loadedWithFields(const [
      MultipartFieldEntity(name: 'doc', isFile: true),
    ]);
    addTearDown(bloc.close);

    await pumpEditor(tester, bloc);

    await tester.tap(find.text('CHOOSE FILE'));
    await tester.pumpAndSettle();

    expect(find.text('contract.pdf'), findsOneWidget);
    expect(
      bloc.state.tabs.byId('t')!.config.formFields.single,
      const MultipartFieldEntity(
        name: 'doc',
        isFile: true,
        filePath: '/tmp/picked/contract.pdf',
      ),
    );

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('a pathless pick (web) explains and stores nothing', (
    tester,
  ) async {
    mockFilePickerChannel(tester, [
      {
        'name': 'contract.pdf',
        'path': null,
        'size': 0,
        'bytes': null,
        'identifier': null,
      },
    ]);
    final bloc = await loadedWithFields(const [
      MultipartFieldEntity(name: 'doc', isFile: true),
    ]);
    addTearDown(bloc.close);

    await pumpEditor(tester, bloc);

    await tester.tap(find.text('CHOOSE FILE'));
    await tester.pumpAndSettle();

    expect(
      find.text('File uploads need the desktop or mobile app.'),
      findsOneWidget,
    );
    expect(
      bloc.state.tabs.byId('t')!.config.formFields.single.filePath,
      isNull,
    );

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('deleting a named row removes it from config.formFields', (
    tester,
  ) async {
    final bloc = await loadedWithFields(const [
      MultipartFieldEntity(name: 'a', value: '1'),
      MultipartFieldEntity(name: 'b', value: '2'),
    ]);
    addTearDown(bloc.close);

    await pumpEditor(tester, bloc);

    await tester.tap(find.byIcon(Icons.delete_outline).first);
    await tester.pumpAndSettle();

    expect(bloc.state.tabs.byId('t')!.config.formFields, const [
      MultipartFieldEntity(name: 'b', value: '2'),
    ]);

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
    'an imported content type survives editing the row (re-emit keeps it)',
    (tester) async {
      final bloc = await loadedWithFields(const [
        MultipartFieldEntity(
          name: 'img',
          isFile: true,
          filePath: '/tmp/a/pic.png',
          contentType: 'image/png',
        ),
      ]);
      addTearDown(bloc.close);

      await pumpEditor(tester, bloc);

      // Rename the field — the re-emitted entity must keep the content type
      // that came from an import / the workspace mirror.
      await tester.enterText(fieldByHint('KEY').first, 'image');
      await tester.pumpAndSettle();

      expect(
        bloc.state.tabs.byId('t')!.config.formFields.single,
        const MultipartFieldEntity(
          name: 'image',
          isFile: true,
          filePath: '/tmp/a/pic.png',
          contentType: 'image/png',
        ),
      );

      await tester.pump(const Duration(seconds: 11));
    },
  );
}

// Drive the original snackbar while another request is active, or with a
// replacement already in the BLoC queue but not yet visible to the widget.
void _formUndoTests({
  required Future<TabsBloc> Function(
    WidgetTester,
    BodyType, {
    required List<MultipartFieldEntity> fields,
  })
  mount,
  required Future<void> Function(WidgetTester, TabsBloc) evict,
  required Future<void> Function(WidgetTester, TabsBloc, int) visit,
  required Finder Function(String) fieldByHint,
  required void Function(WidgetTester, List<Map<String, Object?>>?) mockPicker,
}) {
  const first = MultipartFieldEntity(name: 'tag', value: 'first');
  const second = MultipartFieldEntity(name: 'tag', value: 'second');
  const third = MultipartFieldEntity(name: 'tag', value: 'third');
  const newer = MultipartFieldEntity(name: 'tag', value: 'newer');

  Future<void> remove(WidgetTester tester, int index) async {
    await tester.tap(find.byIcon(Icons.delete_outline).at(index));
    await tester.pumpAndSettle();
    expect(find.text('UNDO').hitTestable(), findsOneWidget);
  }

  Future<void> undo(WidgetTester tester) async {
    await tester.tap(find.text('UNDO').hitTestable());
    await tester.pumpAndSettle();
  }

  VoidCallback deleteSecond(WidgetTester tester) => tester
      .widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.delete_outline).at(1),
      )
      .onPressed!;

  for (final change in ['newer', 'same result', 'closed', 'reopened']) {
    testWidgets(
      'Delete receipt skips $change and leaves the real Undo intact',
      (tester) async {
        final bloc = await mount(
          tester,
          BodyType.multipart,
          fields: const [first, second],
        );
        var restored = false;
        showAppSnackBar(
          tester.element(find.byType(FormDataEditor)),
          'Previous deletion',
          actionLabel: 'RESTORE',
          onAction: () => restored = true,
        );
        await tester.pumpAndSettle();
        final tap = deleteSecond(tester);
        switch (change) {
          case 'newer':
            bloc.add(const EditTabForm('t', [newer]));
          case 'same result':
            // The final list alone is not evidence that our delete succeeded.
            bloc.add(const EditTabForm('t', [first]));
          case 'closed':
            bloc.add(const RemoveTab('t'));
          case 'reopened':
            bloc
              ..add(const RemoveTab('t'))
              ..add(const ReopenClosedTab());
        }
        tap();
        await tester.pumpAndSettle();
        expect(bloc.state.findTab('t')?.config.formFields, switch (change) {
          'newer' => const [newer],
          'same result' => const [first],
          'closed' => null,
          _ => const [first, second],
        });
        expect(find.text('UNDO'), findsNothing);
        await tester.tap(find.text('RESTORE').hitTestable());
        await tester.pumpAndSettle();
        expect(restored, isTrue);
        await tester.pump(const Duration(seconds: 11));
      },
    );
  }

  testWidgets('Delete receipt handles a queued URL edit on the first frame', (
    tester,
  ) async {
    final bloc = await mount(
      tester,
      BodyType.urlencoded,
      fields: const [first, second],
    );
    final tap = deleteSecond(tester);
    bloc.add(
      const EditTabText('t', TabTextField.url, 'https://example.invalid'),
    );
    tap();
    await tester.idle();
    await tester.pump();
    expect(find.text('UNDO'), findsOneWidget);
    expect(bloc.state.activeTab!.config.formFields, const [first]);
    await tester.pumpAndSettle();
    await undo(tester);
    expect(bloc.state.activeTab!.config.formFields, const [first, second]);
    expect(bloc.state.activeTab!.config.url, 'https://example.invalid');
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
    'Delete receipt leaves local rows immediate and out of the request',
    (tester) async {
      final bloc = await mount(
        tester,
        BodyType.urlencoded,
        fields: const [first],
      );
      await tester.enterText(fieldByHint('VALUE').last, 'only here');
      await tester.pump();
      final before = bloc.state.activeTab;
      deleteSecond(tester)();
      await tester.pump();
      expect(find.text('UNDO'), findsOneWidget);
      expect(find.text('only here'), findsNothing);
      expect(bloc.state.activeTab, same(before));
      await tester.pumpAndSettle();
      await undo(tester);
      expect(find.text('only here'), findsOneWidget);
      expect(bloc.state.activeTab, same(before));
      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets('Delete receipt never takes the place of a newer action', (
    tester,
  ) async {
    final bloc = await mount(
      tester,
      BodyType.multipart,
      fields: const [first, second],
    );
    deleteSecond(tester)();
    showAppSnackBar(
      tester.element(find.byType(FormDataEditor)),
      'Later deletion',
      actionLabel: 'RESTORE',
      onAction: () {},
    );
    await tester.pumpAndSettle();
    expect(bloc.state.activeTab!.config.formFields, const [first]);
    expect(find.text('UNDO'), findsNothing);
    expect(find.text('RESTORE').hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('Undo an unnamed upload retains the inactive text and label', (
    tester,
  ) async {
    mockPicker(tester, const [
      {'name': 'visible.txt', 'path': '/synthetic/part.txt', 'size': 0},
    ]);
    final bloc = await mount(tester, BodyType.multipart, fields: const []);
    await tester.enterText(fieldByHint('VALUE'), 'inactive');
    await tester.tap(find.byIcon(Icons.attach_file));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CHOOSE FILE'));
    await tester.pumpAndSettle();
    await remove(tester, 0);
    await evict(tester, bloc);
    await undo(tester);
    expect(bloc.state.findTab('t')!.config.formFields, isEmpty);
    await visit(tester, bloc, 0);
    expect(find.text('visible.txt').hitTestable(), findsOneWidget);
    await tester.tap(find.byIcon(Icons.text_fields));
    await tester.pump();
    expect(find.text('inactive').hitTestable(), findsOneWidget);
    expect(bloc.state.activeTab!.config.formFields, isEmpty);
    await tester.pump(const Duration(seconds: 11));
  });

  for (final type in [BodyType.multipart, BodyType.urlencoded]) {
    testWidgets(
      'Undo $type counts hidden files but never local rows as named',
      (tester) async {
        const upload = MultipartFieldEntity(
          name: 'photo',
          isFile: true,
          filePath: '/synthetic/part.txt',
        );
        final bloc = await mount(
          tester,
          type,
          fields: const [first, upload, second, third],
        );
        await tester.enterText(fieldByHint('KEY').first, '');
        await tester.pump();
        await remove(tester, type == BodyType.multipart ? 2 : 1);
        expect(bloc.state.activeTab!.config.formFields, const [upload, third]);
        await tester.enterText(fieldByHint('VALUE').at(1), 'newer');
        await tester.pump();
        await evict(tester, bloc);
        await undo(tester);
        expect(bloc.state.findTab('t')!.config.formFields, const [
          upload,
          second,
          newer,
        ]);
        await visit(tester, bloc, 0);
        expect(find.text('first'), findsOneWidget);
        expect(find.text('newer'), findsOneWidget);
        await tester.pump(const Duration(seconds: 11));
      },
    );

    for (final keyless in [false, true]) {
      for (final returned in [false, true]) {
        testWidgets(
          'Undo $type keyless=$keyless after eviction, returned=$returned',
          (tester) async {
            final bloc = await mount(
              tester,
              type,
              fields: const [first, second, third],
            );
            if (keyless) {
              await tester.enterText(fieldByHint('KEY').at(1), '');
              await tester.pump();
            }
            await tester.enterText(fieldByHint('VALUE').last, 'unfinished');
            await tester.pump();
            await remove(tester, 1);
            expect(bloc.state.activeTab!.config.formFields, const [
              first,
              third,
            ]);
            await evict(tester, bloc);
            if (returned) await visit(tester, bloc, 0);
            final active = bloc.state.activeTab!.tabId;
            await undo(tester);
            expect(bloc.state.activeTab!.tabId, active);
            final expected = [first, if (!keyless) second, third];
            expect(bloc.state.findTab('t')!.config.formFields, expected);
            if (!returned) await visit(tester, bloc, 0);
            final values = tester.widgetList<TextField>(fieldByHint('VALUE'));
            expect(values.map((f) => f.controller!.text), [
              'first',
              'second',
              'third',
              'unfinished',
            ]);
            if (keyless) {
              await tester.enterText(fieldByHint('KEY').at(1), 'tag');
              await tester.pump();
              expect(bloc.state.activeTab!.config.formFields, const [
                first,
                second,
                third,
              ]);
            }
            await tester.pump(const Duration(seconds: 11));
          },
        );
      }
    }

    for (final change in [
      'reopen',
      'queued reopen',
      'queued edit',
      'relink',
      'type',
    ]) {
      testWidgets('Undo $type after eviction skips $change', (tester) async {
        final bloc = await mount(tester, type, fields: const [first, second]);
        if (change == 'relink') {
          bloc.add(
            UpdateTab(bloc.state.activeTab!.copyWith(collectionNodeId: 'a')),
          );
          await tester.pumpAndSettle();
        }
        await remove(tester, 1);
        expect(bloc.state.activeTab!.config.formFields, const [first]);
        await evict(tester, bloc);
        final action = tester.widget<SnackBarAction>(
          find.byType(SnackBarAction),
        );
        switch (change) {
          case 'reopen':
          case 'queued reopen':
            bloc
              ..add(const RemoveTab('t'))
              ..add(const ReopenClosedTab());
          case 'queued edit':
            bloc.add(const EditTabForm('t', [newer]));
          case 'relink':
            bloc.add(
              UpdateTab(
                bloc.state.findTab('t')!.copyWith(collectionNodeId: 'b'),
              ),
            );
          case 'type':
            bloc.add(const EditTabBodyType('t', BodyType.none));
        }
        if (change.startsWith('queued')) {
          action.onPressed();
          await tester.pumpAndSettle();
        } else {
          await tester.pumpAndSettle();
          await undo(tester);
        }
        final target = bloc.state.findTab('t')!;
        expect(target.config.id, 'request');
        if (change == 'relink') expect(target.collectionNodeId, 'b');
        if (change == 'type') expect(target.config.bodyType, BodyType.none);
        expect(target.config.formFields, [
          if (change == 'queued edit') newer else first,
        ]);
        await tester.pump(const Duration(seconds: 11));
      });
    }
  }
}
