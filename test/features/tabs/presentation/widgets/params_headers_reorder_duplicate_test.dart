// Widget tests for B2 host wiring in ParamsTabView and HeadersTabView:
// drag-reorder rewrites the URL query / rebuilds the insertion-ordered
// header map; duplicate inserts below (exact copy for params, '-copy' key
// for headers); the empty draft reserves action space. Real TabsBloc
// over a mocked repository — harness style mirrors auth_tab_view_test.dart.
//
// Also covers the B1/B2 interaction: the params tab's composed display list
// interleaves parked (disabled) rows among the enabled/URL ones (Task
// 2B.1's ParamRowComposer). A parked row has no live URL position, so
// dragging/duplicating FROM one is a no-op; dragging an enabled row across
// a parked row's display slot must reorder only the enabled/URL sequence
// and leave the parked row's remembered rowIndex anchor untouched.

import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/theme/themes/classic/classic_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/key_value_list_editor.dart';
import 'package:getman/core/utils/param_row_composer.dart';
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
import 'package:getman/features/tabs/presentation/widgets/headers_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/params_tab_view.dart';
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

SettingsBloc _settingsBloc() {
  final save = MockSaveSettingsUseCase();
  when(() => save(any())).thenAnswer((_) async {});
  return SettingsBloc(
    saveSettingsUseCase: save,
    initialSettings: const SettingsEntity(),
  );
}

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
  Widget child, {
  ThemeData? theme,
}) async {
  final settingsBloc = _settingsBloc();
  addTearDown(settingsBloc.close);
  final environmentsBloc = _environmentsBloc();
  addTearDown(environmentsBloc.close);
  final collectionsBloc = _collectionsBloc();
  addTearDown(collectionsBloc.close);

  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? brutalistTheme(Brightness.light),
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

Future<void> _dragHandleBy(
  WidgetTester tester,
  Finder handle,
  double dy,
) async {
  final gesture = await tester.startGesture(tester.getCenter(handle));
  await tester.pump(const Duration(milliseconds: 20));
  await gesture.moveBy(Offset(0, dy / 2));
  await tester.pump(const Duration(milliseconds: 20));
  await gesture.moveBy(Offset(0, dy / 2));
  await tester.pump(const Duration(milliseconds: 20));
  await gesture.up();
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
    when(() => repository.putPanels(any())).thenAnswer((_) async {});
    when(() => repository.deletePanels(any())).thenAnswer((_) async {});
    when(() => repository.savePanelMeta(any(), any())).thenAnswer((_) async {});
  });

  _retentionTests(
    () => _loadedBloc(
      repository,
      sendRequestUseCase,
      const HttpRequestTabEntity(
        tabId: 't',
        config: HttpRequestConfigEntity(
          id: 'config',
          url: 'https://example.invalid/',
          headers: {},
        ),
      ),
    ),
  );

  for (final header in [false, true]) {
    final prefix = header ? 'header' : 'param';
    for (final compact in [false, true]) {
      testWidgets(
        '$prefix fields align and reserve draft slots (compact=$compact)',
        (tester) async {
          const tab = HttpRequestTabEntity(
            tabId: 'draft',
            config: HttpRequestConfigEntity(
              id: 'draft',
              url: 'https://example.test',
              headers: {},
            ),
          );
          final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
          addTearDown(bloc.close);
          await _pump(
            tester,
            bloc,
            header
                ? const HeadersTabView(tabId: 'draft')
                : const ParamsTabView(tabId: 'draft'),
            theme: classicTheme(Brightness.light, isCompact: compact),
          );
          Finder field(String role, int index) =>
              find.byKey(ValueKey('${prefix}_${role}_$index'));
          void checkAlignment(int index) {
            final key = tester.getRect(field('key', index));
            final value = tester.getRect(field('val', index));
            expect(value.size, key.size);
            expect(value.top, key.top);
          }

          IconButton button(IconData icon, int index) =>
              tester.widget<IconButton>(
                find.widgetWithIcon(IconButton, icon).at(index),
              );
          void checkDraft(int index) {
            checkAlignment(index);
            // Only the preceding data rows have actions. A blank row
            // cannot be toggled, dragged, duplicated or deleted.
            expect(field('enabled', index), findsNothing);
            expect(
              find.byType(ReorderableDragStartListener),
              findsNWidgets(index),
            );
            for (final icon in [Icons.content_copy, Icons.delete_outline]) {
              expect(
                find.widgetWithIcon(IconButton, icon),
                findsNWidgets(index),
              );
            }
          }

          checkDraft(0);
          final original = tester.getRect(field('key', 0));
          await tester.enterText(field('val', 0), 'draft');
          await tester.pump();
          expect(button(Icons.delete_outline, 0).onPressed, isNotNull);
          expect(field('enabled', 0), findsNothing);
          expect(find.byIcon(Icons.content_copy), findsNothing);
          expect(tester.getRect(field('key', 0)), original);
          await tester.enterText(field('val', 0), '');
          await tester.pump();
          checkDraft(0);
          await tester.enterText(field('key', 0), header ? 'Accept' : 'page');
          await tester.pump();
          expect(find.byIcon(Icons.history), findsOneWidget);
          expect(tester.getRect(field('key', 0)), original);
          checkAlignment(0);
          checkDraft(1);
          expect(button(Icons.content_copy, 0).onPressed, isNotNull);
          await tester.tap(field('enabled', 0));
          await tester.pump();
          checkAlignment(0);
          expect(button(Icons.content_copy, 0).onPressed, isNull);
          expect(button(Icons.delete_outline, 0).onPressed, isNotNull);
          await tester.pump(const Duration(seconds: 11));
        },
      );
    }
  }

  group('Queued row edits', () {
    const parked = ParkedParamEntity(key: 'tag', value: 'off', rowIndex: 1);
    const original = HttpRequestConfigEntity(
      id: 'request',
      url: 'https://gallery.invalid/old?tag=first&tag=last#old',
      headers: {'X-A': 'first', 'X-M': 'off', 'X-Z': 'last'},
      disabledHeaderKeys: {'X-M'},
      disabledParams: [parked],
    );
    const latestUrl = 'https://gallery.invalid/new?tag=first&tag=last#bookmark';

    Future<TabsBloc> mount(
      WidgetTester tester, {
      required bool header,
      HttpRequestConfigEntity config = original,
    }) async {
      final bloc = await _loadedBloc(
        repository,
        sendRequestUseCase,
        HttpRequestTabEntity(tabId: 't', config: config),
      );
      addTearDown(bloc.close);
      await _pump(
        tester,
        bloc,
        Builder(
          builder: (context) {
            final active = context.select<TabsBloc, bool>(
              (b) => b.state.activeTab?.tabId == 't',
            );
            return Offstage(
              offstage: !active,
              child: TickerMode(
                enabled: active,
                child: header
                    ? const HeadersTabView(tabId: 't')
                    : const ParamsTabView(tabId: 't'),
              ),
            );
          },
        ),
      );
      return bloc;
    }

    _rowDeletionTests(mount);

    // Use the real TextInput and row callbacks synchronously. Waiting even
    // one microtask between them would hide a stale UpdateTab snapshot.
    for (final header in [true, false]) {
      final prefix = header ? 'header' : 'param';
      testWidgets('$prefix pending edits survive a tab switch and resize', (
        tester,
      ) async {
        final bloc = await mount(tester, header: header);
        const other = HttpRequestConfigEntity(
          id: 'other',
          url: 'https://other.invalid',
        );
        final field = find.byKey(ValueKey('${prefix}_val_2'));
        await tester.showKeyboard(field);
        bloc
          ..add(const EditTabText('t', TabTextField.body, 'new body'))
          ..add(const AddTab(config: other));
        tester.testTextInput.enterText('background');
        await tester.pump();
        expect(field.hitTestable(), findsNothing);
        expect(bloc.state.activeTab!.config, other);
        final tab = bloc.state.tabs.byId('t')!;
        expect(tab.config.body, 'new body');
        expect(
          header ? tab.config.headers['X-Z'] : tab.config.params.last.value,
          'background',
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.binding.setSurfaceSize(const Size(390, 850));
        bloc.add(
          UpdateTab(
            tab.copyWith(
              config: tab.config.copyWith(
                headers: {...tab.config.headers, 'X-A': 'returned'},
                url: tab.config.url.replaceFirst('first', 'returned'),
              ),
            ),
          ),
        );
        await tester.pump();
        bloc.add(const ActivateTab('t'));
        await tester.idle();
        await tester.pump();
        expect(field.hitTestable(), findsOneWidget);
        expect(find.text('returned'), findsOneWidget);
        expect(find.text('background'), findsOneWidget);
        expect(bloc.state.tabs.last.config, other);
        await tester.pump(const Duration(seconds: 11));
      });
      for (final action in ['toggle', 'move']) {
        testWidgets(
          '$prefix restore after $action matches the displayed rows',
          (tester) async {
            final bloc = await mount(tester, header: header);
            final tab = bloc.state.activeTab!;
            final check = find.byKey(ValueKey('${prefix}_enabled_0'));
            if (action == 'toggle') {
              tester.widget<Checkbox>(check).onChanged!(false);
            } else {
              tester
                  .widget<ReorderableListView>(find.byType(ReorderableListView))
                  .onReorderItem!(2, 0);
            }
            bloc.add(UpdateTab(tab));
            await tester.pump();
            expect(bloc.state.activeTab!.config, tab.config);
            expect(tester.widget<Checkbox>(check).value, isTrue);
            expect(
              find.descendant(
                of: find.byKey(ValueKey('${prefix}_val_0')),
                matching: find.text('first'),
              ),
              findsOneWidget,
            );
            await tester.pump(const Duration(seconds: 11));
          },
        );
      }
      for (final restore in [false, true]) {
        testWidgets(
          '$prefix rapid typing matches the live draft (restore=$restore)',
          (tester) async {
            final bloc = await mount(tester, header: header);
            final tab = bloc.state.activeTab!;
            final trailing = find.byKey(ValueKey('${prefix}_val_3'));
            await tester.enterText(trailing, 'unnamed');
            await tester.pump();
            final target = find.descendant(
              of: find.byKey(ValueKey('${prefix}_val_0')),
              matching: find.byType(TextField),
            );
            await tester.showKeyboard(target);
            final controller = tester.widget<TextField>(target).controller!;
            const editing = TextEditingValue(
              text: 'lápis',
              selection: TextSelection(baseOffset: 4, extentOffset: 1),
              composing: TextRange(start: 1, end: 4),
            );
            tester.testTextInput
              ..enterText('láp')
              ..updateEditingValue(editing);
            if (restore) bloc.add(UpdateTab(tab));
            await tester.pump();
            final current = tester.widget<TextField>(target.hitTestable());
            final config = bloc.state.activeTab!.config;
            final expected = restore ? 'first' : editing.text;
            expect(
              header ? config.headers['X-A'] : config.params.first.value,
              expected,
            );
            expect(current.controller!.text, expected);
            expect(find.text('unnamed'), findsOneWidget);
            if (!restore) {
              expect(current.controller, same(controller));
              expect(current.controller!.value, editing);
              expect(current.focusNode!.hasPrimaryFocus, isTrue);
            }
            await tester.pump(const Duration(seconds: 11));
          },
        );
      }
      testWidgets('$prefix a sibling edit preserves a queued toggle', (
        tester,
      ) async {
        final bloc = await mount(tester, header: header);
        await tester.showKeyboard(find.byKey(ValueKey('${prefix}_val_2')));
        tester
            .widget<Checkbox>(find.byKey(ValueKey('${prefix}_enabled_0')))
            .onChanged!(false);
        tester.testTextInput.enterText('updated');
        await tester.pump();
        final config = bloc.state.activeTab!.config;
        if (header) {
          expect(config.headers['X-Z'], 'updated');
          expect(config.disabledHeaderKeys, {'X-M', 'X-A'});
        } else {
          expect(config.url, 'https://gallery.invalid/old?tag=updated#old');
          expect(
            config.disabledParams,
            containsAll([
              parked,
              const ParkedParamEntity(key: 'tag', value: 'first', rowIndex: 0),
            ]),
          );
        }
        await tester.pump(const Duration(seconds: 11));
      });
      for (final action in ['toggle', 'duplicate', 'move', 'undo']) {
        testWidgets('$prefix typing then $action keeps pending text', (
          tester,
        ) async {
          final bloc = await mount(tester, header: header);
          final field = find.byKey(ValueKey('${prefix}_val_2'));
          await tester.showKeyboard(field);
          // Register the initial value with Flutter's UndoHistory.
          await tester.pump(const Duration(milliseconds: 600));
          bloc
            ..add(const EditTabText('t', TabTextField.url, latestUrl))
            ..add(const EditTabText('t', TabTextField.body, 'new body'));
          tester.testTextInput.enterText('updated');
          switch (action) {
            case 'toggle':
              tester
                  .widget<Checkbox>(find.byKey(ValueKey('${prefix}_enabled_2')))
                  .onChanged!(false);
            case 'duplicate':
              tester
                  .widget<IconButton>(
                    find.widgetWithIcon(IconButton, Icons.content_copy).at(2),
                  )
                  .onPressed!();
            case 'move':
              tester
                  .widget<ReorderableListView>(find.byType(ReorderableListView))
                  .onReorderItem!(2, 0);
            case 'undo':
              tester
                  .state<UndoHistoryState<TextEditingValue>>(
                    find.descendant(
                      of: field,
                      matching: find.byType(UndoHistory<TextEditingValue>),
                    ),
                  )
                  .undo();
          }
          expect(bloc.state.activeTab!.config, original);
          final ready = Completer<HttpRequestConfigEntity?>();
          bloc.add(
            PrepareTabSave(tabId: 't', previousNodeId: null, ready: ready),
          );
          await tester.pump();
          final config = bloc.state.activeTab!.config;
          expect(await ready.future, config);
          expect(config.body, 'new body');
          if (header) {
            expect(config.url, latestUrl);
            expect(config.disabledParams, [parked]);
            expect(
              config.headers['X-Z'],
              action == 'undo' ? 'last' : 'updated',
            );
            expect(config.headers.keys, switch (action) {
              'move' => ['X-Z', 'X-A', 'X-M'],
              'duplicate' => ['X-A', 'X-M', 'X-Z', 'X-Z-copy'],
              _ => ['X-A', 'X-M', 'X-Z'],
            });
            if (action == 'duplicate') {
              expect(config.headers['X-Z-copy'], 'updated');
            }
            expect(config.disabledHeaderKeys, {
              'X-M',
              if (action == 'toggle') 'X-Z',
            });
          } else {
            expect(config.headers, original.headers);
            expect(config.disabledHeaderKeys, original.disabledHeaderKeys);
            final query = switch (action) {
              'move' => 'tag=updated&tag=first',
              'duplicate' => 'tag=first&tag=updated&tag=updated',
              'toggle' => 'tag=first',
              _ => 'tag=first&tag=last',
            };
            expect(config.url, 'https://gallery.invalid/new?$query#bookmark');
            expect(config.disabledParams, [
              parked,
              if (action == 'toggle')
                const ParkedParamEntity(
                  key: 'tag',
                  value: 'updated',
                  rowIndex: 2,
                ),
            ]);
          }
          expect(
            find.text(action == 'undo' ? 'last' : 'updated'),
            findsNWidgets(action == 'duplicate' ? 2 : 1),
          );
          await tester.pump(const Duration(seconds: 11));
          verify(() => repository.putTab(bloc.state.activeTab!)).called(1);
        });
      }
    }

    testWidgets('typing after a move follows the focused param controller', (
      tester,
    ) async {
      final bloc = await mount(tester, header: false);
      await tester.showKeyboard(find.byKey(const ValueKey('param_val_2')));
      tester
          .widget<ReorderableListView>(find.byType(ReorderableListView))
          .onReorderItem!(2, 0);
      tester.testTextInput.enterText('moved');
      await tester.pump();
      final result = bloc.state.activeTab!.config;
      expect(result.url, 'https://gallery.invalid/old?tag=moved&tag=first#old');
      expect(result.disabledParams, [parked]);
      expect(find.text('moved'), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
    });

    for (final action in ['toggle', 'duplicate']) {
      testWidgets(
        'param $action targets the visible occurrence after a URL insertion',
        (tester) async {
          final bloc = await mount(tester, header: false);
          await tester.showKeyboard(find.byKey(const ValueKey('param_val_2')));
          bloc.add(
            const EditTabText(
              't',
              TabTextField.url,
              'https://gallery.invalid/new?extra=q&tag=first&tag=last#bookmark',
            ),
          );
          tester.testTextInput.enterText('edited');
          if (action == 'toggle') {
            tester
                .widget<Checkbox>(find.byKey(const ValueKey('param_enabled_2')))
                .onChanged!(false);
          } else {
            tester
                .widget<IconButton>(
                  find.widgetWithIcon(IconButton, Icons.content_copy).at(2),
                )
                .onPressed!();
          }
          await tester.pump();
          final result = bloc.state.activeTab!.config;
          final suffix = action == 'toggle' ? '' : '&tag=edited&tag=edited';
          expect(
            result.url,
            'https://gallery.invalid/new?extra=q&tag=first$suffix#bookmark',
          );
          expect(result.disabledParams, [
            parked,
            if (action == 'toggle')
              const ParkedParamEntity(key: 'tag', value: 'edited', rowIndex: 3),
          ]);
          await tester.pump(const Duration(seconds: 11));
        },
      );
    }

    testWidgets(
      'identical query pairs keep their occurrence after a prefix insertion',
      (tester) async {
        final bloc = await mount(tester, header: false);
        bloc.add(
          const EditTabText(
            't',
            TabTextField.url,
            'https://gallery.invalid/?tag=same&tag=same',
          ),
        );
        await tester.idle();
        await tester.pump();
        expect(find.text('same'), findsNWidgets(2));
        await tester.showKeyboard(find.byKey(const ValueKey('param_val_2')));
        bloc.add(
          const EditTabText(
            't',
            TabTextField.url,
            'https://gallery.invalid/?extra=q&tag=same&tag=same',
          ),
        );
        tester.testTextInput.enterText('second');
        await tester.pump();
        final result = bloc.state.activeTab!.config;
        expect(
          result.url,
          'https://gallery.invalid/?extra=q&tag=same&tag=second',
        );
        expect(result.disabledParams, [parked]);
        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets('the trailing draft appends after new query pairs', (
      tester,
    ) async {
      final bloc = await mount(tester, header: false);
      await tester.enterText(
        find.byKey(const ValueKey('param_val_3')),
        'draft',
      );
      await tester.showKeyboard(find.byKey(const ValueKey('param_key_3')));
      bloc.add(
        const EditTabText(
          't',
          TabTextField.url,
          'https://gallery.invalid/?new=q&tag=first&tag=last',
        ),
      );
      tester.testTextInput
        ..enterText('a')
        ..enterText('added');
      await tester.pump();
      final result = bloc.state.activeTab!.config;
      expect(
        result.url,
        'https://gallery.invalid/?new=q&tag=first&tag=last&added=draft',
      );
      expect(result.disabledParams, [parked]);
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('an unnamed draft leaves raw query spelling untouched', (
      tester,
    ) async {
      final bloc = await mount(tester, header: false);
      const url = 'https://gallery.invalid/?q=a+b&item=%2f#about';
      bloc.add(const EditTabText('t', TabTextField.url, url));
      await tester.idle();
      await tester.pump();
      final before = bloc.state.activeDraft;
      await tester.enterText(
        find.byKey(const ValueKey('param_val_3')),
        'draft',
      );
      await tester.pump();
      expect(bloc.state.activeTab!.config.url, url);
      expect(bloc.state.activeDraft, before);
      expect(find.text('draft'), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('adding a generated header keeps a just-edited sibling', (
      tester,
    ) async {
      final bloc = await mount(tester, header: true);
      await tester.showKeyboard(find.byKey(const ValueKey('header_val_0')));
      bloc.add(const EditTabText('t', TabTextField.body, 'other'));
      tester.testTextInput.enterText('updated');
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('auto_header_add_Accept-Encoding')),
          )
          .onPressed!();
      await tester.pump();
      final result = bloc.state.activeTab!.config;
      expect(result.headers['X-A'], 'updated');
      expect(result.headers['Accept-Encoding'], 'gzip');
      expect(result.disabledHeaderKeys, {'X-M'});
      expect(result.body, 'other');
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('a row edit keeps different query values entered in the URL', (
      tester,
    ) async {
      final bloc = await mount(tester, header: false);
      await tester.showKeyboard(find.byKey(const ValueKey('param_val_2')));
      bloc.add(
        const EditTabText(
          't',
          TabTextField.url,
          'https://gallery.invalid/new?tag=remote&tag=last&extra=added#bookmark',
        ),
      );
      tester.testTextInput.enterText('updated');
      await tester.pump();
      final result = bloc.state.activeTab!.config;
      expect(
        result.url,
        'https://gallery.invalid/new?tag=remote&tag=updated&extra=added#bookmark',
      );
      expect(result.disabledParams, [parked]);
      await tester.pump(const Duration(seconds: 11));
    });
  });

  group('ParamsTabView (URL is the single source of truth)', () {
    const tab = HttpRequestTabEntity(
      tabId: 't',
      config: HttpRequestConfigEntity(
        id: 't',
        url: 'https://x.dev/api?a=1&b=2',
      ),
    );

    testWidgets('drag-reorder rewrites the URL query order', (tester) async {
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);
      await _pump(tester, bloc, const ParamsTabView(tabId: 't'));

      final row0 = tester.getCenter(find.byKey(const ValueKey('param_key_0')));
      final row1 = tester.getCenter(find.byKey(const ValueKey('param_key_1')));
      await _dragHandleBy(
        tester,
        find.byIcon(Icons.drag_indicator).first,
        row1.dy - row0.dy + 8,
      );

      expect(
        bloc.state.tabs.byId('t')!.config.url,
        'https://x.dev/api?b=2&a=1',
      );

      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets(
      'duplicate inserts an exact copy below — duplicates are legal in a '
      'query string',
      (tester) async {
        final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
        addTearDown(bloc.close);
        await _pump(tester, bloc, const ParamsTabView(tabId: 't'));

        await tester.tap(find.byIcon(Icons.content_copy).first);
        await tester.pumpAndSettle();

        expect(
          bloc.state.tabs.byId('t')!.config.url,
          'https://x.dev/api?a=1&a=1&b=2',
        );

        await tester.pump(const Duration(seconds: 11));
      },
    );
  });

  group('ParamsTabView with a parked (B1) row interleaved', () {
    // Display order (ParamRowComposer.compose): a(0, enabled),
    // z(1, parked), b(2, enabled).
    const tab = HttpRequestTabEntity(
      tabId: 'tp',
      config: HttpRequestConfigEntity(
        id: 'tp',
        url: 'https://x.dev/api?a=1&b=2',
        disabledParams: [ParkedParamEntity(key: 'z', value: '9', rowIndex: 1)],
      ),
    );

    testWidgets(
      'dragging an enabled row across a parked row reorders only the URL '
      "sequence and leaves the parked row's rowIndex anchor untouched",
      (tester) async {
        final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
        addTearDown(bloc.close);
        await _pump(tester, bloc, const ParamsTabView(tabId: 'tp'));

        // Drag the last data row (b, display index 2) all the way up past
        // the parked row (z) to land before the first row (a).
        await _dragHandleBy(
          tester,
          find.byIcon(Icons.drag_indicator).at(2),
          -1000,
        );

        final result = bloc.state.tabs.byId('tp')!.config;
        expect(result.url, 'https://x.dev/api?b=2&a=1');
        expect(
          result.disabledParams,
          const [ParkedParamEntity(key: 'z', value: '9', rowIndex: 1)],
          reason:
              "the parked row's rowIndex anchor is never rewritten by a "
              'reorder — only the enabled/URL sequence moves',
        );

        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets(
      'an enabled-row drag that crosses only the parked row (no net enabled '
      '/ URL order change) leaves the rendered key order matching canonical '
      "order — regression test for the editor's persistent visual-desync "
      'bug (Task 2B.3 review concern)',
      (tester) async {
        final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
        addTearDown(bloc.close);
        await _pump(tester, bloc, const ParamsTabView(tabId: 'tp'));

        final row0 = tester.getCenter(
          find.byKey(const ValueKey('param_key_0')),
        );
        final row1 = tester.getCenter(
          find.byKey(const ValueKey('param_key_1')),
        );
        // Drag 'a' (display index 0, enabled) down past the parked row 'z'
        // only, landing just before 'b' — the enabled sequence [a, b] is
        // unchanged (only 'z', a parked row, was conceptually crossed), so
        // this is a no-op from the canonical (URL + disabledParams)
        // perspective: Bloc.emit suppresses the state entirely (byte-
        // identical entity), and the widget never rebuilds.
        await _dragHandleBy(
          tester,
          find.byIcon(Icons.drag_indicator).first,
          row1.dy - row0.dy + 8,
        );

        final result = bloc.state.tabs.byId('tp')!.config;
        expect(
          result.url,
          'https://x.dev/api?a=1&b=2',
          reason: 'crossing only the parked row nets no enabled-order change',
        );
        expect(result.disabledParams, const [
          ParkedParamEntity(key: 'z', value: '9', rowIndex: 1),
        ]);

        // The regression: the editor must not have locally reordered its
        // row controllers ahead of the (no-op) host round-trip. Rendered
        // key order must still match canonical display order: a, z, b.
        String keyTextAt(int index) => tester
            .widget<TextField>(
              find.descendant(
                of: find.byKey(ValueKey('param_key_$index')),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text;
        expect(keyTextAt(0), 'a');
        expect(keyTextAt(1), 'z');
        expect(keyTextAt(2), 'b');

        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets('dragging a parked handle keeps the URL and order unchanged', (
      tester,
    ) async {
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);
      await _pump(tester, bloc, const ParamsTabView(tabId: 'tp'));

      await _dragHandleBy(
        tester,
        find.byIcon(Icons.drag_indicator).at(1),
        -1000,
      );
      expect(bloc.state.tabs.byId('tp')!.config, tab.config);
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: find.byKey(const ValueKey('param_key_1')),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        'z',
      );

      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets(
      'dragging the parked row itself is a no-op at the host level — it has '
      'no live URL position to reorder into (defense in depth: the UI can '
      "no longer trigger this since the row's handle is disabled, but "
      "ParamsTabView's own reorder() guard is still exercised directly)",
      (tester) async {
        final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
        addTearDown(bloc.close);
        await _pump(tester, bloc, const ParamsTabView(tabId: 'tp'));

        final editor = tester.widget<KeyValueListEditor<List<ParamRow>>>(
          find.byType(KeyValueListEditor<List<ParamRow>>),
        );
        editor.onReorder!(1, 0);
        await tester.pumpAndSettle();

        final result = bloc.state.tabs.byId('tp')!.config;
        expect(result.url, 'https://x.dev/api?a=1&b=2');
        expect(result.disabledParams, const [
          ParkedParamEntity(key: 'z', value: '9', rowIndex: 1),
        ]);

        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets(
      'duplicating the parked row is a no-op at the host level (defense in '
      'depth: same rationale as the reorder no-op above)',
      (tester) async {
        final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
        addTearDown(bloc.close);
        await _pump(tester, bloc, const ParamsTabView(tabId: 'tp'));

        final editor = tester.widget<KeyValueListEditor<List<ParamRow>>>(
          find.byType(KeyValueListEditor<List<ParamRow>>),
        );
        editor.onDuplicate!(1);
        await tester.pumpAndSettle();

        final result = bloc.state.tabs.byId('tp')!.config;
        expect(result.url, 'https://x.dev/api?a=1&b=2');
        expect(result.disabledParams, const [
          ParkedParamEntity(key: 'z', value: '9', rowIndex: 1),
        ]);

        await tester.pump(const Duration(seconds: 11));
      },
    );
  });

  group('HeadersTabView (insertion-ordered map)', () {
    const tab = HttpRequestTabEntity(
      tabId: 'h',
      config: HttpRequestConfigEntity(
        id: 'h',
        headers: {'Accept': '*/*', 'X-One': '1'},
      ),
    );

    testWidgets('drag-reorder rebuilds the map in the new order', (
      tester,
    ) async {
      final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
      addTearDown(bloc.close);
      await _pump(tester, bloc, const HeadersTabView(tabId: 'h'));

      final row0 = tester.getCenter(find.byKey(const ValueKey('header_key_0')));
      final row1 = tester.getCenter(find.byKey(const ValueKey('header_key_1')));
      await _dragHandleBy(
        tester,
        find.byIcon(Icons.drag_indicator).first,
        row1.dy - row0.dy + 8,
      );

      expect(
        bloc.state.tabs.byId('h')!.config.headers.keys.toList(),
        ['X-One', 'Accept'],
        reason:
            'requires order-significant equality (Task 2B.2) or the '
            'reordered state emission is suppressed',
      );
      // Rendered order must also reflect the swap (2B.3 review fix): with no
      // disabled rows present, the editor's enabled-subsequence pre-move
      // reduces to the original flat splice, so this exercises the real
      // HeadersTabView/TabsBloc wiring end-to-end (not just harness-level
      // tests) and guards against headers' own buildWhen — order-insensitive
      // — ever being the sole resync signal.
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: find.byKey(const ValueKey('header_key_0')),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        'X-One',
      );
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: find.byKey(const ValueKey('header_key_1')),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        'Accept',
      );

      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets(
      "duplicate inserts a '-copy' key directly below with the same value",
      (tester) async {
        final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
        addTearDown(bloc.close);
        await _pump(tester, bloc, const HeadersTabView(tabId: 'h'));

        await tester.tap(find.byIcon(Icons.content_copy).first);
        await tester.pumpAndSettle();

        final headers = bloc.state.tabs.byId('h')!.config.headers;
        expect(headers.keys.toList(), ['Accept', 'Accept-copy', 'X-One']);
        expect(headers['Accept-copy'], '*/*');

        await tester.pump(const Duration(seconds: 11));
      },
    );
  });

  group('HeadersTabView with a disabled row interleaved', () {
    // Insertion order: A(0, enabled), Z(1, disabled via disabledHeaderKeys),
    // B(2, enabled). Unlike params' parked rows, a disabled header row stays
    // inline as a regular map member (position is orthogonal to
    // disabledHeaderKeys — see the file header), so HeadersTabView.reorder
    // splices the FULL entries list, disabled rows included.
    const tab = HttpRequestTabEntity(
      tabId: 'hd',
      config: HttpRequestConfigEntity(
        id: 'hd',
        headers: {'A': '1', 'Z': '2', 'B': '3'},
        disabledHeaderKeys: {'Z'},
      ),
    );

    testWidgets(
      'dragging an enabled row across a disabled row updates BOTH the '
      'canonical map order and the rendered row order — regression test '
      "for HeadersTabView's order-insensitive buildWhen/equals (Task 2B.3 "
      'follow-up): with a disabled row present, a reorder-only UpdateTab '
      'silently never reaches the screen even though the canonical map is '
      'already correctly reordered',
      (tester) async {
        final bloc = await _loadedBloc(repository, sendRequestUseCase, tab);
        addTearDown(bloc.close);
        await _pump(tester, bloc, const HeadersTabView(tabId: 'hd'));

        // Z (index 1) has no drag handle of its own (rowEnabled gating), so
        // only A (icon index 0) and B (icon index 1) render one. Drag A down
        // by roughly one row's height to land just past Z, before B.
        final row0 = tester.getCenter(
          find.byKey(const ValueKey('header_key_0')),
        );
        final row1 = tester.getCenter(
          find.byKey(const ValueKey('header_key_1')),
        );
        await _dragHandleBy(
          tester,
          find.byIcon(Icons.drag_indicator).first,
          row1.dy - row0.dy + 8,
        );

        final headers = bloc.state.tabs.byId('hd')!.config.headers;
        expect(
          headers.keys.toList(),
          ['Z', 'A', 'B'],
          reason:
              'canonical map order is already order-significant at the '
              'entity level (Task 2B.2) regardless of this bug',
        );

        String keyTextAt(int index) => tester
            .widget<TextField>(
              find.descendant(
                of: find.byKey(ValueKey('header_key_$index')),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text;
        expect(
          [keyTextAt(0), keyTextAt(1), keyTextAt(2)],
          ['Z', 'A', 'B'],
          reason:
              'the rendered order must track canonical order — this is '
              'the assertion that fails while buildWhen/equals stay '
              'order-insensitive',
        );

        await tester.pump(const Duration(seconds: 11));
      },
    );
  });
}

void _rowDeletionTests(
  Future<TabsBloc> Function(
    WidgetTester tester, {
    required bool header,
    HttpRequestConfigEntity config,
  })
  mount,
) {
  for (final header in [true, false]) {
    final section = header ? 'header' : 'param';
    for (final action in ['duplicate', 'move', 'delete', 'delete next']) {
      testWidgets('imported unnamed $section → $action uses the real slot', (
        tester,
      ) async {
        const source = HttpRequestConfigEntity(
          id: 'from-file',
          url: 'https://example.invalid/?Next=live&Tail=tail',
          headers: {'': 'imported', 'Next': 'live', 'Tail': 'tail'},
          disabledParams: [
            ParkedParamEntity(key: '', value: 'imported', rowIndex: 0),
          ],
        );
        final bloc = await mount(tester, header: header, config: source);
        TextEditingController controller(WidgetTester tester, Finder cell) =>
            tester
                .widget<TextField>(
                  find.descendant(of: cell, matching: find.byType(TextField)),
                )
                .controller!;
        List<String> visible() => [
          for (var i = 0; i < 5; i++)
            if (find.byKey(ValueKey('${section}_val_$i')).evaluate().isNotEmpty)
              controller(
                tester,
                find.byKey(ValueKey('${section}_val_$i')),
              ).text,
        ];
        expect(visible(), ['imported', 'live', 'tail', '']);
        if (action == 'duplicate') {
          await tester.tap(find.byIcon(Icons.content_copy).at(1));
        } else if (action == 'move') {
          tester
              .widget<ReorderableListView>(find.byType(ReorderableListView))
              .onReorderItem!(1, 2);
        } else {
          final index = action == 'delete' ? 0 : 1;
          await tester.tap(find.byIcon(Icons.delete_outline).at(index));
        }
        await tester.pumpAndSettle();
        final config = bloc.state.activeTab!.config;
        final expected = switch (action) {
          'duplicate' => ['imported', 'live', 'live', 'tail'],
          'move' => ['imported', 'tail', 'live'],
          'delete' => ['live', 'tail'],
          _ => ['imported', 'tail'],
        };
        expect(
          header
              ? config.headers.values.toList()
              : [
                  for (final row in config.disabledParams) row.value,
                  for (final row in config.params) row.value,
                ],
          expected,
        );
        expect(visible(), [...expected, '']);
        if (action.startsWith('delete')) {
          await tester.tap(find.text('UNDO'));
          await tester.pumpAndSettle();
          expect(bloc.state.activeTab!.config, source);
          expect(visible(), ['imported', 'live', 'tail', '']);
        }
        await tester.pump(const Duration(seconds: 11));
      });
    }
  }

  const sample = HttpRequestConfigEntity(
    id: 'fixture',
    url: 'https://example.invalid/?flag&tag=a+b&&encoded=%2f#frag?flag',
    headers: {'Alpha': 'first', 'X-Hidden': 'private-sample', 'Final': 'last'},
    disabledHeaderKeys: {'X-Hidden'},
    disabledParams: [ParkedParamEntity(key: 'tag', value: 'a b', rowIndex: 2)],
  );
  final undo = find.text('UNDO');
  Future<void> remove(WidgetTester tester, int index) async {
    await tester.tap(find.byIcon(Icons.delete_outline).at(index));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(undo.hitTestable(), findsOneWidget);
    final bar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(bar.duration, const Duration(seconds: 5));
    expect((bar.content as Text).data, isNot(contains('private-sample')));
    expect((bar.content as Text).data, isNot(contains('X-Hidden')));
  }

  Future<void> restore(WidgetTester tester) async {
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(undo, findsNothing);
  }

  HttpRequestConfigEntity current(TabsBloc bloc) =>
      bloc.state.findTab('t')!.config;

  void deleteAt(WidgetTester tester, int index) {
    tester
        .widget<IconButton>(
          find.widgetWithIcon(IconButton, Icons.delete_outline).at(index),
        )
        .onPressed!();
  }

  const imported = HttpRequestConfigEntity(
    id: 'existing-blank-key',
    url: 'https://example.invalid/?Next=a+b&&Tail=%2f#fragment',
    headers: {'': 'stored', 'Next': 'a b', 'Tail': '/'},
    disabledHeaderKeys: {''},
    disabledParams: [
      ParkedParamEntity(key: '', value: 'stored', rowIndex: 0),
      ParkedParamEntity(key: '', value: 'stored', rowIndex: 2),
    ],
  );
  for (final header in [true, false]) {
    final section = header ? 'header' : 'param';
    for (final draftFirst in [false, true]) {
      testWidgets(
        'stored unnamed $section survives typing (draft first $draftFirst)',
        (tester) async {
          final bloc = await mount(tester, header: header, config: imported);
          Future<void> edit(int index, String text) async {
            await tester.enterText(
              find.byKey(ValueKey('${section}_val_$index')),
              text,
            );
            await tester.pumpAndSettle();
          }

          void verifySaved() {
            final config = current(bloc);
            expect(config.headers.keys, imported.headers.keys);
            expect(config.headers[''], 'stored');
            expect(config.disabledHeaderKeys, {''});
            expect(config.disabledParams, imported.disabledParams);
            expect(config.params.map((p) => p.key), ['Next', 'Tail']);
          }

          if (draftFirst) {
            await edit(header ? 3 : 4, 'draft');
            expect(current(bloc), imported);
          }
          await edit(1, 'new');
          if (!draftFirst) await edit(header ? 3 : 4, 'draft');
          verifySaved();
          final saved = current(bloc);
          expect(
            header ? saved.headers['Next'] : saved.params.first.value,
            'new',
          );
          bloc.add(const AddPanel(name: 'Second'));
          await tester.pumpAndSettle();
          expect(bloc.state.activePanelId, isNot('p1'));
          bloc.add(const SetActivePanel('p1'));
          await tester.pumpAndSettle();
          verifySaved();
          // Only the editor remembers the draft across panel switches.
          expect(find.text('draft'), findsOneWidget);
          await remove(tester, 1);
          if (header) {
            expect(current(bloc).headers.keys, ['', 'Tail']);
          } else {
            expect(current(bloc).params.single.key, 'Tail');
            expect(current(bloc).disabledParams.map((p) => p.value), [
              'stored',
              'stored',
            ]);
          }
          await restore(tester);
          expect(current(bloc), saved);
          await tester.pump(const Duration(seconds: 11));
        },
      );
    }
  }

  for (final header in [true, false]) {
    final section = header ? 'header' : 'param';
    for (final clear in [false, true]) {
      testWidgets('Bulk keeps hidden $section fields (clear $clear)', (
        tester,
      ) async {
        final source = imported.copyWith(
          headers: {'Next': 'a b', '': 'stored', 'Tail': '/'},
        );
        final bloc = await mount(tester, header: header, config: source);
        await tester.tap(find.text('Bulk edit'));
        await tester.pumpAndSettle();
        final bulk = find.byKey(ValueKey('${section}_bulk'));
        expect(
          tester.widget<TextField>(bulk).controller!.text,
          'Next: a b\nTail: /',
        );
        final text = clear ? '' : 'Next: changed\n//Tail: /\n: local';
        await tester.enterText(bulk, text);
        await tester.pumpAndSettle();
        final config = current(bloc);
        if (header) {
          expect(config.headers.keys, clear ? [''] : ['Next', '', 'Tail']);
          expect(config.headers[''], 'stored');
          expect(config.disabledHeaderKeys, clear ? {''} : {'', 'Tail'});
        } else {
          expect(
            config.params.map((p) => p.key),
            clear ? <String>[] : ['Next'],
          );
          expect(
            config.disabledParams.map((p) => p.key),
            clear ? ['', ''] : ['', '', 'Tail'],
          );
          expect(
            config.disabledParams.map((p) => p.rowIndex),
            clear ? [0, 1] : [0, 2, 3],
          );
          expect(config.disabledParams.take(2).map((p) => p.value), [
            'stored',
            'stored',
          ]);
        }
        expect(tester.widget<TextField>(bulk).controller!.text, text);
        await tester.tap(find.text('Edit as rows'));
        await tester.pumpAndSettle();
        expect(find.text('stored'), findsNWidgets(header ? 1 : 2));
        expect(find.text('local'), findsNothing);
        await tester.pump(const Duration(seconds: 11));
      });
    }
  }
  testWidgets(
    'Bulk keeps hidden pairs and raw query when only disabled text changes',
    (tester) async {
      final bloc = await mount(tester, header: false, config: imported);
      await tester.tap(find.text('Bulk edit'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('param_bulk'));
      await tester.enterText(field, 'Next: a b\nTail: /\n//Offline: changed');
      await tester.pumpAndSettle();
      expect(current(bloc).url, imported.url);
      expect(current(bloc).disabledParams.map((p) => p.key), [
        '',
        '',
        'Offline',
      ]);
      await tester.enterText(field, 'Next: a b\nTail: /');
      await tester.pumpAndSettle();
      expect(current(bloc), imported);
      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'Bulk keeps hidden fields only while they exist in the live request',
    (tester) async {
      final bloc = await mount(tester, header: true, config: imported);
      await tester.tap(find.text('Bulk edit'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('header_bulk'));
      final tab = bloc.state.activeTab!;
      bloc.add(
        UpdateTab(
          tab.copyWith(
            config: imported.copyWith(
              headers: {'Next': 'a b', 'Tail': '/'},
              disabledHeaderKeys: const {},
            ),
          ),
        ),
      );
      tester.widget<TextField>(field).onChanged!('Next: changed\nTail: /');
      await tester.pumpAndSettle();
      expect(current(bloc).headers, {'Next': 'changed', 'Tail': '/'});
      expect(current(bloc).disabledHeaderKeys, isEmpty);
      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets('stored unnamed header can be renamed without losing its mask', (
    tester,
  ) async {
    final bloc = await mount(tester, header: true, config: imported);
    final key = find.byKey(const ValueKey('header_key_0'));
    await tester.enterText(find.byKey(const ValueKey('header_val_0')), 'kept');
    await tester.pumpAndSettle();
    expect(current(bloc).headers[''], 'kept');
    await tester.enterText(key, 'Fixed');
    await tester.pumpAndSettle();
    expect(current(bloc).headers.keys, ['Fixed', 'Next', 'Tail']);
    expect(current(bloc).headers['Fixed'], 'kept');
    expect(current(bloc).disabledHeaderKeys, {'Fixed'});
    await tester.enterText(key, '');
    await tester.pumpAndSettle();
    expect(current(bloc).headers.keys, ['Next', 'Tail']);
    expect(current(bloc).disabledHeaderKeys, isEmpty);
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('deleting a moved header uses the key from that controller', (
    tester,
  ) async {
    final bloc = await mount(tester, header: true, config: sample);
    final button = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.delete_outline).at(2),
    );
    tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorderItem!(2, 0);
    button.onPressed!();
    await tester.pumpAndSettle();
    expect(current(bloc).headers.keys, ['Alpha', 'X-Hidden']);
    await restore(tester);
    expect(current(bloc).headers.keys, ['Final', 'Alpha', 'X-Hidden']);
  });

  for (final header in [false, true]) {
    final prefix = header ? 'header' : 'param';
    testWidgets('a queued $prefix delete cannot edit a replacement request', (
      tester,
    ) async {
      final bloc = await mount(tester, header: header, config: sample);
      final next = sample.withId('another');
      bloc.add(UpdateTab(bloc.state.activeTab!.copyWith(config: next)));
      deleteAt(tester, 0);
      await tester.pumpAndSettle();
      expect(current(bloc), next);
      expect(undo, findsNothing);
      // Only data rows offer Delete, including the parked parameter.
      expect(find.byIcon(Icons.delete_outline), findsNWidgets(header ? 3 : 4));
    });
    for (final duplicate in [false, true]) {
      testWidgets(
        'deleting the first $prefix before a sibling action ($duplicate)',
        (tester) async {
          final bloc = await mount(tester, header: header);
          deleteAt(tester, 0);
          if (duplicate) {
            tester
                .widget<IconButton>(
                  find.widgetWithIcon(IconButton, Icons.content_copy).at(2),
                )
                .onPressed!();
          } else {
            tester
                .widget<Checkbox>(find.byKey(ValueKey('${prefix}_enabled_2')))
                .onChanged!(false);
          }
          await tester.pumpAndSettle();
          final result = current(bloc);
          if (header) {
            if (duplicate) {
              expect(result.headers.keys, ['X-M', 'X-Z', 'X-Z-copy']);
            } else {
              expect(result.disabledHeaderKeys, {'X-M', 'X-Z'});
            }
          } else if (duplicate) {
            expect(result.params.map((e) => e.value), ['last', 'last']);
          } else {
            expect(result.disabledParams.map((e) => e.value), ['off', 'last']);
          }
        },
      );
    }
  }

  for (final index in [1, 2]) {
    testWidgets('Undo picks the intended active or parked parameter ($index)', (
      tester,
    ) async {
      final bloc = await mount(tester, header: false, config: sample);
      await remove(tester, index);
      final edited = current(bloc);
      expect(
        edited.url,
        index == 2
            ? sample.url
            : 'https://example.invalid/?flag&&encoded=%2f#frag?flag',
      );
      expect(edited.disabledParams.length, index == 2 ? 0 : 1);
      bloc.add(const EditTabText('t', TabTextField.body, 'new body'));
      await tester.pump();
      await restore(tester);
      expect(current(bloc), sample.copyWith(body: 'new body'));
    });
  }

  testWidgets(
    'restore a disabled header in Bulk without disturbing other edits',
    (tester) async {
      final bloc = await mount(tester, header: true, config: sample);
      await remove(tester, 1);
      expect(current(bloc).headers.keys, ['Alpha', 'Final']);
      expect(current(bloc).disabledHeaderKeys, isEmpty);
      await tester.tap(find.text('Bulk edit'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('header_bulk'));
      await tester.enterText(field, 'Alpha: edited\nFinal: last');
      await tester.pump();
      await restore(tester);
      expect(current(bloc).headers.keys, sample.headers.keys);
      expect(current(bloc).headers['Alpha'], 'edited');
      expect(current(bloc).headers['X-Hidden'], 'private-sample');
      expect(current(bloc).disabledHeaderKeys, {'X-Hidden'});
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Alpha: edited\n//X-Hidden: private-sample\nFinal: last',
      );
    },
  );

  testWidgets('keep a recreated header with new case and value', (
    tester,
  ) async {
    final bloc = await mount(tester, header: true, config: sample);
    await remove(tester, 1);
    await tester.enterText(
      find.byKey(const ValueKey('header_key_2')),
      'x-hidden',
    );
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('header_val_2')), 'new');
    await tester.pump();
    await restore(tester);
    expect(current(bloc).headers, {
      'Alpha': 'first',
      'Final': 'last',
      'x-hidden': 'new',
    });
    expect(current(bloc).disabledHeaderKeys, isEmpty);
  });

  testWidgets('Undo addresses the original tab without activating it', (
    tester,
  ) async {
    final bloc = await mount(tester, header: false, config: sample);
    await remove(tester, 0);
    bloc.add(
      const AddTab(
        config: HttpRequestConfigEntity(
          id: 'other',
          url: 'https://other.invalid',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final other = bloc.state.activeTab!;
    expect(other.tabId, isNot('t'));
    await restore(tester);
    expect(bloc.state.activeTab, other);
    expect(current(bloc), sample);
  });

  testWidgets('Undo cannot recreate a closed tab', (tester) async {
    final bloc = await mount(tester, header: false, config: sample);
    await remove(tester, 0);
    bloc
      ..add(const AddTab())
      ..add(const RemoveTab('t'));
    await tester.pumpAndSettle();
    final other = bloc.state.activeTab!;
    await restore(tester);
    expect(bloc.state.activeTab, other);
    expect(bloc.state.findTab('t'), isNull);
  });

  for (final header in [false, true]) {
    final prefix = header ? 'header' : 'param';
    testWidgets(
      'an unnamed $prefix draft stays local through delete and Undo',
      (tester) async {
        final bloc = await mount(tester, header: header);
        final original = current(bloc);
        final field = find.byKey(ValueKey('${prefix}_val_3'));
        await tester.enterText(field, 'private-sample');
        await tester.pump();
        await remove(tester, 3);
        expect(current(bloc), original);
        await restore(tester);
        final input = find.descendant(
          of: field,
          matching: find.byType(TextField),
        );
        expect(
          tester.widget<TextField>(input).controller!.text,
          'private-sample',
        );
        expect(current(bloc), original);
      },
    );

    testWidgets('a repeated callback cannot delete a neighboring $prefix row', (
      tester,
    ) async {
      final bloc = await mount(tester, header: header);
      final button = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.delete_outline).at(1),
      );
      final perform = button.onPressed!;
      perform();
      perform();
      await tester.pumpAndSettle();
      expect(
        header
            ? current(bloc).headers.values
            : current(bloc).params.map((p) => p.value),
        ['first', 'last'],
      );
      expect(undo.hitTestable(), findsOneWidget);
      await restore(tester);
      expect(
        header
            ? current(bloc).disabledHeaderKeys.length
            : current(bloc).disabledParams.length,
        1,
      );
    });
  }

  testWidgets('successive deletes expose only the latest undo', (tester) async {
    final bloc = await mount(tester, header: true, config: sample);
    await remove(tester, 2);
    await remove(tester, 1);
    await restore(tester);
    expect(current(bloc).headers.keys, ['Alpha', 'X-Hidden']);
    expect(current(bloc).disabledHeaderKeys, {'X-Hidden'});
    await tester.pump(const Duration(seconds: 6));
    expect(undo, findsNothing);
  });

  testWidgets('the row undo expires after five seconds', (tester) async {
    final bloc = await mount(tester, header: true, config: sample);
    await remove(tester, 1);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(undo, findsNothing);
    expect(current(bloc).headers.containsKey('X-Hidden'), isFalse);
  });
}

void _retentionTests(Future<TabsBloc> Function() load) {
  Future<TabsBloc> mount(WidgetTester tester, {required bool header}) async {
    final bloc = await load();
    addTearDown(bloc.close);
    await _pump(
      tester,
      bloc,
      BlocBuilder<TabsBloc, TabsState>(
        buildWhen: (a, b) =>
            a.activeTab?.tabId != b.activeTab?.tabId ||
            !identical(a.tabs, b.tabs),
        builder: (context, state) => TabContentStack(
          tabs: state.tabs,
          activeIndex: state.activeIndex,
          childBuilder: (id) =>
              header ? HeadersTabView(tabId: id) : ParamsTabView(tabId: id),
        ),
      ),
    );
    return bloc;
  }

  TextEditingController controller(WidgetTester tester, Finder field) => tester
      .widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      )
      .controller;

  Finder headerKey(int i) => find.byKey(ValueKey('header_key_$i'));
  Finder headerValue(int i) => find.byKey(ValueKey('header_val_$i'));
  final bulkHeaders = find.byKey(const ValueKey('header_bulk'));
  const display = [
    ('X', 'first'),
    ('Other', 'keep'),
    ('X', 'mid'),
    ('X', 'last'),
  ];

  Future<TabsBloc> duplicateHeaders(WidgetTester tester) async {
    final bloc = await mount(tester, header: true);
    for (final (i, (name, value)) in display.indexed) {
      await tester.enterText(headerKey(i), name);
      await tester.pump();
      await tester.enterText(headerValue(i), value);
      await tester.pump();
    }
    expect(bloc.state.activeTab!.config.headers, {
      'X': 'last',
      'Other': 'keep',
    });
    return bloc;
  }

  for (final bulk in [true, false]) {
    testWidgets(
      'duplicate header draft survives ${bulk ? 'Bulk' : 'LRU eviction'}',
      (tester) async {
        final bloc = await duplicateHeaders(tester);
        final original = bloc.state.activeTab!.config;
        const selection = TextSelection(baseOffset: 4, extentOffset: 1);
        controller(tester, headerValue(0)).selection = selection;
        if (bulk) {
          await tester.tap(find.text('Bulk edit'));
          await tester.pumpAndSettle();
          expect(controller(tester, bulkHeaders).text, 'X: last\nOther: keep');
          await tester.tap(find.text('Edit as rows'));
        } else {
          for (var i = 0; i < kMaxLiveTabViews; i++) {
            bloc.add(AddTab(config: HttpRequestConfigEntity(id: 'other-$i')));
            await tester.pumpAndSettle();
          }
          expect(
            find.byWidgetPredicate(
              (w) => w is HeadersTabView && w.tabId == 't',
              skipOffstage: false,
            ),
            findsNothing,
          );
          bloc.add(const ActivateTab('t'));
        }
        await tester.pumpAndSettle();
        expect(bloc.state.activeTab!.config, original);
        for (final (i, (name, value)) in display.indexed) {
          expect(controller(tester, headerKey(i)).text, name);
          expect(controller(tester, headerValue(i)).text, value);
        }
        expect(controller(tester, headerValue(0)).selection, selection);
        // A header name maps to one value. All occurrences stay editable
        // and individually deletable, but only "Other" is unambiguous.
        for (final i in [0, 1, 2, 3]) {
          bool enabled(IconData icon) =>
              tester
                  .widget<IconButton>(
                    find.widgetWithIcon(IconButton, icon).at(i),
                  )
                  .onPressed !=
              null;
          expect(enabled(Icons.content_copy), i == 1);
          expect(enabled(Icons.delete_outline), isTrue);
          expect(
            tester
                    .widget<Checkbox>(find.byKey(ValueKey('header_enabled_$i')))
                    .onChanged !=
                null,
            i == 1,
          );
          expect(
            tester
                .widget<ReorderableDragStartListener>(
                  find.byType(ReorderableDragStartListener).at(i),
                )
                .enabled,
            i == 1,
          );
        }
        await tester.enterText(headerKey(0), 'New');
        await tester.pump();
        final edited = bloc.state.activeTab!.config.headers;
        expect(edited.keys, ['New', 'Other', 'X']);
        expect(edited, {'New': 'first', 'Other': 'keep', 'X': 'last'});
        await tester.pump(const Duration(seconds: 11));
      },
    );
  }

  testWidgets('duplicate header draft follows a new mask beside unnamed rows', (
    tester,
  ) async {
    final bloc = await duplicateHeaders(tester);
    await tester.enterText(headerKey(1), '');
    await tester.pump();
    await tester.enterText(headerValue(4), 'trailing');
    await tester.pump();
    await tester.tap(find.text('Bulk edit'));
    await tester.pumpAndSettle();
    expect(controller(tester, bulkHeaders).text, 'X: last');
    await tester.enterText(bulkHeaders, '//X: last');
    await tester.pump();
    await tester.tap(find.text('Edit as rows'));
    await tester.pumpAndSettle();
    expect(bloc.state.activeTab!.config.disabledHeaderKeys, {'X'});
    for (final i in [0, 2, 3]) {
      expect(controller(tester, headerValue(i)).text, display[i].$2);
      expect(
        tester
            .widget<Checkbox>(find.byKey(ValueKey('header_enabled_$i')))
            .value,
        isFalse,
      );
    }
    expect(controller(tester, headerValue(1)).text, 'keep');
    expect(controller(tester, headerValue(4)).text, 'trailing');
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
    'duplicate header draft does not revive after a replacement in Bulk',
    (tester) async {
      final bloc = await duplicateHeaders(tester);
      await tester.enterText(headerKey(1), '');
      await tester.pump();
      await tester.tap(find.text('Bulk edit'));
      await tester.pumpAndSettle();
      final original = bloc.state.activeTab!;
      bloc.add(
        UpdateTab(
          original.copyWith(
            config: original.config.copyWith(headers: const {'X': 'different'}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller(tester, bulkHeaders).text, 'X: different');
      bloc.add(UpdateTab(original));
      await tester.pumpAndSettle();
      expect(controller(tester, bulkHeaders).text, 'X: last');
      await tester.tap(find.text('Edit as rows'));
      await tester.pumpAndSettle();
      expect(controller(tester, headerValue(0)).text, 'last');
      expect(controller(tester, headerKey(1)).text, isEmpty);
      expect(controller(tester, headerValue(1)).text, 'keep');
      expect(headerKey(3), findsNothing);
      await tester.pump(const Duration(seconds: 11));
    },
  );

  for (final reorder in [false, true]) {
    testWidgets(
      'duplicate header draft yields to ${reorder ? 'reorder' : 'edits'}',
      (tester) async {
        final bloc = await duplicateHeaders(tester);
        await tester.tap(find.text('Bulk edit'));
        await tester.pumpAndSettle();
        await tester.enterText(
          bulkHeaders,
          reorder ? 'Other: keep\nX: last' : 'X: updated\nOther: keep',
        );
        await tester.pump();
        await tester.tap(find.text('Edit as rows'));
        await tester.pumpAndSettle();
        final live = bloc.state.activeTab!.config.headers;
        expect(live.keys, reorder ? ['Other', 'X'] : ['X', 'Other']);
        expect(
          controller(tester, headerValue(reorder ? 1 : 0)).text,
          reorder ? 'last' : 'updated',
        );
        expect(controller(tester, headerKey(2)).text, isEmpty);
        expect(headerKey(3), findsNothing);
        await tester.pump(const Duration(seconds: 11));
      },
    );
  }

  testWidgets('Bulk draft alone leaves the original query spelling intact', (
    tester,
  ) async {
    final bloc = await mount(tester, header: false);
    final tab = bloc.state.activeTab!;
    const url =
        'https://example.invalid/?flag&&tag=a+b&encoded=%2f&space=%20x%20#anchor';
    bloc.add(UpdateTab(tab.copyWith(config: tab.config.copyWith(url: url))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bulk edit'));
    await tester.pumpAndSettle();
    final bulk = find.byKey(const ValueKey('param_bulk'));
    final raw = '${controller(tester, bulk).text}\n: local';
    await tester.enterText(bulk, raw);
    await tester.pump();
    expect(bloc.state.activeTab!.config.url, url);
    bloc.add(const AddPanel());
    await tester.pumpAndSettle();
    bloc.add(const ActivateTab('t'));
    await tester.pumpAndSettle();
    expect(controller(tester, bulk).text, raw);
    expect(bloc.state.activeTab!.config.url, url);
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('a pending change wins over a nameless Bulk line', (
    tester,
  ) async {
    final bloc = await mount(tester, header: true);
    final tab = bloc.state.activeTab!;
    await tester.tap(find.text('Bulk edit'));
    await tester.pumpAndSettle();
    final bulk = find.byKey(const ValueKey('header_bulk'));
    await tester.showKeyboard(bulk);
    bloc.add(
      UpdateTab(
        tab.copyWith(config: tab.config.copyWith(headers: {'Next': 'live'})),
      ),
    );
    tester.testTextInput.enterText(': still typing');
    await tester.pump();
    expect(bloc.state.activeTab!.config.headers, {'Next': 'live'});
    expect(controller(tester, bulk).text, 'Next: live\n: still typing');
    await tester.pump(const Duration(seconds: 11));
  });

  for (final header in [true, false]) {
    final section = header ? 'header' : 'param';
    for (final action in [
      'duplicate',
      'toggle',
      'move',
      'delete',
      'delete next',
    ]) {
      testWidgets(
        'restored imported unnamed $section → $action uses the real slot',
        (tester) async {
          final bloc = await mount(tester, header: header);
          final tab = bloc.state.activeTab!;
          final source = tab.config.copyWith(
            url: 'https://example.invalid/?Next=live&Tail=tail',
            headers: {'': 'imported', 'Next': 'live', 'Tail': 'tail'},
            disabledParams: [
              const ParkedParamEntity(key: '', value: 'imported', rowIndex: 0),
            ],
          );
          bloc.add(UpdateTab(tab.copyWith(config: source)));
          await tester.pumpAndSettle();
          bloc.add(const AddPanel());
          await tester.pumpAndSettle();
          bloc.add(const ActivateTab('t'));
          await tester.pumpAndSettle();

          List<String> visible() => [
            for (var i = 0; i < 5; i++)
              if (find
                  .byKey(ValueKey('${section}_val_$i'))
                  .evaluate()
                  .isNotEmpty)
                controller(
                  tester,
                  find.byKey(ValueKey('${section}_val_$i')),
                ).text,
          ];
          expect(visible(), ['imported', 'live', 'tail', '']);
          if (action == 'duplicate') {
            await tester.tap(find.byIcon(Icons.content_copy).at(1));
          } else if (action == 'toggle') {
            await tester.tap(find.byKey(ValueKey('${section}_enabled_1')));
          } else if (action == 'move') {
            tester
                .widget<ReorderableListView>(find.byType(ReorderableListView))
                .onReorderItem!(1, 2);
          } else {
            final index = action == 'delete' ? 0 : 1;
            await tester.tap(find.byIcon(Icons.delete_outline).at(index));
          }
          await tester.pumpAndSettle();
          final config = bloc.state.activeTab!.config;
          final expected = switch (action) {
            'duplicate' => ['imported', 'live', 'live', 'tail'],
            'toggle' => ['imported', 'live', 'tail'],
            'move' => ['imported', 'tail', 'live'],
            'delete' => ['live', 'tail'],
            _ => ['imported', 'tail'],
          };
          expect(
            header
                ? config.headers.values.toList()
                : [
                    for (final row in config.disabledParams) row.value,
                    for (final row in config.params) row.value,
                  ],
            expected,
          );
          expect(visible(), [...expected, '']);
          if (action == 'toggle') {
            if (header) {
              expect(config.disabledHeaderKeys, {'Next'});
            } else {
              expect(config.disabledParams.map((p) => p.key), ['', 'Next']);
            }
          }
          if (action.startsWith('delete')) {
            await tester.tap(find.text('UNDO'));
            await tester.pumpAndSettle();
            expect(bloc.state.activeTab!.config, source);
            expect(visible(), ['imported', 'live', 'tail', '']);
          }
          await tester.pump(const Duration(seconds: 11));
        },
      );
    }
  }

  testWidgets('an imported empty header name is not a second local row', (
    tester,
  ) async {
    final bloc = await mount(tester, header: true);
    final tab = bloc.state.activeTab!;
    final source = tab.config.copyWith(
      headers: {'': 'imported', 'Next': 'live'},
    );
    bloc.add(UpdateTab(tab.copyWith(config: source)));
    await tester.pumpAndSettle();
    bloc.add(const AddPanel());
    await tester.pumpAndSettle();
    bloc.add(const ActivateTab('t'));
    await tester.pumpAndSettle();
    expect(
      controller(tester, find.byKey(const ValueKey('header_val_0'))).text,
      'imported',
    );
    expect(
      controller(tester, find.byKey(const ValueKey('header_val_1'))).text,
      'live',
    );
    expect(bloc.state.activeTab!.config, source);
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('clearing a renamed imported header makes it local again', (
    tester,
  ) async {
    final bloc = await mount(tester, header: true);
    final tab = bloc.state.activeTab!;
    final source = tab.config.copyWith(headers: {'': 'draft', 'Next': 'live'});
    bloc.add(UpdateTab(tab.copyWith(config: source)));
    await tester.pumpAndSettle();
    await tester.enterText(headerKey(0), 'Name');
    await tester.pump();
    await tester.enterText(headerKey(0), '');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.content_copy).at(1));
    await tester.pumpAndSettle();
    final current = bloc.state.activeTab!.config;
    expect(current.headers, {'Next': 'live', 'Next-copy': 'live'});
    expect(controller(tester, headerValue(0)).text, 'draft');
    await tester.tap(find.byIcon(Icons.delete_outline).first);
    await tester.pumpAndSettle();
    expect(bloc.state.activeTab!.config, current);
    expect(controller(tester, headerValue(0)).text, 'live');
    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();
    expect(controller(tester, headerValue(0)).text, 'draft');
    expect(bloc.state.activeTab!.config, current);
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('long unnamed values follow the open tab through a move only', (
    tester,
  ) async {
    final bloc = await mount(tester, header: true);
    final original = bloc.state.activeTab!;
    final data = {
      for (var i = 0; i < 96; i++) 'field-$i': 'synthetic-value-' * 32,
    };
    final populated = original.copyWith(
      config: original.config.copyWith(headers: data),
    );
    bloc.add(UpdateTab(populated));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('header_val_0'));
    await tester.enterText(find.byKey(const ValueKey('header_key_0')), '');
    await tester.pump();
    final text = '{{local}}-${'v' * 8192}';
    await tester.enterText(field, text);
    await tester.pump();
    final saved = bloc.state.activeTab!.config;
    expect(saved.headers.keys, data.keys.skip(1));
    expect(saved.headers.containsValue(text), isFalse);
    bloc.add(AddTab(config: saved));
    await tester.pumpAndSettle();
    expect(controller(tester, field).text, data['field-1']);
    final second = bloc.state.activeTab!.tabId;
    bloc
      ..add(const ReorderTabs(0, 1))
      ..add(const MoveTabToNewPanel('t'));
    await tester.pumpAndSettle();
    expect(bloc.state.activeTab!.tabId, second);
    expect(controller(tester, field).text, data['field-1']);
    bloc.add(const ActivateTab('t'));
    await tester.pumpAndSettle();
    expect(controller(tester, field).text, text);
    expect(bloc.state.activeTab!.config, saved);
    bloc.add(const SetActivePanel('p1'));
    await tester.pumpAndSettle();
    bloc
      ..add(
        UpdateTab(
          bloc.state
              .findTab('t')!
              .copyWith(config: saved.withId('other-request')),
        ),
      )
      ..add(const ActivateTab('t'));
    await tester.pumpAndSettle();
    expect(controller(tester, field).text, data['field-1']);
    expect(bloc.state.activeTab!.config.id, 'other-request');
    expect(bloc.state.saveFailed, isFalse);
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('Bulk restores only against the same live header mask', (
    tester,
  ) async {
    final bloc = await mount(tester, header: true);
    final field = find.byKey(const ValueKey('header_bulk'));
    await tester.tap(find.text('Bulk edit'));
    await tester.pumpAndSettle();
    final raw = 'First: one\n: ${'v' * 8192}\nNext: two';
    await tester.enterText(field, raw);
    await tester.pump();
    final tab = bloc.state.activeTab!;
    expect(tab.config.headers, {'First': 'one', 'Next': 'two'});
    bloc.add(const AddPanel());
    await tester.pumpAndSettle();
    bloc
      ..add(
        UpdateTab(
          tab.copyWith(
            config: tab.config.copyWith(disabledHeaderKeys: {'Next'}),
          ),
        ),
      )
      ..add(const ActivateTab('t'));
    await tester.pumpAndSettle();
    expect(controller(tester, field).text, 'First: one\n//Next: two');
    expect(bloc.state.activeTab!.config.disabledHeaderKeys, {'Next'});
    await tester.pump(const Duration(seconds: 11));
  });

  for (final header in [false, true]) {
    final prefix = header ? 'header' : 'param';
    final field = find.byKey(ValueKey('${prefix}_val_0'));
    final bulk = find.byKey(ValueKey('${prefix}_bulk'));

    testWidgets(
      '$prefix keeps interior and trailing drafts separate from Bulk',
      (tester) async {
        final bloc = await mount(tester, header: header);
        Finder key(int i) => find.byKey(ValueKey('${prefix}_key_$i'));
        Finder value(int i) => find.byKey(ValueKey('${prefix}_val_$i'));
        await tester.enterText(key(0), 'first');
        await tester.pump();
        await tester.enterText(value(0), 'local');
        await tester.pump();
        await tester.enterText(key(1), 'next');
        await tester.pump();
        await tester.enterText(value(1), 'original');
        await tester.pump();
        await tester.enterText(key(0), '');
        await tester.pump();
        await tester.enterText(value(2), 'last');
        await tester.pump();
        final before = bloc.state.activeTab!.config;
        expect(
          before.url,
          header
              ? 'https://example.invalid/'
              : 'https://example.invalid/?next=original',
        );
        expect(
          before.headers,
          header ? {'next': 'original'} : const <String, String>{},
        );
        await tester.tap(find.text('Bulk edit'));
        await tester.pumpAndSettle();
        expect(controller(tester, bulk).text, 'next: original');
        const raw = 'next: original\n//\n: local bulk';
        await tester.enterText(bulk, raw);
        await tester.pump();
        await tester.tap(find.text('Edit as rows'));
        await tester.pumpAndSettle();
        expect(controller(tester, value(0)).text, 'local');
        expect(controller(tester, value(1)).text, 'original');
        expect(controller(tester, value(2)).text, 'last');
        expect(value(3), findsNothing);
        expect(bloc.state.activeTab!.config, before);
        await tester.tap(find.text('Bulk edit'));
        await tester.pumpAndSettle();
        expect(controller(tester, bulk).text, raw);
        await tester.tap(find.text('Edit as rows'));
        await tester.pumpAndSettle();
        await tester.enterText(key(0), 'named');
        await tester.pump();
        await tester.tap(find.text('Bulk edit'));
        await tester.pumpAndSettle();
        expect(controller(tester, bulk).text, 'named: local\nnext: original');
        expect(
          bloc.state.activeTab!.config.headers.containsValue('last'),
          isFalse,
        );
        expect(bloc.state.activeTab!.config.url, isNot(contains('last')));
        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets('$prefix Bulk can revert a queued edit before the next frame', (
      tester,
    ) async {
      final bloc = await mount(tester, header: header);
      final original = bloc.state.activeTab!.config;
      await tester.tap(find.text('Bulk edit'));
      await tester.pumpAndSettle();
      await tester.showKeyboard(bulk);
      tester.testTextInput
        ..enterText('Temporary: value')
        ..enterText(': unfinished');
      await tester.pumpAndSettle();
      expect(bloc.state.activeTab!.config, original);
      expect(bloc.state.activeTab!.requestRevision, 2);
      expect(controller(tester, bulk).text, ': unfinished');
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('$prefix first save keeps unfinished input local', (
      tester,
    ) async {
      final bloc = await mount(tester, header: header);
      final original = bloc.state.activeTab!.config;
      await tester.enterText(field, 'my unfinished value');
      await tester.pump();
      final value = controller(tester, field)
        ..selection = const TextSelection(baseOffset: 5, extentOffset: 1);
      final selected = value.value;
      await tester.tap(find.text('Bulk edit'));
      await tester.pumpAndSettle();
      await tester.enterText(bulk, ': also local');
      await tester.pump();
      expect(bloc.state.activeTab!.config, original);

      Future<HttpRequestConfigEntity?> link(String? previous, String id) async {
        final receipt = Completer<HttpRequestConfigEntity?>();
        bloc.add(
          PrepareTabSave(
            tabId: 't',
            previousNodeId: previous,
            newLink: (nodeId: id, name: id),
            ready: receipt,
          ),
        );
        await tester.pumpAndSettle();
        return await receipt.future;
      }

      expect(await link(null, 'first'), original);
      expect(bloc.state.activeTab!.collectionNodeId, 'first');
      expect(bulk, findsOneWidget);
      expect(controller(tester, bulk).text, ': also local');
      await tester.tap(find.text('Edit as rows'));
      await tester.pumpAndSettle();
      expect(controller(tester, field).value, selected);
      expect(bloc.state.activeTab!.config, original);

      // A separate copy gets a new request id and a clean editor.
      final copied = await link('first', 'copy');
      expect(copied!.id, isNot(original.id));
      expect(controller(tester, field).text, isEmpty);
      await tester.tap(find.text('Bulk edit'));
      await tester.pumpAndSettle();
      expect(controller(tester, bulk).text, isEmpty);
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('$prefix retains unnamed input across panels', (tester) async {
      final bloc = await mount(tester, header: header);
      final original = bloc.state.activeTab!.config;
      await tester.enterText(field, 'local draft');
      await tester.pump();
      final input = controller(tester, field)
        ..selection = const TextSelection(baseOffset: 7, extentOffset: 1);
      final saved = input.value;
      bloc.add(const AddPanel(name: 'Other'));
      await tester.pumpAndSettle();
      expect(bloc.state.activePanelId, isNot('p1'));
      bloc.add(
        const AddTab(
          config: HttpRequestConfigEntity(id: 'other', headers: {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller(tester, field).text, isEmpty);
      expect(bloc.state.findTab('t')!.config, original);
      bloc.add(const SetActivePanel('p1'));
      await tester.pumpAndSettle();
      expect(controller(tester, field), isNot(same(input)));
      expect(controller(tester, field).value, saved);
      expect(bloc.state.activeTab!.config, original);
      // Close and reopen before the next frame. Even an identical config
      // with the same tab id starts a separate editing session.
      bloc
        ..add(const RemoveTab('t'))
        ..add(const ReopenClosedTab());
      await tester.pumpAndSettle();
      expect(bloc.state.activeTab!.tabId, 't');
      expect(controller(tester, field).text, isEmpty);
    });

    testWidgets('$prefix retains bulk draft after LRU eviction', (
      tester,
    ) async {
      final bloc = await mount(tester, header: header);
      final original = bloc.state.activeTab!.config;
      await tester.tap(find.text('Bulk edit'));
      await tester.pumpAndSettle();
      await tester.enterText(bulk, '//\n: draft');
      await tester.pump();
      final input = controller(tester, bulk)
        ..selection = const TextSelection(baseOffset: 7, extentOffset: 1);
      final saved = input.value;
      for (var i = 0; i < kMaxLiveTabViews; i++) {
        bloc.add(AddTab(config: HttpRequestConfigEntity(id: 'other-$i')));
        await tester.pumpAndSettle();
      }
      expect(
        find.byKey(ValueKey('${prefix}_bulk'), skipOffstage: false),
        findsNothing,
      );
      expect(bloc.state.findTab('t')!.config, original);
      bloc.add(const ActivateTab('t'));
      await tester.pumpAndSettle();
      expect(bulk, findsOneWidget);
      expect(controller(tester, bulk).value, saved);
      expect(bloc.state.activeTab!.config, original);
    });
  }
}
