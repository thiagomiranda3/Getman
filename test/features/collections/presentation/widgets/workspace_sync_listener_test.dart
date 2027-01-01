// Widget tests for WorkspaceSyncListener (mirror + boot-import coordinator):
// - M3 boot sequence: with a workspace connected at boot, the on-disk forest
//   is imported into Hive BEFORE any mirror write can touch the workspace —
//   launching the app must never destroy changes git made while it was
//   closed. App-only data (saved examples) survives the merge, which also
//   proves the import waited for the LOADED collections state (an import
//   racing LoadCollections would overlay onto an empty tree and drop it).
// - an in-app edit AFTER the boot import mirrors to disk as before.
// - a failed boot read wipes nothing, surfaces a snackbar, and leaves
//   mirroring sticky-blocked for the root (WorkspaceSyncService.read's gate).
// - a workspace connected mid-session (the settings-tile flow, which imports
//   before connecting) is NOT gated: its changes mirror with no boot read.
// - no workspace path -> no disk traffic; the child is always rendered.

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/storage/backup_codec.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/delete_node_with_undo.dart';
import 'package:getman/features/collections/presentation/widgets/reviewed_collections.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_settings_tile.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_sync_listener.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../support/test_file_picker.dart';

class _MockBranches extends Mock implements BranchService;

class MockCollectionsRepository extends Mock implements CollectionsRepository;

class _LocalLibrary implements CollectionLibraryRepository {
  String? raw;

  @override
  Future<CollectionLibrary> load() async => BackupCodec.decodeLibrary(raw);

  @override
  Future<void> save(CollectionLibrary library) async {
    raw = BackupCodec.encodeLibrary(library);
  }
}

class MockWorkspaceDataSource extends Mock
    implements WorkspaceCollectionsDataSource;

class MockSaveSettingsUseCase extends Mock implements SaveSettingsUseCase;

void main() {
  installTestFilePicker();
  const root = '/ws';

  // Disk (what git left in the workspace while the app was closed).
  const sharedOnDisk = CollectionNodeEntity(
    id: 'shared',
    name: 'Shared',
    isFolder: false,
    config: HttpRequestConfigEntity(id: 'shared'),
  );
  const pulledByGit = CollectionNodeEntity(
    id: 'from-git',
    name: 'From git',
    isFolder: false,
    config: HttpRequestConfigEntity(id: 'from-git'),
  );
  const diskForest = [sharedOnDisk, pulledByGit];

  // Hive (last session's tree): same shared node but carrying an app-only
  // saved example, plus a node that no longer exists on disk.
  final sharedInHive = sharedOnDisk.copyWith(
    examples: [
      SavedExampleEntity(
        id: 'ex1',
        name: 'Example',
        capturedAt: DateTime.utc(2026),
        config: const HttpRequestConfigEntity(id: 'shared'),
      ),
    ],
  );
  const onlyInHive = CollectionNodeEntity(
    id: 'only-hive',
    name: 'Only in Hive',
    isFolder: false,
    config: HttpRequestConfigEntity(id: 'only-hive'),
  );

  late MockCollectionsRepository collectionsRepo;
  late MockWorkspaceDataSource ds;
  late _MockBranches branches;
  late MockSaveSettingsUseCase saveSettingsUseCase;
  late List<List<CollectionNodeEntity>> written;

  setUpAll(() {
    registerFallbackValue(<CollectionNodeEntity>[]);
    registerFallbackValue(const SettingsEntity());
  });

  setUp(() {
    collectionsRepo = MockCollectionsRepository();
    when(() => collectionsRepo.getCollections())
        .thenAnswer((_) async => [sharedInHive, onlyInHive]);
    when(() => collectionsRepo.saveCollections(any())).thenAnswer((_) async {});

    ds = MockWorkspaceDataSource();
    branches = _MockBranches();
    when(() => branches.preview(any()))
        .thenAnswer((_) async => BranchStatus.none);
    when(() => ds.read(root)).thenAnswer((_) async => diskForest);
    // Recorded in the stub rather than via `captured`: mocktail's `verify`
    // fails outright on zero calls, which is exactly the passing case for
    // the no-write assertions below.
    written = [];
    when(() => ds.write(any(), any())).thenAnswer((invocation) async {
      written.add(
        List.of(
          invocation.positionalArguments[1] as List<CollectionNodeEntity>,
        ),
      );
    });

    saveSettingsUseCase = MockSaveSettingsUseCase();
    when(() => saveSettingsUseCase(any())).thenAnswer((_) async {});
  });

  CollectionsBloc buildCollectionsBloc() => CollectionsBloc(
    getCollectionsUseCase: GetCollectionsUseCase(collectionsRepo),
    saveCollectionsUseCase: SaveCollectionsUseCase(collectionsRepo),
    saveDebounce: const Duration(milliseconds: 5),
  );

  SettingsBloc buildSettingsBloc(SettingsEntity settings) => SettingsBloc(
    saveSettingsUseCase: saveSettingsUseCase,
    initialSettings: settings,
  );

  Widget host(
    CollectionsBloc collectionsBloc,
    SettingsBloc settingsBloc,
    WorkspaceSyncService sync, {
    Widget child = const SizedBox.expand(),
  }) {
    return MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(body: child),
      builder: (_, navigator) => MultiRepositoryProvider(
        providers: [
          RepositoryProvider<WorkspaceSyncService>.value(value: sync),
          RepositoryProvider<BranchService>.value(value: branches),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: collectionsBloc),
            BlocProvider.value(value: settingsBloc),
          ],
          child: WorkspaceSyncListener(child: navigator!),
        ),
      ),
    );
  }

  /// Mounts the listener with [root] connected (as at app boot) and drives the
  /// boot sequence: LoadCollections, its emissions, the boot import, and
  /// enough time for the 20ms mirror debounce to have fired if it were armed.
  Future<(CollectionsBloc, WorkspaceSyncService)> pumpBoot(
    WidgetTester tester,
  ) async {
    final collectionsBloc = buildCollectionsBloc();
    addTearDown(collectionsBloc.close);
    final settingsBloc = buildSettingsBloc(
      const SettingsEntity(workspacePath: root),
    );
    addTearDown(settingsBloc.close);
    final sync = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 20),
    );
    addTearDown(sync.dispose);

    await tester.pumpWidget(host(collectionsBloc, settingsBloc, sync));
    // main.dart dispatches LoadCollections at bloc creation; its emissions
    // land after the listener has subscribed, same as here.
    collectionsBloc.add(const LoadCollections());
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 200));
    return (collectionsBloc, sync);
  }

  for (final replace in [false, true]) {
    testWidgets('a workspace ${replace ? 'import' : 'connection'} retires '
        'only its prior tree Undo and keeps Trash', (tester) async {
      final bloc = buildCollectionsBloc();
      addTearDown(bloc.close);
      final settings = buildSettingsBloc(const SettingsEntity());
      addTearDown(settings.close);
      final sync = WorkspaceSyncService(
        ds,
        debounce: const Duration(milliseconds: 20),
      );
      addTearDown(sync.dispose);
      await tester.pumpWidget(
        host(bloc, settings, sync, child: const Text('active workspace')),
      );
      bloc.add(const ReplaceCollections([onlyInHive, pulledByGit]));
      await tester.pump();
      final context = tester.element(find.text('active workspace'));
      deleteNodeWithUndo(context, onlyInHive);
      await tester.pumpAndSettle();
      expect(find.text(english.undo).hitTestable(), findsOneWidget);
      final old = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
      if (replace) {
        final changed = replaceReviewedCollections(
          bloc,
          before: bloc.state.collections,
          next: diskForest,
        );
        await tester.pumpAndSettle();
        expect(await changed, isTrue);
      } else {
        // Both actions reach the queue before the listener can retire Undo.
        settings.add(const UpdateWorkspacePath(root));
        old.onPressed();
        await tester.pumpAndSettle();
      }
      expect(bloc.state.collections, isNot(contains(onlyInHive)));
      expect(find.text(english.undo), findsNothing);
      expect(bloc.state.library.trash[onlyInHive.id]?.node, onlyInHive);

      deleteNodeWithUndo(context, pulledByGit);
      await tester.pumpAndSettle();
      old.onPressed();
      await tester.pump();
      expect(bloc.state.collections, isNot(contains(onlyInHive)));
      await tester.tap(find.text(english.undo).hitTestable());
      await tester.pumpAndSettle();
      expect(bloc.state.collections, contains(pulledByGit));
      final discarded = bloc.state.library.trash[onlyInHive.id]!;
      bloc.add(
        RestoreNodeSubtree(
          node: discarded.node,
          ancestorIds: discarded.ancestors,
          siblingIndex: discarded.index,
        ),
      );
      await tester.pumpAndSettle();
      expect(bloc.state.collections, contains(onlyInHive));
      expect(bloc.state.library.trash, isEmpty);
    });
  }

  testWidgets('leaving and reconnecting the same folder cannot revive Undo', (
    tester,
  ) async {
    final bloc = buildCollectionsBloc();
    addTearDown(bloc.close);
    final settings = buildSettingsBloc(const SettingsEntity());
    addTearDown(settings.close);
    final sync = WorkspaceSyncService(ds);
    addTearDown(sync.dispose);
    await tester.pumpWidget(
      host(bloc, settings, sync, child: const Text('active workspace')),
    );
    bloc.add(const ReplaceCollections([onlyInHive]));
    await tester.pump();
    settings.add(const UpdateWorkspacePath(root));
    await tester.pump();
    final context = tester.element(find.text('active workspace'));
    deleteNodeWithUndo(context, onlyInHive);
    await tester.pumpAndSettle();
    final old = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
    settings
      ..add(const UpdateWorkspacePath('/other'))
      ..add(const UpdateWorkspacePath(root));
    old.onPressed();
    await tester.pumpAndSettle();
    old.onPressed();
    await tester.pump();
    expect(settings.state.settings.workspacePath, root);
    expect(bloc.state.collections, isEmpty);
    expect(bloc.state.library.trash, contains(onlyInHive.id));
    expect(find.text(english.undo), findsNothing);
  });

  test('legacy libraries load without a false pause', () {
    final library = BackupCodec.decodeLibrary(
      '{"tags":{},"smart":{},"trash":[]}',
    );
    expect(library.workspacePaused, isFalse);
  });

  testWidgets('failed local load never imports or mirrors an unknown tree', (
    tester,
  ) async {
    when(collectionsRepo.getCollections)
        .thenThrow(const PersistenceFailure('unknown'));
    final (bloc, _) = await pumpBoot(tester);
    expect(bloc.state.saveFailed, isTrue);
    verifyNever(() => ds.read(any()));
    verifyNever(() => ds.write(any(), any()));
    verifyNever(() => collectionsRepo.saveCollections(any()));
  });

  for (final afterImport in [false, true]) {
    testWidgets('boot handoff keeps the edit, afterImport=$afterImport', (
      tester,
    ) async {
      final gate = Completer<List<CollectionNodeEntity>>();
      when(() => ds.read(root)).thenAnswer((_) => gate.future);
      final (bloc, sync) = await pumpBoot(tester);
      const edit = AddFolder('Local edit');
      if (afterImport) {
        final subscription = bloc.stream.listen((state) {
          if (state.collections.contains(pulledByGit) &&
              !state.collections.any((n) => n.name == edit.name)) {
            bloc.add(edit);
          }
        });
        addTearDown(subscription.cancel);
      }
      gate.complete(diskForest);
      if (!afterImport) bloc.add(edit);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final names = bloc.state.collections.map((n) => n.name);
      expect(names, contains('Local edit'));
      expect(
        sync.isPaused(root),
        isTrue,
        reason: 'keep both trees until explicit review',
      );
      expect(bloc.state.library.workspacePaused, isTrue);
      expect(written, isEmpty);
    });
  }

  testWidgets('an edit during boot keeps both versions and pauses the folder', (
    tester,
  ) async {
    final gate = Completer<List<CollectionNodeEntity>>();
    when(() => ds.read(root)).thenAnswer((_) => gate.future);
    final (bloc, sync) = await pumpBoot(tester);
    bloc.add(const AddFolder('New local edit'));
    await tester.pump();
    expect(sync.issue.value, WorkspaceMirrorIssue.reload);
    expect(bloc.state.library.workspacePaused, isTrue);
    gate.complete(diskForest);
    await tester.pumpAndSettle();
    expect(
      bloc.state.collections.map((n) => n.name),
      contains('New local edit'),
    );
    expect(sync.issue.value, WorkspaceMirrorIssue.reload);
    expect(written, isEmpty);
  });

  testWidgets('an edit during a failed boot read is protected on restart', (
    tester,
  ) async {
    final gate = Completer<List<CollectionNodeEntity>>();
    when(() => ds.read(root)).thenAnswer((_) => gate.future);
    final (bloc, sync) = await pumpBoot(tester);
    bloc.add(const AddFolder('New local edit'));
    await tester.pump();
    expect(sync.issue.value, WorkspaceMirrorIssue.reload);
    expect(bloc.state.library.workspacePaused, isTrue);
    gate.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(bloc.state.library.workspacePaused, isTrue);
    expect(sync.issue.value, WorkspaceMirrorIssue.reload);
    expect(written, isEmpty);
  });

  for (final fail in [false, true]) {
    testWidgets('an earlier boot cannot affect a reconnect, fails=$fail', (
      tester,
    ) async {
      final gate = Completer<List<CollectionNodeEntity>>();
      when(() => ds.read(root)).thenAnswer((_) => gate.future);
      final bloc = buildCollectionsBloc();
      final settings = buildSettingsBloc(
        const SettingsEntity(workspacePath: root),
      );
      final sync = WorkspaceSyncService(ds);
      addTearDown(bloc.close);
      addTearDown(settings.close);
      addTearDown(sync.dispose);
      await tester.pumpWidget(host(bloc, settings, sync));
      bloc.add(const LoadCollections());
      await tester.pump();
      expect(sync.isMirroringSuspended, isTrue);

      settings.add(const UpdateWorkspacePath(null));
      await tester.pump();
      settings.add(const UpdateWorkspacePath(root));
      await tester.pump();
      bloc.add(const AddFolder('After reconnect'));
      await tester.pump();
      expect(await sync.flushPending(), isTrue);
      expect(written, hasLength(1));
      expect(written.single.map((e) => e.name), contains('After reconnect'));
      if (fail) {
        gate.completeError(const FormatException('old read'));
      } else {
        gate.complete(diskForest);
      }
      await tester.pump();
      expect(sync.issue.value, isNull);
      expect(sync.isReloadBlocked(root), isFalse);
      expect(bloc.state.library.workspacePaused, isFalse);
      expect(bloc.state.collections, written.single);
      expect(find.byType(SnackBar), findsNothing);
    });
  }

  void persistTree() {
    var stored = diskForest;
    when(collectionsRepo.getCollections).thenAnswer((_) async => stored);
    when(() => collectionsRepo.saveCollections(any())).thenAnswer((call) async {
      stored = List.of(
        call.positionalArguments.single as List<CollectionNodeEntity>,
      );
    });
  }

  Future<(CollectionsBloc, WorkspaceSyncService, SettingsBloc)> start(
    WidgetTester tester,
    _LocalLibrary library,
  ) async {
    final bloc = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(collectionsRepo),
      saveCollectionsUseCase: SaveCollectionsUseCase(collectionsRepo),
      library: library,
    );
    final sync = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 1),
    );
    final settings = buildSettingsBloc(
      const SettingsEntity(workspacePath: root),
    );
    addTearDown(bloc.close);
    addTearDown(settings.close);
    addTearDown(sync.dispose);
    await tester.pumpWidget(
      host(bloc, settings, sync, child: const WorkspaceSettingsTile()),
    );
    bloc.add(const LoadCollections());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    return (bloc, sync, settings);
  }

  Future<NavigatorState> reloadFromSettings(
    WidgetTester tester,
    Completer<List<CollectionNodeEntity>> pending,
  ) async {
    when(() => ds.read(root)).thenAnswer((_) => pending.future);
    unawaited(
      SettingsDialog.show(
        tester.element(find.byType(WorkspaceSettingsTile)),
        initialTab: SettingsTab.workspace,
      ),
    );
    await tester.pumpAndSettle();
    final reload = find.text(english.reloadDisk).hitTestable();
    await tester.tap(reload);
    await tester.pump();
    return Navigator.of(tester.element(reload));
  }

  // These cases tap CHOOSE FOLDER or RELOAD FROM DISK in Settings. The
  // web tile only explains availability (workspace_settings_tile_test).
  // Keep the listener and service coverage on both platforms.
  void testFolders(String name, WidgetTesterCallback callback) {
    testWidgets(name, callback, skip: kIsWeb);
  }

  for (final fail in [false, true]) {
    for (final path in [root, '/different']) {
      testFolders('choosing $path keeps the active mirror running even if '
          'Settings closes, inspection fails=$fail', (tester) async {
        final library = _LocalLibrary();
        persistTree();
        final (first, original, settings) = await start(tester, library);
        final pending = Completer<WorkspaceInspection>();
        when(() => ds.inspect(path)).thenAnswer((_) => pending.future);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('miguelruivo.flutter.plugins.filepicker'),
          (call) async => call.method == 'dir' ? path : null,
        );
        unawaited(
          SettingsDialog.show(
            tester.element(find.byType(WorkspaceSettingsTile)),
            initialTab: SettingsTab.workspace,
          ),
        );
        await tester.pumpAndSettle();
        final button = find.text(english.chooseFolder).hitTestable();
        await tester.tap(button);
        await tester.pump();
        verify(() => ds.inspect(path)).called(1);
        expect(original.isMirroringSuspended, isFalse);
        Navigator.of(tester.element(button)).pop();
        await tester.pumpAndSettle();
        first.add(const AddFolder('Local only'));
        await tester.pump();
        await first.flushPendingSaves();
        expect(await original.flushPending(), isTrue);
        expect(written.single.map((n) => n.name), contains('Local only'));
        verify(() => ds.write(root, any())).called(1);
        if (fail) {
          pending.completeError(const FormatException('unavailable'));
        } else {
          pending.complete((forest: diskForest, revision: 'earlier'));
        }
        await tester.pumpAndSettle();
        expect(settings.state.settings.workspacePath, root);
        expect((await library.load()).workspacePaused, isFalse);
        expect(find.byType(SnackBar), findsNothing);
        expect(find.text(english.importWorkspace), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        when(() => ds.read(root)).thenAnswer((_) async => written.single);
        final (next, sync, _) = await start(tester, library);
        expect(
          next.state.collections.map((n) => n.name),
          contains('Local only'),
        );
        expect(sync.issue.value, isNull);
        expect(written, hasLength(1));
      });
    }

    testFolders('closing Settings during reload preserves the local edit '
        'through restart, read fails=$fail', (tester) async {
      final library = _LocalLibrary();
      persistTree();
      final (first, original, _) = await start(tester, library);
      final pending = Completer<List<CollectionNodeEntity>>();
      final navigator = await reloadFromSettings(tester, pending);
      expect(original.isMirroringSuspended, isTrue);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsDialog), findsNothing);
      first.add(const AddFolder('Local only'));
      await tester.pump();
      await first.flushPendingSaves();
      // Quitting before a stalled read returns must be safe, too.
      expect((await library.load()).workspacePaused, isTrue);
      if (fail) {
        pending.completeError(const FormatException('unavailable'));
      } else {
        pending.complete(diskForest);
      }
      await tester.pumpAndSettle();
      await first.flushPendingSaves();
      expect(original.isMirroringSuspended, isFalse);
      expect(
        first.state.collections.map((n) => n.name),
        contains('Local only'),
      );
      expect(find.byType(SnackBar), findsNothing);
      expect(written, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      clearInteractions(ds);

      final (next, sync, _) = await start(tester, library);
      expect(next.state.collections.map((n) => n.name), contains('Local only'));
      expect(sync.issue.value, WorkspaceMirrorIssue.reload);
      expect((await library.load()).workspacePaused, isTrue);
      verifyNever(() => ds.read(any()));
      verifyNever(() => ds.write(any(), any()));
    });

    for (final interruption in ['pop', 'cover', 'return', 'reconnect']) {
      testFolders('a retired reload cannot apply or announce its result '
          'after $interruption, read fails=$fail', (tester) async {
        persistTree();
        final (bloc, sync, settings) = await start(tester, _LocalLibrary());
        final before = bloc.state.collections;
        final pending = Completer<List<CollectionNodeEntity>>();
        final navigator = await reloadFromSettings(tester, pending);
        expect(sync.isMirroringSuspended, isTrue);
        switch (interruption) {
          case 'pop':
            navigator.pop(); // The Settings route remains mounted for now.
          case 'cover':
          case 'return':
            unawaited(
              showDialog<void>(
                context: tester.element(find.byType(SettingsDialog)),
                builder: (_) => const AlertDialog(title: Text('Another task')),
              ),
            );
            await tester.pumpAndSettle();
            if (interruption == 'return') {
              navigator.pop();
              await tester.pumpAndSettle();
            }
          case 'reconnect':
            settings.add(const UpdateWorkspacePath('/other'));
            await tester.pump();
            settings.add(const UpdateWorkspacePath(root));
            await tester.pump();
        }
        if (fail) {
          pending.completeError(const FormatException('unavailable'));
        } else {
          pending.complete([pulledByGit]);
        }
        await tester.pumpAndSettle();
        expect(bloc.state.collections, same(before));
        expect(find.byType(SnackBar, skipOffstage: false), findsNothing);
        expect(sync.isMirroringSuspended, isFalse);
        expect(sync.issue.value, isNull);
        if (interruption == 'reconnect') {
          expect(sync.isReloadBlocked(root), isFalse);
        }
        expect(written, isEmpty);
      });
    }
  }

  testFolders('returning to compact Settings keeps both versions until '
      'a fresh confirmation', (tester) async {
    tester.view.physicalSize = const Size(500, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    persistTree();
    final library = _LocalLibrary();
    final (bloc, sync, _) = await start(tester, library);
    final pending = Completer<List<CollectionNodeEntity>>();
    final navigator = await reloadFromSettings(tester, pending);
    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(SettingsDialog)),
        builder: (_) => const AlertDialog(title: Text('Another task')),
      ),
    );
    await tester.pumpAndSettle();
    bloc.add(const AddFolder('Local only'));
    await tester.pump();
    navigator.pop();
    await tester.pumpAndSettle();
    pending.complete([pulledByGit]);
    await tester.pumpAndSettle();
    expect(sync.isPaused(root), isTrue);
    expect(find.byType(SnackBar, skipOffstage: false), findsNothing);
    final reload = find.text(english.reloadDisk).hitTestable();
    await tester.tap(reload);
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.cancel).hitTestable());
    await tester.pumpAndSettle();
    expect((await library.load()).workspacePaused, isTrue);
    expect(bloc.state.collections.map((n) => n.name), contains('Local only'));
    await tester.tap(reload);
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.importAction).hitTestable());
    await tester.pumpAndSettle();
    expect(bloc.state.collections, [pulledByGit]);
    expect(sync.issue.value, isNull);
    expect((await library.load()).workspacePaused, isFalse);
    expect(written, isEmpty);
  });

  testFolders('a retired read cannot release a previous reload block', (
    tester,
  ) async {
    persistTree();
    final (bloc, sync, _) = await start(tester, _LocalLibrary());
    final before = bloc.state.collections;
    when(() => ds.read(root)).thenThrow(const FormatException('unavailable'));
    await expectLater(sync.read(root), throwsFormatException);
    final pending = Completer<List<CollectionNodeEntity>>();
    final navigator = await reloadFromSettings(tester, pending);
    navigator.pop();
    await tester.pumpAndSettle();
    pending.complete([pulledByGit]);
    await tester.pumpAndSettle();
    expect(bloc.state.collections, same(before));
    expect(sync.isReloadBlocked(root), isTrue);

    await tester.tap(find.text(english.reloadDisk).hitTestable());
    await tester.pumpAndSettle();
    expect(bloc.state.collections, [pulledByGit]);
    expect(sync.isReloadBlocked(root), isFalse);
    expect(written, isEmpty);
  });

  testFolders('a reload already applied finishes quietly after dismissal', (
    tester,
  ) async {
    persistTree();
    final (bloc, sync, _) = await start(tester, _LocalLibrary());
    final saved = Completer<void>();
    when(() => collectionsRepo.saveCollections(any()))
        .thenAnswer((_) => saved.future);
    final pending = Completer<List<CollectionNodeEntity>>();
    final navigator = await reloadFromSettings(tester, pending);
    pending.complete([pulledByGit]);
    await tester.pumpAndSettle();
    expect(bloc.state.collections, [pulledByGit]);
    expect(sync.isMirroringSuspended, isTrue);
    navigator.pop();
    await tester.pumpAndSettle();
    saved.complete();
    await tester.pumpAndSettle();
    expect(bloc.state.collections, [pulledByGit]);
    expect(sync.isMirroringSuspended, isFalse);
    expect(find.byType(SnackBar), findsNothing);
    expect(written, isEmpty);
  });

  testFolders('a failed mirror survives restart until a confirmed reload', (
    tester,
  ) async {
    final library = _LocalLibrary();
    persistTree();
    when(() => ds.write(any(), any())).thenThrow(Exception('offline'));
    final (first, original, _) = await start(tester, library);
    first.add(const AddFolder('Local only'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    await first.flushPendingSaves();
    expect(original.issue.value, WorkspaceMirrorIssue.write);
    expect((await library.load()).workspacePaused, isTrue);
    expect(library.raw, isNot(contains(root)));
    await tester.pumpWidget(const SizedBox.shrink());
    clearInteractions(ds);

    final (next, sync, settings) = await start(tester, library);
    expect(settings.state.settings.workspacePath, root);
    expect(next.state.collections.map((e) => e.name), contains('Local only'));
    expect(sync.issue.value, WorkspaceMirrorIssue.reload);
    verifyNever(() => ds.read(any()));
    verifyNever(() => ds.write(any(), any()));
    next.add(const AddFolder('Another local edit'));
    await tester.pump();
    expect(await sync.flushPending(), isFalse);
    verifyNever(() => ds.write(any(), any()));

    await tester.tap(find.text(english.reloadDisk));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.cancel));
    await tester.pumpAndSettle();
    expect(
      next.state.collections.map((n) => n.name),
      contains('Another local edit'),
    );
    expect(sync.issue.value, WorkspaceMirrorIssue.reload);
    expect((await library.load()).workspacePaused, isTrue);

    await tester.tap(find.text(english.reloadDisk));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.importAction));
    await tester.pumpAndSettle();
    expect(next.state.collections, isNot(contains(onlyInHive)));
    expect(
      next.state.collections.map((e) => e.name),
      isNot(contains('Local only')),
    );
    expect(sync.issue.value, isNull);
    expect((await library.load()).workspacePaused, isFalse);
    verifyNever(() => ds.write(any(), any()));
  });

  testWidgets('preserve both copies when a blocked mirror diverges', (
    tester,
  ) async {
    final local = onlyInHive.copyWith(
      config: onlyInHive.config!.copyWith(
        headers: const {'Authorization': 'Bearer local-value'},
      ),
    );
    when(() => collectionsRepo.getCollections())
        .thenAnswer((_) async => [local]);
    final (bloc, _) = await pumpBoot(tester);
    expect(bloc.state.collections, [local]);
    expect(written, isEmpty);
    expect(find.textContaining('workspace was disconnected'), findsOneWidget);
    expect(find.textContaining('local-value'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets(
    'boot imports the on-disk workspace into the tree BEFORE any mirror '
    'write can touch it (M3)',
    (tester) async {
      final (collectionsBloc, _) = await pumpBoot(tester);

      // The disk forest reached the tree...
      expect(verify(() => ds.read(root)).callCount, 1);
      final names = collectionsBloc.state.collections.map((n) => n.name);
      expect(names, containsAll(['Shared', 'From git']));
      // ...with disk as the winner for tree structure: a node only in Hive is
      // dropped, exactly like every other reload path (BranchSyncListener,
      // the settings tile) — deliberate M3 design, disk is authoritative
      // after external git activity.
      expect(names, isNot(contains('Only in Hive')));
      // App-only data survived the merge — which also proves the import ran
      // against the LOADED tree: overlaying onto the pre-load empty tree
      // would have dropped the example.
      final shared = collectionsBloc.state.collections.firstWhere(
        (n) => n.id == 'shared',
      );
      expect(shared.examples, hasLength(1));

      // And the workspace was NEVER written during boot: the old behavior
      // (mirror ~1s after LoadCollections, no read first) reconciled the
      // teammate's new file into oblivion.
      expect(written, isEmpty);
    },
  );

  testWidgets('an in-app edit after the boot import DOES mirror', (
    tester,
  ) async {
    final (collectionsBloc, _) = await pumpBoot(tester);
    expect(written, isEmpty);

    const edited = CollectionNodeEntity(id: 'new', name: 'Edited');
    collectionsBloc.add(
      const ReplaceCollections([sharedOnDisk, pulledByGit, edited]),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(written, hasLength(1));
    expect(written.single.map((n) => n.name), contains('Edited'));
    // The mirrored forest still carries the node git pulled in — the boot
    // import is what keeps the first post-boot mirror from deleting it.
    expect(written.single.map((n) => n.name), contains('From git'));
    verify(() => ds.write(root, any())).called(1);
  });

  testWidgets('a boot read warning waits for Retry and appears only once', (
    tester,
  ) async {
    final pending = Completer<List<CollectionNodeEntity>>();
    when(() => ds.read(root)).thenAnswer((_) => pending.future);
    final (bloc, _) = await pumpBoot(tester);
    var retried = false;
    showAppSnackBarVia(
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold))),
      'Local save failed',
      actionLabel: 'RETRY',
      onAction: () => retried = true,
    );
    await tester.pumpAndSettle();
    pending.completeError(StateError('unavailable'));
    await tester.pumpAndSettle();
    final warning = find.textContaining(english.reloadDisk);
    expect(warning, findsNothing);
    await tester.tap(find.text('RETRY').hitTestable());
    await tester.pumpAndSettle();
    expect(retried, isTrue);
    expect(warning, findsOneWidget);

    // Editing after a failed read must neither poll nor repeat the notice.
    bloc.add(const AddFolder('Pending'));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(warning, findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(warning, findsNothing);
    verify(() => ds.read(root)).called(1);
    expect(written, isEmpty);
  });

  for (final invalid in [false, true]) {
    testWidgets('boot gives a safe recovery step, invalid data=$invalid', (
      tester,
    ) async {
      when(() => ds.read(root)).thenThrow(
        invalid
            ? const FormatException('synthetic-detail')
            : StateError('synthetic-detail: malformed file'),
      );
      final (bloc, sync) = await pumpBoot(tester);
      expect(bloc.state.collections, containsAll([onlyInHive, sharedInHive]));
      expect(sync.isReloadBlocked(root), isTrue);
      expect(written, isEmpty);
      expect(find.textContaining('paused'), findsOneWidget);
      expect(find.textContaining(english.reloadDisk), findsOneWidget);
      expect(find.textContaining('synthetic-detail'), findsNothing);
      expect(find.textContaining('remove'), findsNothing);
      expect(
        find.textContaining('JSON'),
        invalid ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining('folder'),
        invalid ? findsNothing : findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('a failed boot read wipes nothing and leaves mirroring blocked', (
    tester,
  ) async {
    when(() => ds.read(root)).thenThrow(StateError('malformed .req.json'));

    final (collectionsBloc, sync) = await pumpBoot(tester);

    // The in-app tree is exactly what Hive loaded — no ReplaceCollections
    // wipe, examples intact.
    final names = collectionsBloc.state.collections.map((n) => n.name);
    expect(names, containsAll(['Shared', 'Only in Hive']));
    final shared = collectionsBloc.state.collections.firstWhere(
      (n) => n.id == 'shared',
    );
    expect(shared.examples, hasLength(1));

    // The failure is surfaced, not silent (the harness hosts the listener
    // under a Scaffold; in production the log fallback fires instead).
    expect(find.byType(SnackBar), findsOneWidget);

    // sync.read sticky-blocked the root: a later edit must NOT reach disk —
    // Hive no longer matches disk, and a resumed mirror would overwrite the
    // files git changed.
    expect(sync.isReloadBlocked(root), isTrue);
    collectionsBloc.add(
      const ReplaceCollections([CollectionNodeEntity(id: 'e', name: 'E')]),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(written, isEmpty);

    // Drain the snackbar's one-shot timer so the binding tears down clean.
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
    'a workspace connected mid-session mirrors immediately with no boot read '
    '(the settings tile already imported it)',
    (tester) async {
      final collectionsBloc = buildCollectionsBloc();
      addTearDown(collectionsBloc.close);
      // Boot with NO workspace — the tile connects one later.
      final settingsBloc = buildSettingsBloc(const SettingsEntity());
      addTearDown(settingsBloc.close);
      final sync = WorkspaceSyncService(
        ds,
        debounce: const Duration(milliseconds: 20),
      );
      addTearDown(sync.dispose);

      await tester.pumpWidget(host(collectionsBloc, settingsBloc, sync));
      collectionsBloc.add(const LoadCollections());
      await tester.pump(const Duration(milliseconds: 100));

      // The tile flow: it reads the folder + dispatches ReplaceCollections
      // itself, then connects the path.
      settingsBloc.add(const UpdateWorkspacePath(root));
      await tester.pump(const Duration(milliseconds: 50));
      collectionsBloc.add(const ReplaceCollections(diskForest));
      await tester.pump(const Duration(milliseconds: 200));

      // Mirrored straight away — the boot gate must not apply to a root
      // connected mid-session (its ReplaceCollections must still mirror)...
      expect(written, hasLength(1));
      // ...and the listener never second-guessed the tile with its own read.
      verifyNever(() => ds.read(any()));
    },
  );

  testWidgets('does nothing when no workspace path is configured', (
    tester,
  ) async {
    final collectionsBloc = buildCollectionsBloc();
    addTearDown(collectionsBloc.close);
    final settingsBloc = buildSettingsBloc(const SettingsEntity());
    addTearDown(settingsBloc.close);
    final sync = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 20),
    );
    addTearDown(sync.dispose);

    await tester.pumpWidget(host(collectionsBloc, settingsBloc, sync));
    collectionsBloc.add(const LoadCollections());
    await tester.pump(const Duration(milliseconds: 100));
    collectionsBloc.add(
      const ReplaceCollections([CollectionNodeEntity(id: 'f1', name: 'F')]),
    );
    await tester.pump(const Duration(milliseconds: 200));

    verifyNever(() => ds.read(any()));
    expect(written, isEmpty);
  });

  testWidgets('renders its child widget', (tester) async {
    final collectionsBloc = buildCollectionsBloc();
    addTearDown(collectionsBloc.close);
    final settingsBloc = buildSettingsBloc(const SettingsEntity());
    addTearDown(settingsBloc.close);
    final sync = WorkspaceSyncService(ds);
    addTearDown(sync.dispose);

    const childKey = ValueKey('sync_listener_child');
    await tester.pumpWidget(
      host(
        collectionsBloc,
        settingsBloc,
        sync,
        child: const SizedBox.expand(key: childKey),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(childKey), findsOneWidget);
  });
}
