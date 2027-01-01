// Widget tests for NodeActionSheet: the phone action-sheet for collection
// nodes. Opens via NodeActionSheet.show(), exercises each action row, and
// verifies the right CollectionsBloc event is dispatched (or that the right
// dialog appears).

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
import 'package:getman/features/collections/presentation/widgets/node_action_sheet.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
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

class MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

const _folderNode = CollectionNodeEntity(id: 'f1', name: 'My Folder');

const _leafNode = CollectionNodeEntity(
  id: 'r1',
  name: 'My Request',
  isFolder: false,
  config: HttpRequestConfigEntity(id: 'r1', url: 'https://example.com'),
);

/// Opens the NodeActionSheet for [node] inside a full MaterialApp + Scaffold.
/// Returns the bloc so callers can verify events.
Future<CollectionsBloc> openSheet(
  WidgetTester tester,
  CollectionNodeEntity node, {
  required MockCollectionsRepository repo,
  Size viewport = const Size(1400, 2000),
  Locale? locale,
  List<CollectionNodeEntity>? initialTree,
}) async {
  // The default viewport is desktop width (>900 px) so isDialogFullscreen
  // returns false (dialogs use showDialog, not full-screen page routes).
  // Height of 2000px so the modal sheet has room for all folder actions.
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1.0;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewPadding);

  final bloc = CollectionsBloc(
    getCollectionsUseCase: GetCollectionsUseCase(repo),
    saveCollectionsUseCase: SaveCollectionsUseCase(repo),
    saveDebounce: const Duration(milliseconds: 5),
  );

  if (initialTree != null) {
    bloc.add(ReplaceCollections(initialTree));
    await bloc.stream.first;
  }

  // Environments/Settings sit ABOVE the MaterialApp (as in main.dart) so
  // dialogs opened from the sheet's route (EXPORT AS API DOCS…) can reach
  // them through the Navigator.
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
  // The RENAME action carries the new name to open linked tabs
  // (renameOpenTabsForNode reads TabsBloc), so the sheet's route needs it in
  // scope — above the MaterialApp like the other blocs, mirroring main.dart.
  final tabs = MockTabsBloc();
  whenListen(
    tabs,
    const Stream<TabsState>.empty(),
    initialState: const TabsState(),
  );

  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<EnvironmentsBloc>.value(value: environments),
        BlocProvider<SettingsBloc>.value(value: settings),
        BlocProvider<TabsBloc>.value(value: tabs),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: BlocProvider.value(
            value: bloc,
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () => NodeActionSheet.show(context, node),
                child: const Text('OPEN'),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('OPEN'));
  // Pump enough frames for the bottom sheet entrance animation to complete.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));

  return bloc;
}

void main() {
  installTestFilePicker();
  late MockCollectionsRepository repo;

  setUpAll(() {
    registerFallbackValue(<CollectionNodeEntity>[]);
  });

  setUp(() {
    repo = MockCollectionsRepository();
    when(() => repo.getCollections()).thenAnswer((_) async => []);
    when(() => repo.saveCollections(any())).thenAnswer((_) async {});
  });

  group('folder node', () {
    testWidgets('renders node name in header', (tester) async {
      final bloc = await openSheet(tester, _folderNode, repo: repo);
      addTearDown(bloc.close);

      expect(find.text('My Folder'), findsOneWidget);
    });

    testWidgets('renders all expected action labels', (tester) async {
      final bloc = await openSheet(tester, _folderNode, repo: repo);
      addTearDown(bloc.close);

      expect(find.text('RENAME'), findsOneWidget);
      expect(find.text('EDIT DESCRIPTION'), findsOneWidget);
      expect(find.text('ADD SUBFOLDER'), findsOneWidget);
      expect(find.text('VARIABLES'), findsOneWidget);
      expect(find.text('MOVE TO...'), findsOneWidget);
      expect(find.text('EXPORT TO POSTMAN'), findsOneWidget);
      expect(find.text('DELETE'), findsOneWidget);
    });

    testWidgets('FAVORITE action is shown for non-favorite folder', (
      tester,
    ) async {
      final bloc = await openSheet(tester, _folderNode, repo: repo);
      addTearDown(bloc.close);

      expect(find.text('FAVORITE'), findsOneWidget);
    });

    testWidgets(
      'tapping FAVORITE dispatches ToggleFavorite and closes the sheet',
      (tester) async {
        final bloc = await openSheet(tester, _folderNode, repo: repo);
        addTearDown(bloc.close);

        // Seed the bloc with the folder node via ReplaceCollections so the
        // ToggleFavorite event can mutate it and we can observe the flip.
        bloc.add(const ReplaceCollections([_folderNode], keepWorkspace: true));
        await tester.pump(const Duration(milliseconds: 50));

        // The node should be non-favorite before the tap.
        final before = bloc.state.collections.firstWhere(
          (n) => n.id == _folderNode.id,
        );
        expect(before.isFavorite, isFalse);

        await tester.tap(find.text('FAVORITE'));
        // Pump multiple frames to complete the sheet dismiss animation and
        // allow the bloc to process the ToggleFavorite event.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));

        // Sheet should be dismissed.
        expect(find.text('FAVORITE'), findsNothing);

        // The ToggleFavorite event must have flipped isFavorite on the node.
        final after = bloc.state.collections.firstWhere(
          (n) => n.id == _folderNode.id,
        );
        expect(after.isFavorite, isTrue);
      },
    );

    testWidgets('tapping RENAME closes the sheet and opens rename dialog', (
      tester,
    ) async {
      final bloc = await openSheet(tester, _folderNode, repo: repo);
      addTearDown(bloc.close);

      await tester.tap(find.text('RENAME'));
      await tester.pump(const Duration(milliseconds: 300));

      // Sheet is dismissed; NamePromptDialog with the RENAME title opens.
      // The text field is the distinguishing element of the dialog.
      expect(find.text('RENAME'), findsWidgets);
      expect(find.byKey(const ValueKey('name_prompt_field')), findsOneWidget);
    });

    testWidgets(
      'tapping ADD SUBFOLDER closes sheet and opens subfolder dialog',
      (tester) async {
        final bloc = await openSheet(tester, _folderNode, repo: repo);
        addTearDown(bloc.close);

        await tester.tap(find.text('ADD SUBFOLDER'));
        await tester.pump(const Duration(milliseconds: 300));

        // The NamePromptDialog with "ADD SUBFOLDER" title opens.
        expect(find.byKey(const ValueKey('name_prompt_field')), findsOneWidget);
      },
    );

    testWidgets('tapping DELETE opens the confirmation dialog', (tester) async {
      final bloc = await openSheet(tester, _folderNode, repo: repo);
      addTearDown(bloc.close);

      await tester.tap(find.text('DELETE'));
      await tester.pump(const Duration(milliseconds: 200));

      // ConfirmDialog shows up with a "Delete folder?" title
      expect(find.text('Delete folder?'), findsOneWidget);
    });

    testWidgets('confirming DELETE dispatches DeleteNode and shows snackbar', (
      tester,
    ) async {
      final bloc = await openSheet(tester, _folderNode, repo: repo);
      addTearDown(bloc.close);

      await tester.tap(find.text('DELETE'));
      await tester.pump(const Duration(milliseconds: 200));

      // Tap the DELETE confirm button
      await tester.tap(find.text('DELETE').last);
      await tester.pump(const Duration(milliseconds: 100));

      // The snackbar text contains the node name
      expect(find.textContaining('My Folder'), findsWidgets);
    });

    testWidgets('folder DELETE keeps the confirm and then offers UNDO', (
      tester,
    ) async {
      final bloc = await openSheet(tester, _folderNode, repo: repo);
      addTearDown(bloc.close);
      bloc.add(const ReplaceCollections([_folderNode], keepWorkspace: true));
      await tester.pump();

      await tester.tap(find.text('DELETE'));
      await tester.pump(const Duration(milliseconds: 200));

      // The bulk-destruction confirm stays (A1).
      expect(find.text('Delete folder?'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'DELETE'));
      // Let the sheet's dismiss transition finish so the UNDO snackbar
      // action isn't obscured by an in-flight barrier when tapped below.
      await tester.pumpAndSettle();

      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'f1'),
        isNull,
      );
      expect(find.text('UNDO'), findsOneWidget);

      await tester.tap(find.text('UNDO'));
      await tester.pumpAndSettle();
      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'f1'),
        isNotNull,
      );
    });

    testWidgets('tapping VARIABLES closes sheet and opens variables dialog', (
      tester,
    ) async {
      final bloc = await openSheet(tester, _folderNode, repo: repo);
      addTearDown(bloc.close);

      await tester.tap(find.text('VARIABLES'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      // The CollectionVariablesDialog title shows "VARIABLES — My Folder".
      expect(find.textContaining('VARIABLES — My Folder'), findsOneWidget);
    });

    testWidgets('tapping MOVE TO... closes sheet and opens move sheet', (
      tester,
    ) async {
      final bloc = await openSheet(tester, _folderNode, repo: repo);
      addTearDown(bloc.close);

      await tester.tap(find.text('MOVE TO...'));
      // Wait for the action sheet to dismiss and the move sheet to open.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // The _MoveToSheet header contains the node name in its label.
      expect(find.textContaining('My Folder'), findsWidgets);
      // ROOT (TOP LEVEL) is always the first option in the move sheet.
      expect(find.text('ROOT (TOP LEVEL)'), findsOneWidget);
    });

    testWidgets('does not overflow at desktop width', (tester) async {
      final bloc = await openSheet(tester, _folderNode, repo: repo);
      addTearDown(bloc.close);

      // All action rows must be visible after the sheet entrance animation.
      expect(tester.takeException(), isNull);
      expect(find.text('RENAME'), findsOneWidget);
    });
  });

  group('leaf (request) node', () {
    testWidgets('renders node name in header', (tester) async {
      final bloc = await openSheet(tester, _leafNode, repo: repo);
      addTearDown(bloc.close);

      expect(find.text('My Request'), findsOneWidget);
    });

    testWidgets('does NOT show FAVORITE or ADD SUBFOLDER for leaf', (
      tester,
    ) async {
      final bloc = await openSheet(tester, _leafNode, repo: repo);
      addTearDown(bloc.close);

      expect(find.text('FAVORITE'), findsNothing);
      expect(find.text('ADD SUBFOLDER'), findsNothing);
    });

    testWidgets('RENAME, EDIT DESCRIPTION, DELETE are shown for leaf', (
      tester,
    ) async {
      final bloc = await openSheet(tester, _leafNode, repo: repo);
      addTearDown(bloc.close);

      expect(find.text('RENAME'), findsOneWidget);
      expect(find.text('EDIT DESCRIPTION'), findsOneWidget);
      expect(find.text('DELETE'), findsOneWidget);
    });

    testWidgets('tapping DELETE for leaf deletes INSTANTLY (no dialog) and '
        'offers UNDO', (tester) async {
      final bloc = await openSheet(tester, _leafNode, repo: repo);
      addTearDown(bloc.close);
      // Seed the tree so there is something to delete/restore.
      bloc.add(const ReplaceCollections([_leafNode], keepWorkspace: true));
      await tester.pump();

      await tester.tap(find.text('DELETE'));
      await tester.pump(const Duration(milliseconds: 200));

      // No ConfirmDialog for a single request node (A1).
      expect(find.text('Delete request?'), findsNothing);
      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'r1'),
        isNull,
      );
      // Undoable snackbar.
      expect(find.text('Deleted "My Request"'), findsOneWidget);
      expect(find.text('UNDO'), findsOneWidget);
    });

    testWidgets('UNDO after leaf delete restores the node', (tester) async {
      final bloc = await openSheet(tester, _leafNode, repo: repo);
      addTearDown(bloc.close);
      bloc.add(const ReplaceCollections([_leafNode], keepWorkspace: true));
      await tester.pump();

      await tester.tap(find.text('DELETE'));
      // Let the sheet's dismiss transition finish so the UNDO snackbar
      // action isn't obscured by an in-flight barrier when tapped below.
      await tester.pumpAndSettle();

      await tester.tap(find.text('UNDO'));
      await tester.pumpAndSettle();

      final restored = CollectionsTreeHelper.findNode(
        bloc.state.collections,
        'r1',
      );
      expect(restored, _leafNode);
    });

    testWidgets(
      'tapping EDIT DESCRIPTION closes sheet and opens description dialog',
      (tester) async {
        final bloc = await openSheet(tester, _leafNode, repo: repo);
        addTearDown(bloc.close);

        await tester.tap(find.text('EDIT DESCRIPTION'));
        await tester.pump(const Duration(milliseconds: 300));

        // NamePromptDialog with DESCRIPTION title opens after sheet dismissal.
        expect(find.text('DESCRIPTION'), findsOneWidget);
      },
    );

    // Note: DUPLICATE and SAVE-AS-EXAMPLE are NOT actions in NodeActionSheet.
    // They exist only in the desktop three-dot popup menu
    // (collections_list.dart), not in this phone bottom-sheet. No tests here.

    testWidgets(
      'tapping MOVE TO... closes sheet and opens move sheet for leaf',
      (tester) async {
        final bloc = await openSheet(tester, _leafNode, repo: repo);
        addTearDown(bloc.close);

        await tester.tap(find.text('MOVE TO...'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // ROOT (TOP LEVEL) is always the first option in the move sheet.
        expect(find.text('ROOT (TOP LEVEL)'), findsOneWidget);
      },
    );
  });

  group('move + export actions', () {
    for (final step in ['menu', 'picker']) {
      testWidgets('a move cannot cross workspaces while the $step is open', (
        tester,
      ) async {
        const tree = [_folderNode, _leafNode];
        final bloc = await openSheet(
          tester,
          _leafNode,
          repo: repo,
          initialTree: tree,
          viewport: const Size(390, 932),
        );
        addTearDown(bloc.close);
        Future<void> replace() async {
          bloc.add(const ReplaceCollections(tree));
          await bloc.stream.first;
          await tester.pump();
        }

        if (step == 'menu') await replace();
        final move = find.text('MOVE TO...');
        await tester.ensureVisible(move);
        await tester.tap(move.hitTestable());
        await tester.pumpAndSettle();
        if (step == 'picker') await replace();
        final destination = find.text(_folderNode.name).hitTestable();
        if (destination.evaluate().isNotEmpty) await tester.tap(destination);
        await tester.pumpAndSettle();
        expect(bloc.state.collections, tree);
        expect(
          find
              .text(
                step == 'menu'
                    ? 'The collection changed. Choose the action again.'
                    : 'Collection changed. Nothing was moved.',
              )
              .hitTestable(),
          findsOneWidget,
        );
      });
    }

    testWidgets(
      'DELETE held on an old action sheet cannot remove a new tree request',
      (tester) async {
        final bloc = await openSheet(
          tester,
          _leafNode,
          repo: repo,
          initialTree: const [_leafNode],
        );
        addTearDown(bloc.close);
        final next = _leafNode.copyWith(name: 'Another workspace');
        bloc.add(ReplaceCollections([next]));
        await bloc.stream.first;
        await tester.pump();
        await tester.tap(find.text('DELETE'));
        await tester.pumpAndSettle();
        expect(bloc.state.collections, [next]);
        expect(find.text('UNDO'), findsNothing);
      },
    );

    for (final (change, locale, message) in const [
      ('removed', Locale('en'), 'Collection changed. Nothing was moved.'),
      ('request', Locale('pt'), 'A coleção mudou. Nenhum item foi movido.'),
      (
        'descendant',
        Locale('es'),
        'La colección cambió. No se movió ningún elemento.',
      ),
    ]) {
      testWidgets('a stale move target ($change) keeps the subtree in place', (
        tester,
      ) async {
        const source = CollectionNodeEntity(
          id: 'from',
          name: 'Original',
          children: [_leafNode],
        );
        const destination = CollectionNodeEntity(
          id: 'dest',
          name: 'Destination',
        );
        const holder = CollectionNodeEntity(
          id: 'holder',
          name: 'Holder',
          children: [source],
        );
        final bloc = await openSheet(
          tester,
          source,
          repo: repo,
          viewport: const Size(390, 932),
          locale: locale,
        );
        addTearDown(bloc.close);
        bloc.add(
          const ReplaceCollections([holder, destination], keepWorkspace: true),
        );
        await tester.pump();
        final move = find.text(lookupAppLocalizations(locale).moveTo);
        await tester.ensureVisible(move);
        await tester.tap(move.hitTestable());
        await tester.pumpAndSettle();
        final target = find.text('Destination').hitTestable();
        expect(target, findsOneWidget);

        final tree = [
          if (change == 'descendant')
            holder.copyWith(
              children: [
                source.copyWith(children: [_leafNode, destination]),
              ],
            )
          else
            holder,
          if (change == 'request')
            destination.copyWith(
              isFolder: false,
              config: const HttpRequestConfigEntity(id: 'dest'),
            ),
        ];
        bloc.add(ReplaceCollections(tree, keepWorkspace: true));
        await tester.pump();
        final before = bloc.state.collections;
        await tester.tap(target);
        await tester.pump();
        expect(bloc.state.collections, same(before));
        expect(
          CollectionsTreeHelper.parentIdOf(bloc.state.collections, 'from'),
          'holder',
        );
        expect(
          CollectionsTreeHelper.parentIdOf(bloc.state.collections, 'r1'),
          'from',
        );
        await tester.pumpAndSettle();
        expect(find.text(message).hitTestable(), findsOneWidget);
      });
    }

    testWidgets('a long destination stays tappable after a valid reload', (
      tester,
    ) async {
      final destination = CollectionNodeEntity(
        id: 'dest',
        name: 'Shipments and delivery updates ' * 3,
      );
      final bloc = await openSheet(
        tester,
        _leafNode,
        repo: repo,
        viewport: const Size(360, 860),
      );
      addTearDown(bloc.close);
      bloc.add(
        ReplaceCollections([_leafNode, destination], keepWorkspace: true),
      );
      await tester.pump();
      await tester.ensureVisible(find.text('MOVE TO...'));
      await tester.tap(find.text('MOVE TO...').hitTestable());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final latest = _leafNode.copyWith(name: 'Latest');
      bloc.add(ReplaceCollections([latest, destination], keepWorkspace: true));
      await tester.pump();
      await tester.tap(find.text(destination.name).hitTestable());
      await tester.pump();
      expect(bloc.state.collections.single.children, [latest]);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets(
      'picking a folder in the move sheet moves the node into that folder',
      (tester) async {
        final bloc = await openSheet(tester, _leafNode, repo: repo);
        addTearDown(bloc.close);
        bloc.add(
          const ReplaceCollections([
            CollectionNodeEntity(id: 'dest', name: 'Destination'),
            _leafNode,
          ], keepWorkspace: true),
        );
        await tester.pump(const Duration(milliseconds: 50));

        await tester.tap(find.text('MOVE TO...'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Destination'));
        await tester.pumpAndSettle();

        final dest = CollectionsTreeHelper.findNode(
          bloc.state.collections,
          'dest',
        )!;
        expect(dest.children.map((n) => n.id), contains('r1'));
        expect(
          bloc.state.collections.map((n) => n.id),
          isNot(contains('r1')),
          reason: 'the request should no longer sit at the root',
        );
      },
    );

    testWidgets(
      'picking ROOT (TOP LEVEL) in the move sheet moves the node to the root',
      (tester) async {
        final bloc = await openSheet(tester, _leafNode, repo: repo);
        addTearDown(bloc.close);
        bloc.add(
          const ReplaceCollections([
            CollectionNodeEntity(
              id: 'holder',
              name: 'Holder',
              children: [_leafNode],
            ),
          ], keepWorkspace: true),
        );
        await tester.pump(const Duration(milliseconds: 50));

        await tester.tap(find.text('MOVE TO...'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('ROOT (TOP LEVEL)'));
        await tester.pumpAndSettle();

        expect(bloc.state.collections.map((n) => n.id), contains('r1'));
        final holder = CollectionsTreeHelper.findNode(
          bloc.state.collections,
          'holder',
        )!;
        expect(holder.children, isEmpty);
      },
    );

    testWidgets(
      'the move sheet excludes the moved folder itself from the targets',
      (tester) async {
        final bloc = await openSheet(tester, _folderNode, repo: repo);
        addTearDown(bloc.close);
        bloc.add(
          const ReplaceCollections([
            _folderNode,
            CollectionNodeEntity(id: 'dest', name: 'Destination'),
          ], keepWorkspace: true),
        );
        await tester.pump(const Duration(milliseconds: 50));

        await tester.tap(find.text('MOVE TO...'));
        await tester.pumpAndSettle();

        expect(find.text('Destination'), findsOneWidget);
        expect(
          find.text('My Folder'),
          findsNothing,
          reason: 'a folder must not offer itself as a move destination',
        );
      },
    );

    testWidgets('EXPORT AS API DOCS… closes the sheet and opens the dialog', (
      tester,
    ) async {
      final bloc = await openSheet(tester, _folderNode, repo: repo);
      addTearDown(bloc.close);

      await tester.tap(find.text('EXPORT AS API DOCS…'));
      await tester.pumpAndSettle();

      expect(find.text('EXPORT AS API DOCS'), findsOneWidget);
      expect(find.text('OpenAPI 3.0.3 (JSON)'), findsOneWidget);
    });

    testWidgets(
      'EXPORT TO POSTMAN hands off the collection and confirms the outcome',
      (tester) async {
        // Native pickers provide a path. A browser receives only the bytes
        // and file name, with no indication of the user's eventual choice.
        const name = 'my_folder.postman_collection.json';
        String? savePath;
        if (!kIsWeb) {
          final dir = Directory.systemTemp.createTempSync(
            'getman_sheet_export',
          );
          addTearDown(() => dir.deleteSync(recursive: true));
          savePath = '${dir.path}/$name';
        }
        final calls = <MethodCall>[];
        const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            calls.add(call);
            return savePath;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );

        final bloc = await openSheet(tester, _folderNode, repo: repo);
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
        final save = calls.single;
        expect(save.method, 'save');
        final args = save.arguments as Map;
        expect(args['fileName'], name);
        final bytes = args['bytes'] as Uint8List;
        final json = jsonDecode(utf8.decode(bytes)) as Map;
        expect((json['info'] as Map)['name'], 'My Folder');
        if (kIsWeb) {
          expect(find.text(english.fileDownloadRequested), findsOneWidget);
          expect(find.textContaining('Exported to'), findsNothing);
        } else {
          expect(find.textContaining('Exported to'), findsOneWidget);
          expect(File(savePath!).readAsBytesSync(), bytes);
        }
      },
    );
  });
}
