// A failed macOS bookmark cannot authorize a new folder at the old path.
// Exercise the listeners together using only in-memory folders and grants.
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/review_entry.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/review_service.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/review_bloc.dart';
import 'package:getman/features/collections/presentation/widgets/branch_chip.dart';
import 'package:getman/features/collections/presentation/widgets/branch_sync_listener.dart';
import 'package:getman/features/collections/presentation/widgets/review_changes_button.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_settings_tile.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_sync_listener.dart';
import 'package:getman/features/home/presentation/widgets/exit_flush_guard.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

const _path = '/synthetic/workspace';
const _settings = SettingsEntity(
  workspacePath: _path,
  workspaceBookmark: 'grant',
);
const _local = CollectionNodeEntity(id: 'local', name: 'Local');
const _other = CollectionNodeEntity(id: 'other', name: 'Other');
const _edit = AddFolder('Edit', id: 'edit');

class _Store extends Fake
    implements
        CollectionsRepository,
        CollectionLibraryRepository,
        SaveSettingsUseCase {
  List<CollectionNodeEntity> tree = [_local];
  CollectionLibrary library = const CollectionLibrary();
  SettingsEntity preferences = _settings;
  Completer<void>? loading;
  final events = <String>[];
  bool failPause = false;
  bool failPreferences = false;
  String? rejectedPath;
  Completer<void>? savingPreferences;

  @override
  Future<List<CollectionNodeEntity>> getCollections() async {
    await loading?.future;
    return tree;
  }

  @override
  Future<void> saveCollections(List<CollectionNodeEntity> collections) async {
    events.add('tree');
    tree = collections;
  }

  @override
  Future<CollectionLibrary> load() async => library;

  @override
  Future<void> save(CollectionLibrary next) async {
    events.add('pause ${next.workspacePaused}');
    if (failPause) throw const PersistenceFailure('synthetic');
    library = next;
  }

  @override
  Future<void> call(SettingsEntity settings) async {
    final gate = savingPreferences;
    if (gate != null && !gate.isCompleted) await gate.future;
    if (failPreferences ||
        (rejectedPath != null && settings.workspacePath == rejectedPath)) {
      throw const PersistenceFailure('synthetic');
    }
    preferences = settings;
  }
}

class _Folder extends Mock implements WorkspaceCollectionsDataSource;
class _Branches extends Mock implements BranchService;
class _Review extends Mock implements ReviewService;
class _Tabs extends Mock implements TabsBloc;

void main() {
  late _Store store;
  late _Folder folder;
  late _Branches branches;
  late _Review review;
  late CollectionsBloc collections;
  late SettingsBloc settings;
  late GitSyncBloc git;
  late WorkspaceSyncService sync;

  setUpAll(() => registerFallbackValue(<CollectionNodeEntity>[]));

  setUp(() {
    store = _Store();
    folder = _Folder();
    branches = _Branches();
    review = _Review();
    when(() => folder.read(any())).thenAnswer((_) async => [_other]);
    when(() => folder.write(any(), any())).thenAnswer((_) async {});
    when(() => folder.inspect(any()))
        .thenAnswer((_) async => (forest: [_other], revision: '1'));
    when(() => folder.checkExport(any(), any())).thenAnswer((_) async {});
    when(() => branches.preview(any()))
        .thenAnswer((_) async => BranchStatus.none);
    when(() => branches.status(any())).thenAnswer(
      (_) async =>
          const BranchStatus(isRepo: true, current: 'test', hasRemote: true),
    );
    when(() => branches.fetchInBackground(any())).thenAnswer((_) async {});
    when(() => review.review(any()))
        .thenAnswer((_) async => ReviewResult.empty);
  });

  Future<void> boot(
    WidgetTester tester, {
    bool failed = true,
    bool sidebar = false,
    bool notice = false,
  }) async {
    await tester.pumpWidget(const SizedBox.shrink());
    settings = SettingsBloc(
      saveSettingsUseCase: store,
      initialSettings: store.preferences,
    );
    addTearDown(settings.close);
    settings.add(
      WorkspaceAccessResolved(
        failed
            ? null
            : (
                path: store.preferences.workspacePath ?? _path,
                bookmark: store.preferences.workspaceBookmark ?? 'grant',
              ),
      ),
    );
    await settings.flushPendingSaves();
    collections = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(store),
      saveCollectionsUseCase: SaveCollectionsUseCase(store),
      library: store,
    );
    addTearDown(collections.close);
    sync = WorkspaceSyncService(folder, debounce: Duration.zero);
    addTearDown(sync.dispose);
    git = GitSyncBloc(service: branches);
    final reviews = ReviewBloc(service: review);
    addTearDown(reviews.close);
    final tabs = _Tabs();
    when(() => tabs.state).thenReturn(const TabsState());
    when(() => tabs.stream).thenAnswer((_) => const Stream.empty());
    when(tabs.flushPendingSaves).thenAnswer((_) async {});
    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider.value(value: sync),
          RepositoryProvider<BranchService>.value(value: branches),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: settings),
            BlocProvider.value(value: collections),
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider(create: (_) => git),
            BlocProvider.value(value: reviews),
          ],
          child: ExitFlushGuard(
            child: WorkspaceSyncListener(
              child: BranchSyncListener(
                child: MaterialApp(
                  theme: brutalistTheme(Brightness.light),
                  home: Scaffold(
                    body: Column(
                      children: [
                        if (sidebar) ...[
                          const BranchChip(),
                          const ReviewChangesButton(),
                        ],
                        if (notice)
                          const SaveFailureNotice()
                        else
                          const WorkspaceSettingsTile(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    collections.add(const LoadCollections());
    await tester.pump();
    await tester.pump(Duration.zero);
  }

  testWidgets(
    'a failed grant keeps the local tree instead of importing a replacement',
    (tester) async {
      await boot(tester);
      expect(collections.state.collections, [_local]);
      expect(store.tree, [_local]);
      expect(settings.state.settings, _settings);
      verifyNever(() => folder.read(any()));
      verifyNever(() => folder.write(any(), any()));
    },
  );

  testWidgets('an unresolved folder cannot bind Git without a sidebar', (
    tester,
  ) async {
    await boot(tester);
    expect(git.state.root, isNull);
  });

  testWidgets(
    'an unresolved folder cannot start Git or offer Reload',
    (tester) async {
      await boot(tester, sidebar: true);
      await tester.pump(kAutoFetchInterval);
      verifyNever(() => branches.status(any()));
      verifyNever(() => branches.fetchInBackground(any()));
      verifyNever(() => review.review(any()));
      expect(find.byKey(const ValueKey('branch_chip')), findsNothing);
      expect(find.byTooltip(english.connectWorkspace), findsOneWidget);
      expect(find.text(english.reloadDisk), findsNothing);
      expect(find.text(english.disconnect).hitTestable(), findsOneWidget);
      expect(find.text(english.chooseFolder).hitTestable(), findsOneWidget);
      expect(find.text(english.reconnect).hitTestable(), findsOneWidget);
      expect(find.text(_path), findsOneWidget);
    },
    skip: kIsWeb,
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final early in [false, true]) {
    testWidgets(
      'local edits survive recovered access on restart, early=$early',
      (tester) async {
        when(() => folder.read(any())).thenAnswer((_) async => [_local]);
        if (early) store.loading = Completer<void>();
        await boot(tester);
        collections.add(_edit);
        await tester.pump();
        store.loading?.complete();
        await tester.pump();
        await collections.flushPendingSaves();
        await sync.flushPending();
        expect(store.tree.map((e) => e.id), containsAll(['local', 'edit']));
        when(() => folder.read(any())).thenAnswer((_) async => [_other]);
        await boot(tester, failed: false);
        expect(
          collections.state.collections.map((e) => e.id),
          containsAll(['local', 'edit']),
        );
        expect(store.library.workspacePaused, isTrue);
        expect(sync.isPaused(_path), isTrue);
        verifyNever(() => folder.write(any(), any()));
        verifyNever(() => folder.read(any()));
      },
    );
  }

  testWidgets('without an edit a recovered grant can import as usual', (
    tester,
  ) async {
    when(() => folder.read(any())).thenAnswer((_) async => [_local]);
    await boot(tester);
    await collections.flushPendingSaves();
    expect(store.library.workspacePaused, isFalse);
    expect(store.events, isEmpty);
    when(() => folder.read(any())).thenAnswer((_) async => [_other]);
    await boot(tester, failed: false);
    expect(collections.state.collections, [_other]);
    verify(() => folder.read(_path)).called(1);
  });

  testWidgets('a legacy folder without a bookmark keeps its normal mirror', (
    tester,
  ) async {
    store.preferences = const SettingsEntity(workspacePath: _path);
    await boot(tester);
    expect(collections.state.collections, [_other]);
    expect(git.state.root, _path);
    collections.add(_edit);
    await tester.pump();
    await collections.flushPendingSaves();
    expect(await sync.flushPending(), isTrue);
    verify(() => folder.write(_path, store.tree)).called(1);
    expect(store.library.workspacePaused, isFalse);
  });

  testWidgets('an immediate import saves the pause first, even on retry', (
    tester,
  ) async {
    when(() => folder.read(any())).thenAnswer((_) async => [_local]);
    await boot(tester);
    store.failPause = true;
    final saved = Completer<bool>();
    collections.add(ImportCollections(const [_other], saved: saved));
    await tester.pump();
    expect(await saved.future, isFalse);
    expect(store.events, ['pause true']);
    expect(store.tree, [_local]);
    expect(collections.state.saveFailed, isTrue);
    store.failPause = false;
    await collections.flushPendingSaves();
    expect(store.events, ['pause true', 'pause true', 'tree']);
    expect(store.tree, containsAll([_local, _other]));
    verifyNever(() => folder.write(any(), any()));
  });

  testWidgets(
    'deleting and undoing preserves the pause through a second failure',
    (tester) async {
      when(() => folder.read(any())).thenAnswer((_) async => [_local]);
      await boot(tester);
      final undo = Completer<RestoreNodeSubtree?>();
      collections.add(DeleteNode(_local.id, undo: undo));
      await tester.pump();
      expect(store.events.take(2), ['pause true', 'tree']);
      collections.add((await undo.future)!);
      await tester.pump();
      await collections.flushPendingSaves();
      expect(store.library.workspacePaused, isTrue);
      expect(store.tree, [_local]);
      await boot(tester);
      expect(store.library.workspacePaused, isTrue);
      expect(collections.state.collections, [_local]);
      verifyNever(() => folder.read(any()));
      verifyNever(() => folder.write(any(), any()));
    },
  );

  testWidgets('an edit is never mirrored through the lost grant', (
    tester,
  ) async {
    when(() => folder.read(any())).thenAnswer((_) async => [_local]);
    await boot(tester);
    collections.add(_edit);
    await tester.pump();
    await collections.flushPendingSaves();
    await sync.flushPending();
    verifyNever(() => folder.write(any(), any()));
  });

  group('durable disconnect', () {
    for (final failedGrant in [false, true]) {
      testWidgets(
        'restart preserves edits on settings failure, denied=$failedGrant',
        (tester) async {
          store.library = const CollectionLibrary(workspacePaused: true);
          await boot(tester, failed: failedGrant, notice: true);
          expect(sync.isPaused(_path), isTrue);
          store.failPreferences = true;
          settings.add(const UpdateWorkspacePath(null));
          await tester.pump(Duration.zero);
          expect(settings.state.saveFailed, isTrue);
          expect(settings.state.activeWorkspacePath, isNull);
          expect(git.state.root, isNull);
          expect(store.preferences, _settings);
          expect(
            find.text(english.persistenceSettings).hitTestable(),
            findsOneWidget,
          );
          expect(find.text(english.persistenceReload), findsNothing);
          collections.add(_edit);
          await tester.pump();
          await collections.flushPendingSaves();
          expect(store.tree.map((n) => n.id), contains('edit'));
          await expectLater(
            ExitFlushGuard.beforeUpdate(
              tester.element(find.byType(SaveFailureNotice)),
            ),
            throwsA(isA<PersistenceFailure>()),
          );
          // Simulate a restart with only the successfully committed records.
          await boot(tester, failed: false);
          expect(
            collections.state.collections.map((n) => n.id),
            containsAll(['edit', 'local']),
          );
          expect(sync.isPaused(_path), isTrue);
          expect(store.library.workspacePaused, isTrue);
          verifyNever(() => folder.read(any()));
          verifyNever(() => folder.write(any(), any()));
        },
      );
    }

    for (final paused in [false, true]) {
      testWidgets(
        'a slow settings write protects interim edits, paused=$paused',
        (tester) async {
          store.library = CollectionLibrary(workspacePaused: paused);
          when(() => folder.read(any())).thenAnswer((_) async => [_local]);
          await boot(tester, failed: false);
          final gate = store.savingPreferences = Completer<void>();
          settings.add(const UpdateWorkspacePath(null));
          await tester.pump(Duration.zero);
          final opening = collections.state.workspaceOpening;
          try {
            expect(git.state.root, isNull);
            expect(settings.state.saveFailed, isFalse);
            expect(store.preferences, _settings);
            if (paused) expect(store.library.workspacePaused, isTrue);
            collections.add(const ImportCollections([_other]));
            await tester.pump();
            await collections.flushPendingSaves();
            expect(store.tree, containsAll([_local, _other]));
            expect(store.library.workspacePaused, isTrue);
            expect(store.events, isNot(contains('pause false')));
            verifyNever(() => folder.write(any(), any()));
          } finally {
            gate.complete();
          }
          await settings.flushPendingSaves();
          await collections.flushPendingSaves();
          expect(store.preferences.workspacePath, isNull);
          expect(store.library.workspacePaused, isFalse);
          expect(collections.state.workspaceOpening, same(opening));
          collections.add(_edit);
          await collections.flushPendingSaves();
          expect(store.library.workspacePaused, isFalse);
        },
      );
    }

    testWidgets('an edit queued alongside Disconnect survives a failure', (
      tester,
    ) async {
      when(() => folder.read(any())).thenAnswer((_) async => [_local]);
      await boot(tester, failed: false);
      store.failPreferences = true;
      settings.add(const UpdateWorkspacePath(null));
      collections.add(_edit);
      await tester.pump(Duration.zero);
      await collections.flushPendingSaves();
      expect(store.tree.map((n) => n.id), contains('edit'));
      expect(store.library.workspacePaused, isTrue);
      verifyNever(() => folder.write(any(), any()));
    });

    testWidgets('a newer pause survives confirmation of the new folder', (
      tester,
    ) async {
      const path = '/synthetic/new';
      store.library = const CollectionLibrary(workspacePaused: true);
      await boot(tester, failed: false);
      store.failPreferences = true;
      settings.add(const UpdateWorkspacePath(null));
      await tester.pump(Duration.zero);
      expect(settings.state.saveFailed, isTrue);
      final gate = store.savingPreferences = Completer<void>();
      try {
        settings.add(const UpdateWorkspacePath(path, bookmark: 'new'));
        await tester.pump(Duration.zero);
        sync.pauseWorkspace(path);
        store.failPreferences = false;
      } finally {
        gate.complete();
      }
      await settings.flushPendingSaves();
      await collections.flushPendingSaves();
      expect(store.preferences.workspacePath, path);
      expect(store.library.workspacePaused, isTrue);
      expect(sync.isPaused(path), isTrue);
      sync.acceptReload(path);
      await collections.flushPendingSaves();
      expect(store.library.workspacePaused, isFalse);
      collections.add(_edit);
      await collections.flushPendingSaves();
      expect(store.library.workspacePaused, isFalse);
      expect(await sync.flushPending(), isTrue);
      verify(() => folder.write(path, store.tree)).called(1);
      verifyNever(() => folder.write(_path, any()));
    });

    testWidgets('a pending mirror stays local when disconnect fails', (
      tester,
    ) async {
      when(() => folder.read(any())).thenAnswer((_) async => [_local]);
      await boot(tester, failed: false);
      store.failPreferences = true;
      collections.add(_edit);
      await tester.pump();
      settings.add(const UpdateWorkspacePath(null));
      await tester.pump();
      await collections.flushPendingSaves();
      await sync.flushPending();
      expect(store.tree.map((n) => n.id), contains('edit'));
      expect(store.library.workspacePaused, isTrue);
      verifyNever(() => folder.write(any(), any()));
    });
  });

  if (kIsWeb) return;
  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  group('switch folder', () {
    const next = '/synthetic/new';
    const last = '/synthetic/last';
    const finalNode = CollectionNodeEntity(id: 'last', name: 'Last');

    Future<void> choose(
      WidgetTester tester,
      String path,
      List<CollectionNodeEntity> tree,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('getman/workspace_bookmark'),
        (call) async {
          expect(call.method, 'pickDirectory');
          return {'path': path, 'bookmark': 'new grant for $path'};
        },
      );
      when(() => folder.inspect(path))
          .thenAnswer((_) async => (forest: tree, revision: '1'));
      await tester.tap(find.text(english.chooseFolder).hitTestable());
      await tester.pumpAndSettle();
      final action = tree.isEmpty ? english.exportAction : english.importAction;
      await tester.tap(find.text(action).hitTestable());
      await tester.pumpAndSettle();
      expect(settings.state.activeWorkspacePath, path);
      if (!store.failPause) await collections.flushPendingSaves();
    }

    setUp(() {
      when(() => folder.read(_path)).thenAnswer((_) async => [_local]);
    });

    for (final paused in [false, true]) {
      testWidgets('failed preference cannot undo an import, paused=$paused', (
        tester,
      ) async {
        store.library = CollectionLibrary(workspacePaused: paused);
        await boot(tester, failed: false);
        store.failPreferences = true;
        await choose(tester, next, [_other]);
        expect(settings.state.saveFailed, isTrue);
        expect(store.preferences, _settings);
        expect(store.tree, [_other]);
        await boot(tester, failed: false);
        expect(collections.state.collections, [_other]);
        expect(sync.isPaused(_path), isTrue);
        expect(store.events, isNot(contains('pause false')));
        if (!paused) expect(store.events.take(2), ['pause true', 'tree']);
        verifyNever(() => folder.write(any(), any()));
      }, variant: macOS);
    }

    testWidgets('failed preference protects the first edit after export', (
      tester,
    ) async {
      await boot(tester, failed: false);
      store.failPreferences = true;
      await choose(tester, next, []);
      verify(() => folder.write(next, [_local])).called(1);
      collections.add(_edit);
      await collections.flushPendingSaves();
      expect(await sync.flushPending(), isTrue);
      verify(() => folder.write(next, store.tree)).called(1);
      expect(store.preferences, _settings);
      await boot(tester, failed: false);
      expect(collections.state.collections.map((n) => n.id), contains('edit'));
      expect(sync.isPaused(_path), isTrue);
      verifyNever(() => folder.write(_path, any()));
    }, variant: macOS);

    testWidgets('a new grant at the same address is protected until Retry', (
      tester,
    ) async {
      await boot(tester, failed: false);
      store.failPreferences = true;
      await choose(tester, _path, [_other]);
      expect(store.preferences, _settings);
      expect(store.library.workspacePaused, isTrue);
      expect(store.events.take(2), ['pause true', 'tree']);
      store.failPreferences = false;
      await settings.flushPendingSaves();
      await collections.flushPendingSaves();
      expect(store.preferences.workspaceBookmark, 'new grant for $_path');
      expect(store.library.workspacePaused, isFalse);
      expect(store.tree, [_other]);
      verifyNever(() => folder.write(any(), any()));
    }, variant: macOS);

    testWidgets(
      'a failed local pause leaves the original tree safe for Retry',
      (tester) async {
        await boot(tester, failed: false);
        store
          ..failPause = true
          ..failPreferences = true;
        await choose(tester, next, [_other]);
        expect(store.preferences, _settings);
        expect(store.tree, [_local]);
        expect(store.events, everyElement('pause true'));
        expect(collections.state.saveFailed, isTrue);
        expect(sync.isPaused(next), isTrue);
        store.failPause = false;
        await collections.flushPendingSaves();
        expect(store.tree, [_other]);
        expect(store.library.workspacePaused, isTrue);
        store.failPreferences = false;
        await settings.flushPendingSaves();
        await collections.flushPendingSaves();
        expect(store.preferences.workspacePath, next);
        expect(store.library.workspacePaused, isTrue);
        expect(sync.isPaused(next), isTrue);
        verifyNever(() => folder.write(any(), any()));
      },
      variant: macOS,
    );

    testWidgets(
      'export at the same address keeps a paused copy through failure',
      (tester) async {
        store.library = const CollectionLibrary(workspacePaused: true);
        await boot(tester);
        collections.add(_edit);
        await collections.flushPendingSaves();
        store.failPreferences = true;
        await choose(tester, _path, []);
        verify(() => folder.write(_path, store.tree)).called(1);
        expect(store.preferences, _settings);
        await boot(tester, failed: false);
        expect(
          collections.state.collections.map((n) => n.id),
          contains('edit'),
        );
        expect(store.events, isNot(contains('pause false')));
        expect(sync.isPaused(_path), isTrue);
      },
      variant: macOS,
    );

    testWidgets(
      'a failed new export stays paused when the preference recovers',
      (tester) async {
        store.library = const CollectionLibrary(workspacePaused: true);
        await boot(tester, failed: false);
        store.failPreferences = true;
        when(() => folder.write(next, any()))
            .thenThrow(const PersistenceFailure('synthetic'));
        await choose(tester, next, []);
        expect(sync.issue.value, WorkspaceMirrorIssue.write);
        store.failPreferences = false;
        await settings.flushPendingSaves();
        await collections.flushPendingSaves();
        expect(store.preferences.workspacePath, next);
        expect(store.library.workspacePaused, isTrue);
        expect(sync.issue.value, WorkspaceMirrorIssue.write);
        when(() => folder.write(next, any())).thenAnswer((_) async {});
        sync.retryMirror(next, collections.state.collections);
        expect(await sync.flushPending(), isTrue);
        await collections.flushPendingSaves();
        expect(store.library.workspacePaused, isFalse);
        verifyNever(() => folder.write(_path, any()));
      },
      variant: macOS,
    );

    testWidgets('old save finishes during the next import handoff', (
      tester,
    ) async {
      await boot(tester, failed: false);
      final first = store.savingPreferences = Completer<void>();
      store.rejectedPath = last;
      final loaded = collections.stream.listen((state) {
        if (state.collections.contains(finalNode) && !first.isCompleted) {
          first.complete();
        }
      });
      addTearDown(loaded.cancel);
      try {
        await choose(tester, next, [_other]);
        await choose(tester, last, [finalNode]);
      } finally {
        if (!first.isCompleted) first.complete();
        await tester.pump(Duration.zero);
      }
      expect(settings.state.saveFailed, isTrue);
      expect(store.preferences.workspacePath, next);
      expect(store.tree, [finalNode]);
      expect(store.events, isNot(contains('pause false')));
      await boot(tester, failed: false);
      expect(collections.state.collections, [finalNode]);
      expect(sync.isPaused(next), isTrue);
      verifyNever(() => folder.read(next));
      verifyNever(() => folder.write(any(), any()));
    }, variant: macOS);

    testWidgets('a successful older choice cannot unprotect a newer import', (
      tester,
    ) async {
      await boot(tester, failed: false);
      final first = store.savingPreferences = Completer<void>();
      final second = Completer<void>();
      try {
        await choose(tester, next, [_other]);
        await choose(tester, last, [finalNode]);
        store.savingPreferences = second;
        first.complete();
        await tester.pump(Duration.zero);
        expect(store.preferences.workspacePath, next);
        expect(store.tree, [finalNode]);
        expect(store.library.workspacePaused, isTrue);
        expect(store.events, isNot(contains('pause false')));
        store.failPreferences = true;
      } finally {
        if (!first.isCompleted) first.complete();
        second.complete();
      }
      await tester.pump(Duration.zero);
      expect(settings.state.saveFailed, isTrue);
      await boot(tester, failed: false);
      expect(collections.state.collections, [finalNode]);
      expect(sync.isPaused(next), isTrue);
      verifyNever(() => folder.read(next));
      verifyNever(() => folder.write(any(), any()));
    }, variant: macOS);
  });

  testWidgets('durable disconnect survives closing Settings and Retry', (
    tester,
  ) async {
    store.library = const CollectionLibrary(workspacePaused: true);
    await boot(tester, failed: false, notice: true);
    Future<void> preferences() async {
      unawaited(
        SettingsDialog.show(
          tester.element(find.byType(SaveFailureNotice)),
          initialTab: SettingsTab.workspace,
        ),
      );
      await tester.pumpAndSettle();
    }

    await preferences();
    store.failPreferences = true;
    await tester.tap(find.text(english.disconnect).hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.close).hitTestable());
    await tester.pumpAndSettle();
    collections.add(_edit);
    await collections.flushPendingSaves();
    await preferences();
    expect(find.text(english.noWorkspace).hitTestable(), findsOneWidget);
    expect(
      find.text(english.persistenceSettings).hitTestable(),
      findsOneWidget,
    );
    expect(store.library.workspacePaused, isTrue);
    store.failPreferences = false;
    await tester.tap(find.text(english.persistenceRetry).hitTestable());
    await tester.pumpAndSettle();
    expect(store.preferences.workspacePath, isNull);
    expect(store.library.workspacePaused, isFalse);
    expect(find.text(english.persistenceRetry), findsNothing);
    await boot(tester, failed: false);
    expect(collections.state.collections.map((n) => n.id), contains('edit'));
    verifyNever(() => folder.read(any()));
    verifyNever(() => folder.write(any(), any()));
  }, variant: macOS);

  testWidgets('durable disconnect waits for a queued reconnection', (
    tester,
  ) async {
    const path = '/synthetic/new';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('getman/workspace_bookmark'),
      (call) async {
        expect(call.method, 'pickDirectory');
        return {'path': path, 'bookmark': 'new'};
      },
    );
    store.library = const CollectionLibrary(workspacePaused: true);
    await boot(tester, failed: false);
    final first = store.savingPreferences = Completer<void>();
    final second = Completer<void>();
    try {
      await tester.tap(find.text(english.disconnect).hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text(english.chooseFolder).hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text(english.importAction).hitTestable());
      await tester.pumpAndSettle();
      expect(store.tree, [_other]);
      expect(settings.state.activeWorkspacePath, path);
      store
        ..savingPreferences = second
        ..failPreferences = true;
      first.complete();
      await tester.pump(Duration.zero);
      expect(store.preferences, _settings);
      expect(store.library.workspacePaused, isTrue);
      expect(store.events, isNot(contains('pause false')));
      expect(settings.state.saveFailed, isFalse);
      store.failPreferences = false;
    } finally {
      if (!first.isCompleted) first.complete();
      second.complete();
    }
    await settings.flushPendingSaves();
    await collections.flushPendingSaves();
    expect(store.preferences.workspacePath, path);
    expect(store.library.workspacePaused, isFalse);
    expect(git.state.root, path);
    collections.add(_edit);
    await collections.flushPendingSaves();
    expect(await sync.flushPending(), isTrue);
    expect(store.library.workspacePaused, isFalse);
    verify(() => folder.write(path, store.tree)).called(1);
    verifyNever(() => folder.write(_path, any()));
  }, variant: macOS);

  testWidgets('disconnect clears an old pause without touching the folder', (
    tester,
  ) async {
    store.library = const CollectionLibrary(workspacePaused: true);
    await boot(tester);
    expect(store.library.workspacePaused, isTrue);
    await tester.tap(find.text(english.disconnect).hitTestable());
    await tester.pump();
    await settings.flushPendingSaves();
    await collections.flushPendingSaves();
    expect(store.preferences.workspacePath, isNull);
    expect(store.preferences.workspaceBookmark, isNull);
    expect(store.library.workspacePaused, isFalse);
    expect(sync.issue.value, isNull);
    collections.add(_edit);
    await collections.flushPendingSaves();
    expect(store.library.workspacePaused, isFalse);
    verifyNever(() => folder.read(any()));
    verifyNever(() => folder.write(any(), any()));
  }, variant: macOS);

  testWidgets('the passive pause offers a picker and allows a safe exit', (
    tester,
  ) async {
    var picks = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('getman/workspace_bookmark'),
      (call) async {
        expect(call.method, 'pickDirectory');
        picks++;
        return null;
      },
    );
    await boot(tester, notice: true);
    expect(find.text(english.persistenceReload), findsNothing);
    collections.add(_edit);
    await tester.pump(Duration.zero);
    expect(sync.isPaused(_path), isTrue);
    expect(find.text(english.persistenceReload), findsOneWidget);
    expect(find.text(english.persistenceReload).hitTestable(), findsOneWidget);
    expect(find.text(english.reloadDisk), findsNothing);
    expect(find.text(_path), findsNothing);
    await tester.tap(find.text(english.chooseFolder).hitTestable());
    await tester.pumpAndSettle();
    expect(picks, 1);
    expect(find.text(english.persistenceReload).hitTestable(), findsOneWidget);
    await ExitFlushGuard.beforeUpdate(
      tester.element(find.byType(SaveFailureNotice)),
    );
    expect(store.library.workspacePaused, isTrue);
    expect(store.tree, contains(_local));
    expect(store.preferences, _settings);
    verifyNever(() => folder.read(any()));
    verifyNever(() => folder.write(any(), any()));
  }, variant: macOS);

  for (final importing in [true, false]) {
    for (final editing in [true, false]) {
      testWidgets(
        'same path needs approval, import=$importing, local edit=$editing',
        (tester) async {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('getman/workspace_bookmark'),
            (call) async {
              expect(call.method, 'pickDirectory');
              return {'path': _path, 'bookmark': 'grant'};
            },
          );
          when(() => folder.inspect(_path)).thenAnswer(
            (_) async => (
              forest: importing ? [_other] : <CollectionNodeEntity>[],
              revision: '1',
            ),
          );
          await boot(tester, sidebar: true);
          if (editing) {
            collections.add(_edit);
            await tester.pump();
            await collections.flushPendingSaves();
          }
          final opening = collections.state.workspaceOpening;
          Future<void> choose(String action) async {
            await tester.tap(find.text(english.chooseFolder).hitTestable());
            await tester.pumpAndSettle();
            await tester.tap(find.text(action).hitTestable());
            await tester.pumpAndSettle();
          }

          await choose(english.cancel);
          expect(store.tree, contains(_local));
          expect(store.library.workspacePaused, editing);
          expect(git.state.root, isNull);
          expect(find.text(english.reconnect).hitTestable(), findsOneWidget);
          verifyNever(() => review.review(any()));
          verifyNever(() => branches.status(any()));
          verifyNever(() => folder.read(any()));
          verifyNever(() => folder.write(any(), any()));
          await choose(importing ? english.importAction : english.exportAction);
          await collections.flushPendingSaves();
          expect(settings.state.workspaceAccessFailed, isFalse);
          expect(settings.state.settings, _settings);
          expect(find.text(english.reconnect), findsNothing);
          expect(find.text(english.reloadDisk).hitTestable(), findsOneWidget);
          expect(sync.issue.value, isNull);
          expect(store.library.workspacePaused, isFalse);
          expect(collections.state.workspaceOpening, isNot(same(opening)));
          expect(git.state.root, _path);
          expect(find.byKey(const ValueKey('branch_chip')), findsOneWidget);
          verify(() => review.review(_path)).called(greaterThanOrEqualTo(1));
          verify(() => branches.fetchInBackground(_path)).called(1);
          if (importing) {
            expect(store.tree, [_other]);
            verifyNever(() => folder.write(any(), any()));
          } else {
            expect(store.tree, contains(_local));
            verify(() => folder.write(_path, store.tree)).called(1);
          }
          collections.add(const AddFolder('After'));
          await tester.pump();
          await collections.flushPendingSaves();
          expect(await sync.flushPending(), isTrue);
          expect(store.library.workspacePaused, isFalse);
          verify(() => folder.write(_path, store.tree)).called(1);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        variant: macOS,
      );
    }
  }
}
