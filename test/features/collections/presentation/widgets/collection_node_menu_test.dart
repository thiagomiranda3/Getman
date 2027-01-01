// Widget tests for CollectionNodeMenu (the row's trailing "⋮" menu) and the
// shared right-click entry point showCollectionNodeMenuAt: which entries show
// for folders vs requests, and that each selection routes to the right
// CollectionsBloc event / dialog / snackbar (favorite, rename, describe,
// variables, add subfolder, export, export docs, delete with UNDO).

import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_node_menu.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../support/test_file_picker.dart';

class MockCollectionsRepository extends Mock implements CollectionsRepository;

class MockEnvironmentsBloc
    extends MockBloc<EnvironmentsEvent, EnvironmentsState>
    implements EnvironmentsBloc;

class MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc;

/// Records added events instead of processing them — rename tests assert the
/// exact UpdateTab events `renameOpenTabsForNode` dispatches.
class _RecordingTabsBloc extends Bloc<TabsEvent, TabsState>
    implements TabsBloc {
  new(super._state);

  final added = <TabsEvent>[];

  @override
  void add(TabsEvent event) => added.add(event);

  @override
  bool get canReopenClosedTab => false;

  @override
  Future<void> flushPendingSaves() async {}
}

const _folderNode = CollectionNodeEntity(id: 'f1', name: 'My Folder');

const _favoriteFolderNode = CollectionNodeEntity(
  id: 'f2',
  name: 'Starred',
  isFavorite: true,
);

const _requestNode = CollectionNodeEntity(
  id: 'r1',
  name: 'My Request',
  isFolder: false,
  config: HttpRequestConfigEntity(id: 'r1', url: 'https://example.com'),
);

void main() {
  installTestFilePicker();
  late MockCollectionsRepository repo;

  setUpAll(() {
    registerFallbackValue(<CollectionNodeEntity>[]);
  });

  setUp(() {
    repo = MockCollectionsRepository();
    when(() => repo.getCollections()).thenAnswer((_) async => const []);
    when(() => repo.saveCollections(any())).thenAnswer((_) async {});
  });

  CollectionsBloc buildBloc() => CollectionsBloc(
    getCollectionsUseCase: GetCollectionsUseCase(repo),
    saveCollectionsUseCase: SaveCollectionsUseCase(repo),
    saveDebounce: const Duration(milliseconds: 5),
  );

  /// Hosts [child] under all the blocs the menu actions may reach
  /// (CollectionsBloc for events, Environments/Settings for the API-docs
  /// export dialog, TabsBloc for the rename open-tab refresh).
  Widget host(CollectionsBloc bloc, Widget child, {TabsBloc? tabs}) {
    final tabsBloc = tabs ?? _RecordingTabsBloc(const TabsState());
    if (tabs == null) addTearDown(tabsBloc.close);
    final environments = MockEnvironmentsBloc();
    whenListen(
      environments,
      const Stream<EnvironmentsState>.empty(),
      initialState: const EnvironmentsState(),
    );
    final settings = MockSettingsBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: const SettingsState(settings: SettingsEntity()),
    );
    return MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider<CollectionsBloc>.value(value: bloc),
            BlocProvider<EnvironmentsBloc>.value(value: environments),
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
          ],
          child: child,
        ),
      ),
    );
  }

  /// Pumps the trailing "⋮" menu button for [node] and opens the menu.
  Future<CollectionsBloc> openMenu(
    WidgetTester tester,
    CollectionNodeEntity node, {
    List<CollectionNodeEntity>? seedTree,
    TabsBloc? tabs,
  }) async {
    final bloc = buildBloc();
    if (seedTree != null) {
      bloc.add(ReplaceCollections(seedTree));
      await bloc.stream.first;
    }
    await tester.pumpWidget(
      host(bloc, CollectionNodeMenu(node: node), tabs: tabs),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ValueKey('node_menu_${node.id}')));
    await tester.pumpAndSettle();
    return bloc;
  }

  for (final action in [
    'RENAME',
    'ADD SUBFOLDER',
    'EDIT DESCRIPTION',
    'Shared tags (Git)',
    'Tags',
  ]) {
    testWidgets(
      'workspace switch keeps a pending $action out of the new tree',
      (tester) async {
        final bloc = await openMenu(
          tester,
          _folderNode,
          seedTree: [_folderNode],
        );
        addTearDown(bloc.close);
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        final field = find.byKey(const ValueKey('name_prompt_field'));
        await tester.enterText(field, 'Pending');
        await tester.pump();
        // Two branches can contain exactly the same folder.
        final opening = bloc.state.workspaceOpening;
        bloc.add(const ReplaceCollections([_folderNode]));
        await tester.pumpAndSettle();
        expect(identical(bloc.state.workspaceOpening, opening), isFalse);
        await tester.tap(find.text(action == 'ADD SUBFOLDER' ? 'ADD' : 'SAVE'));
        await tester.pumpAndSettle();
        expect(bloc.state.collections, [_folderNode]);
        expect(bloc.state.library.tags, isEmpty);
        expect(field.hitTestable(), findsOneWidget);
        expect(tester.widget<TextField>(field).controller!.text, 'Pending');
        expect(find.textContaining('wasn’t saved'), findsOneWidget);
      },
    );
  }

  testWidgets('a removed parent never creates a stray folder at the root', (
    tester,
  ) async {
    final bloc = await openMenu(tester, _folderNode, seedTree: [_folderNode]);
    addTearDown(bloc.close);
    await tester.tap(find.text('ADD SUBFOLDER'));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('name_prompt_field'));
    await tester.enterText(field, 'Nested');
    await tester.pump();
    bloc.add(const DeleteNode('f1'));
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();
    expect(bloc.state.collections, isEmpty);
    expect(field.hitTestable(), findsOneWidget);
    expect(find.textContaining('wasn’t saved'), findsOneWidget);
  });

  group('menu entries', () {
    testWidgets('folder menu shows all folder entries', (tester) async {
      final bloc = await openMenu(tester, _folderNode);
      addTearDown(bloc.close);

      expect(find.text('FAVORITE'), findsOneWidget);
      expect(find.text('RENAME'), findsOneWidget);
      expect(find.text('EDIT DESCRIPTION'), findsOneWidget);
      expect(find.text('VARIABLES'), findsOneWidget);
      expect(find.text('ADD SUBFOLDER'), findsOneWidget);
      expect(find.text('EXPORT TO POSTMAN'), findsOneWidget);
      expect(find.text('EXPORT AS API DOCS…'), findsOneWidget);
      expect(find.text('DELETE'), findsOneWidget);
    });

    testWidgets('favorite folder shows UNFAVORITE instead of FAVORITE', (
      tester,
    ) async {
      final bloc = await openMenu(tester, _favoriteFolderNode);
      addTearDown(bloc.close);

      expect(find.text('UNFAVORITE'), findsOneWidget);
      expect(find.text('FAVORITE'), findsNothing);
    });

    testWidgets('request menu hides folder-only entries', (tester) async {
      final bloc = await openMenu(tester, _requestNode);
      addTearDown(bloc.close);

      expect(find.text('FAVORITE'), findsNothing);
      expect(find.text('VARIABLES'), findsNothing);
      expect(find.text('ADD SUBFOLDER'), findsNothing);
      expect(find.text('RENAME'), findsOneWidget);
      expect(find.text('EXPORT TO POSTMAN'), findsOneWidget);
      expect(find.text('DELETE'), findsOneWidget);
    });
  });

  group('actions', () {
    testWidgets('FAVORITE dispatches ToggleFavorite and shows a snackbar', (
      tester,
    ) async {
      final bloc = await openMenu(tester, _folderNode, seedTree: [_folderNode]);
      addTearDown(bloc.close);

      await tester.tap(find.text('FAVORITE'));
      await tester.pumpAndSettle();

      expect(
        CollectionsTreeHelper.findNode(
          bloc.state.collections,
          'f1',
        )!.isFavorite,
        isTrue,
      );
      expect(find.text('Added to favorites'), findsOneWidget);
    });

    testWidgets(
      'UNFAVORITE un-stars the folder and shows the removal snackbar',
      (tester) async {
        final bloc = await openMenu(
          tester,
          _favoriteFolderNode,
          seedTree: [_favoriteFolderNode],
        );
        addTearDown(bloc.close);

        await tester.tap(find.text('UNFAVORITE'));
        await tester.pumpAndSettle();

        expect(
          CollectionsTreeHelper.findNode(
            bloc.state.collections,
            'f2',
          )!.isFavorite,
          isFalse,
        );
        expect(find.text('Removed from favorites'), findsOneWidget);
      },
    );

    testWidgets(
      'RENAME confirm dispatches RenameNode, refreshes the linked open tab '
      'and shows a snackbar',
      (tester) async {
        // An open tab linked to the renamed node snapshots its name — the
        // rename must carry over via renameOpenTabsForNode.
        final tabs = _RecordingTabsBloc(
          const TabsState(
            panels: [
              PanelEntity(
                id: 'p1',
                name: 'Panel 1',
                tabs: [
                  HttpRequestTabEntity(
                    tabId: 't1',
                    config: HttpRequestConfigEntity(id: 't1'),
                    collectionNodeId: 'f1',
                    collectionName: 'My Folder',
                  ),
                ],
                activeTabId: 't1',
              ),
            ],
            activePanelId: 'p1',
          ),
        );
        addTearDown(tabs.close);
        final bloc = await openMenu(
          tester,
          _folderNode,
          seedTree: [_folderNode],
          tabs: tabs,
        );
        addTearDown(bloc.close);

        await tester.tap(find.text('RENAME'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('name_prompt_field')),
          'Renamed Folder',
        );
        await tester.tap(find.text('SAVE'));
        await tester.pumpAndSettle();

        expect(
          CollectionsTreeHelper.findNode(bloc.state.collections, 'f1')!.name,
          'Renamed Folder',
        );
        final update = tabs.added.whereType<UpdateTab>().single;
        expect(update.tab.tabId, 't1');
        expect(update.tab.collectionName, 'Renamed Folder');
        expect(find.text('Renamed to "Renamed Folder"'), findsOneWidget);
      },
    );

    testWidgets(
      'EDIT DESCRIPTION confirm dispatches UpdateNodeDescription (trimmed) '
      'and shows a snackbar',
      (tester) async {
        final bloc = await openMenu(
          tester,
          _requestNode,
          seedTree: [_requestNode],
        );
        addTearDown(bloc.close);

        await tester.tap(find.text('EDIT DESCRIPTION'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('name_prompt_field')),
          '  calls the auth endpoint  ',
        );
        await tester.tap(find.text('SAVE'));
        await tester.pumpAndSettle();

        expect(
          CollectionsTreeHelper.findNode(
            bloc.state.collections,
            'r1',
          )!.description,
          'calls the auth endpoint',
        );
        expect(find.text('Description updated'), findsOneWidget);
      },
    );

    testWidgets('Folder defaults let a nested folder opt out of parent auth', (
      tester,
    ) async {
      final bloc = await openMenu(tester, _folderNode, seedTree: [_folderNode]);
      addTearDown(bloc.close);
      await tester.tap(find.text('FOLDER DEFAULTS'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auth_type_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('NO AUTH').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      expect(bloc.state.collections.single.folderDefaults.auth, {
        'type': 'noauth',
      });
    });

    testWidgets('VARIABLES opens the collection variables dialog', (
      tester,
    ) async {
      final bloc = await openMenu(tester, _folderNode, seedTree: [_folderNode]);
      addTearDown(bloc.close);

      await tester.tap(find.text('VARIABLES'));
      await tester.pumpAndSettle();

      expect(find.textContaining('VARIABLES — My Folder'), findsOneWidget);
    });

    testWidgets(
      'ADD SUBFOLDER confirm dispatches AddFolder under the node and shows '
      'a snackbar',
      (tester) async {
        final bloc = await openMenu(
          tester,
          _folderNode,
          seedTree: [_folderNode],
        );
        addTearDown(bloc.close);

        await tester.tap(find.text('ADD SUBFOLDER'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('name_prompt_field')),
          'Nested',
        );
        // The confirm button starts disabled (empty field) and re-enables via
        // a ValueListenableBuilder — pump a frame so the tap lands on the
        // enabled button.
        await tester.pump();
        await tester.tap(find.text('ADD'));
        await tester.pumpAndSettle();

        final parent = CollectionsTreeHelper.findNode(
          bloc.state.collections,
          'f1',
        )!;
        expect(
          parent.children.where((n) => n.name == 'Nested' && n.isFolder),
          hasLength(1),
        );
        expect(find.text('Folder "Nested" created'), findsOneWidget);
      },
    );

    testWidgets('EXPORT AS API DOCS… opens the export dialog', (tester) async {
      final bloc = await openMenu(tester, _folderNode, seedTree: [_folderNode]);
      addTearDown(bloc.close);

      await tester.tap(find.text('EXPORT AS API DOCS…'));
      await tester.pumpAndSettle();

      expect(find.text('EXPORT AS API DOCS'), findsOneWidget);
      expect(find.text('OpenAPI 3.0.3 (JSON)'), findsOneWidget);
    });

    testWidgets('cancelling credential review leaves the request intact', (
      tester,
    ) async {
      final leaf = _requestNode.copyWith(
        config: _requestNode.config!.copyWith(
          url: 'https://host.test/?api_key=dummy-one&api_key=dummy-two',
        ),
      );
      final folder = _folderNode.copyWith(children: [leaf]);
      final bloc = await openMenu(tester, folder, seedTree: [folder]);
      addTearDown(bloc.close);
      clearInteractions(repo);
      await tester.tap(find.text('EXPORT TO POSTMAN'));
      await tester.pumpAndSettle();
      expect(find.text('Review credentials'), findsOneWidget);
      expect(find.textContaining('query[1].api_key'), findsOneWidget);
      expect(find.textContaining('query[2].api_key'), findsOneWidget);
      expect(find.textContaining('dummy-'), findsNothing);
      await tester.tap(find.text('CANCEL'));
      await tester.pumpAndSettle();
      expect(bloc.state.collections, [folder]);
      verifyNever(() => repo.saveCollections(any()));
    });

    testWidgets('shared tag edits leave private tags alone', (tester) async {
      final bloc = await openMenu(tester, _folderNode, seedTree: [_folderNode]);
      addTearDown(bloc.close);
      bloc.add(const SetNodeTags('f1', {'private'}));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Shared tags (Git)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('private'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('name_prompt_field')),
        'Team, API, Team',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      expect(bloc.state.collections.single.sharedTags, {'team', 'api'});
      expect(bloc.state.library.tags['f1'], {'private'});
    });

    testWidgets(
      'EXPORT TO POSTMAN confirms a browser download or a native file',
      (tester) async {
        const fileName = 'my_folder.postman_collection.json';
        String? savePath;
        if (!kIsWeb) {
          final dir = Directory.systemTemp.createTempSync('getman_menu_export');
          addTearDown(() => dir.deleteSync(recursive: true));
          savePath = '${dir.path}/$fileName';
        }
        final saves = <Map<Object?, Object?>>[];
        const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            if (call.method != 'save') return null;
            saves.add(call.arguments as Map<Object?, Object?>);
            // A browser download has no local path.
            return savePath;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );

        final bloc = await openMenu(
          tester,
          _folderNode,
          seedTree: [_folderNode],
        );
        addTearDown(bloc.close);

        await tester.tap(find.text('EXPORT TO POSTMAN'));
        await tester.pumpAndSettle();
        // The export's real file write completes over several event-loop
        // turns interleaved with fake-async microtask flushes — alternate
        // (bounded) until the feedback snackbar lands.
        for (
          var i = 0;
          i < 20 && find.byType(SnackBar).evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final saved = saves.single;
        expect(saved['fileName'], fileName);
        final text = utf8.decode(saved['bytes']! as List<int>);
        final collection = jsonDecode(text) as Map<String, Object?>;
        expect(collection['info'], containsPair('name', 'My Folder'));
        if (kIsWeb) {
          expect(find.text(english.fileDownloadRequested), findsOneWidget);
          expect(find.textContaining('Exported to'), findsNothing);
          return;
        }
        expect(find.textContaining('Exported to'), findsOneWidget);
        expect(File(savePath!).readAsStringSync(), text);
      },
    );

    testWidgets(
      'DELETE on a request removes it instantly and UNDO restores it',
      (tester) async {
        final bloc = await openMenu(
          tester,
          _requestNode,
          seedTree: [_requestNode],
        );
        addTearDown(bloc.close);

        await tester.tap(find.text('DELETE'));
        await tester.pumpAndSettle();

        // Instant delete: no confirm dialog for a single request.
        expect(find.text('Delete folder?'), findsNothing);
        expect(
          CollectionsTreeHelper.findNode(bloc.state.collections, 'r1'),
          isNull,
        );
        expect(find.text('Deleted "My Request"'), findsOneWidget);

        await tester.tap(find.text('UNDO'));
        await tester.pumpAndSettle();
        expect(
          CollectionsTreeHelper.findNode(bloc.state.collections, 'r1'),
          _requestNode,
        );
      },
    );

    testWidgets('DELETE on a folder confirms first, then deletes with UNDO', (
      tester,
    ) async {
      final bloc = await openMenu(tester, _folderNode, seedTree: [_folderNode]);
      addTearDown(bloc.close);

      await tester.tap(find.text('DELETE'));
      await tester.pumpAndSettle();

      expect(find.text('Delete folder?'), findsOneWidget);
      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'f1'),
        isNotNull,
        reason: 'nothing is deleted before the confirm',
      );

      await tester.tap(find.widgetWithText(TextButton, 'DELETE'));
      await tester.pumpAndSettle();

      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'f1'),
        isNull,
      );
      expect(find.text('UNDO'), findsOneWidget);
    });

    testWidgets(
      'A10: folder mutated while the confirm dialog is up — UNDO restores '
      'the delete-time snapshot, keeping the interim mutation',
      (tester) async {
        final bloc = await openMenu(
          tester,
          _folderNode,
          seedTree: [_folderNode],
        );
        addTearDown(bloc.close);

        await tester.tap(find.text('DELETE'));
        await tester.pumpAndSettle();
        expect(find.text('Delete folder?'), findsOneWidget);

        // A request lands inside the same workspace while confirming.
        // An actual branch reload would retire the old confirmation.
        const interimChild = CollectionNodeEntity(
          id: 'r-new',
          name: 'Added While Confirming',
          isFolder: false,
          config: HttpRequestConfigEntity(
            id: 'r-new',
            url: 'https://interim.dev',
          ),
        );
        bloc.add(
          SaveRequestToCollection(
            interimChild.name,
            interimChild.config!,
            id: interimChild.id,
            parentId: _folderNode.id,
          ),
        );
        await tester.pump();
        expect(
          CollectionsTreeHelper.findNode(bloc.state.collections, 'r-new'),
          isNotNull,
          reason: 'the interim mutation must land before the confirm',
        );

        await tester.tap(find.widgetWithText(TextButton, 'DELETE'));
        await tester.pumpAndSettle();
        expect(
          CollectionsTreeHelper.findNode(bloc.state.collections, 'f1'),
          isNull,
        );

        await tester.tap(find.text('UNDO'));
        await tester.pumpAndSettle();

        final restored = CollectionsTreeHelper.findNode(
          bloc.state.collections,
          'f1',
        );
        expect(restored, isNotNull);
        expect(
          restored!.children,
          contains(interimChild),
          reason:
              'the restore snapshot must be captured at delete time, not at '
              'dialog-open time — a pre-await snapshot silently drops the '
              'interim mutation',
        );
      },
    );

    testWidgets(
      'A10: folder vanished while the confirm dialog is up — confirming is '
      'a no-op with an informational snackbar and no UNDO',
      (tester) async {
        final bloc = await openMenu(
          tester,
          _folderNode,
          seedTree: [_folderNode],
        );
        addTearDown(bloc.close);

        await tester.tap(find.text('DELETE'));
        await tester.pumpAndSettle();
        expect(find.text('Delete folder?'), findsOneWidget);

        // The folder is removed while the dialog is open (e.g. a git pull
        // deleted it upstream).
        bloc.add(const ReplaceCollections([]));
        await tester.pump();

        await tester.tap(find.widgetWithText(TextButton, 'DELETE'));
        await tester.pumpAndSettle();

        expect(find.text('"My Folder" no longer exists'), findsOneWidget);
        expect(find.text('Deleted "My Folder"'), findsNothing);
        expect(find.text('UNDO'), findsNothing);
        expect(bloc.state.collections, isEmpty);
      },
    );
  });

  group('showCollectionNodeMenuAt (right-click entry point)', () {
    testWidgets(
      'opens the same menu at a position and routes the selection to the '
      'shared action handler',
      (tester) async {
        final bloc = buildBloc();
        addTearDown(bloc.close);
        bloc.add(const ReplaceCollections([_folderNode]));
        await bloc.stream.first;

        await tester.pumpWidget(
          host(
            bloc,
            Builder(
              builder: (context) => TextButton(
                onPressed: () => showCollectionNodeMenuAt(
                  context,
                  _folderNode,
                  const Offset(100, 100),
                ),
                child: const Text('OPEN AT'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('OPEN AT'));
        await tester.pumpAndSettle();

        // Same entries as the "⋮" menu.
        expect(find.text('FAVORITE'), findsOneWidget);
        expect(find.text('ADD SUBFOLDER'), findsOneWidget);
        expect(find.text('DELETE'), findsOneWidget);

        // Selecting routes through the shared handler.
        await tester.tap(find.text('FAVORITE'));
        await tester.pumpAndSettle();
        expect(
          CollectionsTreeHelper.findNode(
            bloc.state.collections,
            'f1',
          )!.isFavorite,
          isTrue,
        );
        expect(find.text('Added to favorites'), findsOneWidget);
      },
    );

    testWidgets('dismissing the positioned menu performs no action', (
      tester,
    ) async {
      final bloc = buildBloc();
      addTearDown(bloc.close);
      bloc.add(const ReplaceCollections([_folderNode]));
      await bloc.stream.first;

      await tester.pumpWidget(
        host(
          bloc,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showCollectionNodeMenuAt(
                context,
                _folderNode,
                const Offset(100, 100),
              ),
              child: const Text('OPEN AT'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('OPEN AT'));
      await tester.pumpAndSettle();
      expect(find.text('DELETE'), findsOneWidget);

      // Dismiss by tapping outside the menu.
      await tester.tapAt(const Offset(700, 500));
      await tester.pumpAndSettle();

      expect(find.text('DELETE'), findsNothing);
      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'f1'),
        isNotNull,
        reason: 'dismissing without a selection must not mutate the tree',
      );
    });
  });

  group('renameOpenTabsForNode', () {
    const linkedTab = HttpRequestTabEntity(
      tabId: 't1',
      config: HttpRequestConfigEntity(id: 't1'),
      collectionNodeId: 'n1',
      collectionName: 'old',
    );
    const unlinkedTab = HttpRequestTabEntity(
      tabId: 't2',
      config: HttpRequestConfigEntity(id: 't2'),
    );

    test('dispatches exactly one UpdateTab carrying the new name for the '
        'linked tab and leaves unlinked tabs alone', () {
      final tabs = _RecordingTabsBloc(
        const TabsState(
          panels: [
            PanelEntity(
              id: 'p1',
              name: 'Panel 1',
              tabs: [linkedTab, unlinkedTab],
              activeTabId: 't1',
            ),
          ],
          activePanelId: 'p1',
        ),
      );
      addTearDown(tabs.close);

      renameOpenTabsForNode(tabs, 'n1', 'new');

      final update = tabs.added.single as UpdateTab;
      expect(update.tab.tabId, 't1');
      expect(update.tab.collectionName, 'new');
    });

    test('carries the rename to linked tabs across all panels', () {
      const linkedInOtherPanel = HttpRequestTabEntity(
        tabId: 't3',
        config: HttpRequestConfigEntity(id: 't3'),
        collectionNodeId: 'n1',
        collectionName: 'old',
      );
      final tabs = _RecordingTabsBloc(
        const TabsState(
          panels: [
            PanelEntity(
              id: 'p1',
              name: 'Panel 1',
              tabs: [linkedTab, unlinkedTab],
              activeTabId: 't1',
            ),
            PanelEntity(
              id: 'p2',
              name: 'Panel 2',
              tabs: [linkedInOtherPanel],
              activeTabId: 't3',
            ),
          ],
          activePanelId: 'p1',
        ),
      );
      addTearDown(tabs.close);

      renameOpenTabsForNode(tabs, 'n1', 'new');

      final updates = tabs.added.whereType<UpdateTab>().toList();
      expect(updates.map((e) => e.tab.tabId).toList(), ['t1', 't3']);
      expect(updates.every((e) => e.tab.collectionName == 'new'), isTrue);
    });
  });
}
