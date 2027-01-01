// Widget tests for BranchSyncListener:
// - a bumped GitSyncState.reloadToken re-reads the forest from disk and pushes
//   it into CollectionsBloc (git rewrote the files underneath the app).
// - an unchanged reloadToken does not touch the disk.
// - the reload does NOT bounce straight back out as a mirror write (the
//   reload → mirror → reload feedback loop), because the reload runs with
//   WorkspaceSyncService mirroring suspended.
// - an edit made *during* the reload's (slow) disk read is never mirrored: the
//   read runs inside the suspension, so the old branch's forest — still in
//   Hive until the read lands — can never be written onto the new branch.

import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/git/git_service.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_state.dart';
import 'package:getman/features/collections/presentation/widgets/branch_sync_listener.dart';
import 'package:getman/features/collections/presentation/widgets/delete_node_with_undo.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_sync_listener.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';

class _MockBranchService extends Mock implements BranchService;

class _MockGitSyncBloc extends MockBloc<GitSyncEvent, GitSyncState>
    implements GitSyncBloc;

class _MockCollectionsBloc extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;

class _MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class _MockDataSource extends Mock implements WorkspaceCollectionsDataSource;

class _MockCollectionsRepository extends Mock implements CollectionsRepository;

class _MockSaveSettingsUseCase extends Mock implements SaveSettingsUseCase;

class _FakeCollectionsEvent extends Fake implements CollectionsEvent;

void main() {
  const root = '/ws';
  const node = CollectionNodeEntity(
    id: 'n',
    name: 'From disk',
    isFolder: false,
    config: HttpRequestConfigEntity(id: 'n'),
  );

  late _MockDataSource ds;
  late _MockSaveSettingsUseCase saveSettings;

  setUpAll(() {
    registerFallbackValue(_FakeCollectionsEvent());
    registerFallbackValue(<CollectionNodeEntity>[]);
    registerFallbackValue(const SettingsEntity());
  });

  setUp(() {
    ds = _MockDataSource();
    saveSettings = _MockSaveSettingsUseCase();
    when(() => ds.read(root)).thenAnswer((_) async => const [node]);
    when(() => ds.write(any(), any())).thenAnswer((_) async {});
    when(() => saveSettings(any())).thenAnswer((_) async {});
  });

  SettingsBloc buildSettingsBloc({String? path = root}) => SettingsBloc(
    saveSettingsUseCase: saveSettings,
    initialSettings: SettingsEntity(workspacePath: path),
  );

  Widget host({
    required GitSyncBloc gitSync,
    required CollectionsBloc collections,
    required SettingsBloc settings,
    required WorkspaceSyncService sync,
    bool withMirroring = false,
  }) {
    if (collections is _MockCollectionsBloc) {
      when(() => collections.isClosed).thenReturn(false);
      when(() => collections.add(any())).thenAnswer((call) {
        final event = call.positionalArguments.single;
        if (event is ReplaceCollections) {
          final updated = CollectionsState(collections: event.rootNodes);
          when(() => collections.state).thenReturn(updated);
          event.applied?.complete(updated.collections);
        }
      });
    }
    const listener = BranchSyncListener(child: Scaffold());
    // BranchSyncListener reads TabsBloc to refresh open tabs after a reload;
    // an empty panels state makes that a no-op for these collection-focused
    // tests (the tab-refresh logic is unit-tested separately below).
    final tabs = _MockTabsBloc();
    when(() => tabs.state).thenReturn(const TabsState());
    return MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: RepositoryProvider<WorkspaceSyncService>.value(
        value: sync,
        child: MultiBlocProvider(
          providers: [
            BlocProvider<GitSyncBloc>.value(value: gitSync),
            BlocProvider<CollectionsBloc>.value(value: collections),
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabs),
          ],
          child: withMirroring
              // The real mirroring listener sits above in main.dart — this is
              // the pairing that can loop reload → mirror → reload.
              ? const WorkspaceSyncListener(child: listener)
              : listener,
        ),
      ),
    );
  }

  testWidgets('a bumped reloadToken reloads the tree from disk', (
    tester,
  ) async {
    final gitSync = _MockGitSyncBloc();
    final collections = _MockCollectionsBloc();
    final settings = buildSettingsBloc();
    addTearDown(settings.close);
    final sync = WorkspaceSyncService(ds);
    addTearDown(sync.dispose);

    when(() => collections.state).thenReturn(CollectionsState());
    whenListen(
      gitSync,
      Stream<GitSyncState>.fromIterable([
        const GitSyncState(status: GitSyncStatus.ready),
        const GitSyncState(
          root: root,
          status: GitSyncStatus.ready,
          reloadToken: 1,
        ),
      ]),
      initialState: const GitSyncState(),
    );

    await tester.pumpWidget(
      host(
        gitSync: gitSync,
        collections: collections,
        settings: settings,
        sync: sync,
      ),
    );
    await tester.pumpAndSettle();

    final captured = verify(() => collections.add(captureAny())).captured
        .whereType<ReplaceCollections>()
        .toList();
    expect(captured, hasLength(1));
    expect(captured.single.rootNodes.single.name, 'From disk');
  });

  testWidgets('an unchanged reloadToken does not reload', (tester) async {
    final gitSync = _MockGitSyncBloc();
    final collections = _MockCollectionsBloc();
    final settings = buildSettingsBloc();
    addTearDown(settings.close);
    final sync = WorkspaceSyncService(ds);
    addTearDown(sync.dispose);

    when(() => collections.state).thenReturn(CollectionsState());
    whenListen(
      gitSync,
      Stream<GitSyncState>.fromIterable([
        const GitSyncState(status: GitSyncStatus.busy),
        const GitSyncState(status: GitSyncStatus.ready),
      ]),
      initialState: const GitSyncState(),
    );

    await tester.pumpWidget(
      host(
        gitSync: gitSync,
        collections: collections,
        settings: settings,
        sync: sync,
      ),
    );
    await tester.pumpAndSettle();

    verifyNever(() => ds.read(any()));
  });

  testWidgets('no workspace path configured: no reload', (tester) async {
    final gitSync = _MockGitSyncBloc();
    final collections = _MockCollectionsBloc();
    final settings = buildSettingsBloc(path: null);
    addTearDown(settings.close);
    final sync = WorkspaceSyncService(ds);
    addTearDown(sync.dispose);

    when(() => collections.state).thenReturn(CollectionsState());
    whenListen(
      gitSync,
      Stream<GitSyncState>.fromIterable([
        const GitSyncState(
          root: root,
          status: GitSyncStatus.ready,
          reloadToken: 1,
        ),
      ]),
      initialState: const GitSyncState(),
    );

    await tester.pumpWidget(
      host(
        gitSync: gitSync,
        collections: collections,
        settings: settings,
        sync: sync,
      ),
    );
    await tester.pumpAndSettle();

    verifyNever(() => ds.read(any()));
    verifyNever(() => collections.add(any()));
  });

  testWidgets('Git reload retires an earlier Undo without mirroring it', (
    tester,
  ) async {
    const prior = CollectionNodeEntity(
      id: 'prior',
      name: 'Old branch',
      isFolder: false,
      config: HttpRequestConfigEntity(id: 'prior'),
    );
    final repo = _MockCollectionsRepository();
    when(repo.getCollections).thenAnswer((_) async => const [prior]);
    when(() => repo.saveCollections(any())).thenAnswer((_) async {});
    when(() => ds.read(root)).thenAnswer((_) async => const [prior]);
    final collections = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(repo),
      saveCollectionsUseCase: SaveCollectionsUseCase(repo),
    );
    addTearDown(collections.close);
    final service = _MockBranchService();
    when(() => service.status(any()))
        .thenAnswer((_) async => BranchStatus.none);
    final git = GitSyncBloc(service: service);
    addTearDown(git.close);
    final settings = buildSettingsBloc();
    addTearDown(settings.close);
    final sync = WorkspaceSyncService(ds);
    addTearDown(sync.dispose);

    await tester.pumpWidget(
      host(
        gitSync: git,
        collections: collections,
        settings: settings,
        sync: sync,
        withMirroring: true,
      ),
    );
    collections.add(const LoadCollections());
    await tester.pumpAndSettle();
    deleteNodeWithUndo(tester.element(find.byType(Scaffold)), prior);
    await tester.pumpAndSettle();
    expect(await sync.flushPending(), isTrue);
    verify(() => ds.write(root, [])).called(1);
    final old = tester.widget<SnackBarAction>(find.byType(SnackBarAction));

    when(() => ds.read(root)).thenAnswer((_) async => const [node]);
    git.add(const ConflictsResolved(root));
    await tester.pumpAndSettle();
    expect(collections.state.collections, [node]);
    expect(find.byType(SnackBarAction), findsNothing);
    old.onPressed();
    await tester.pump();
    expect(collections.state.collections, [node]);
    expect(await sync.flushPending(), isTrue);
    verifyNever(() => ds.write(any(), any()));
  });

  testWidgets('the reload does not mirror the forest it just read', (
    tester,
  ) async {
    final repo = _MockCollectionsRepository();
    when(repo.getCollections).thenAnswer((_) async => const []);
    when(() => repo.saveCollections(any())).thenAnswer((_) async {});

    final gitSync = _MockGitSyncBloc();
    final collections = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(repo),
      saveCollectionsUseCase: SaveCollectionsUseCase(repo),
      saveDebounce: const Duration(milliseconds: 5),
    );
    addTearDown(collections.close);
    final settings = buildSettingsBloc();
    addTearDown(settings.close);
    final sync = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 20),
    );
    addTearDown(sync.dispose);

    whenListen(
      gitSync,
      Stream<GitSyncState>.fromIterable([
        const GitSyncState(
          root: root,
          status: GitSyncStatus.ready,
          reloadToken: 1,
        ),
      ]),
      initialState: const GitSyncState(),
    );

    await tester.pumpWidget(
      host(
        gitSync: gitSync,
        collections: collections,
        settings: settings,
        sync: sync,
        withMirroring: true,
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    // The tree came *from* disk — mirroring it back would rewrite the files
    // git just checked out (and, worse, re-arm the loop).
    verifyNever(() => ds.write(any(), any()));
    expect(collections.state.collections.single.name, 'From disk');

    // ...and mirroring is live again afterwards: a genuine user edit still
    // reaches disk (the gate must not wedge mirroring off).
    collections.add(
      const ReplaceCollections([CollectionNodeEntity(id: 'f', name: 'Edited')]),
    );
    await tester.pump(const Duration(milliseconds: 200));

    verify(() => ds.write(root, any())).called(1);
  });

  testWidgets('an edit made DURING the reload read is never mirrored', (
    tester,
  ) async {
    // The window this closes: git has already rewritten the working tree, so
    // GitBranchService has resumed mirroring — but Hive still holds the OLD
    // branch's forest until the read lands. `read` walks the whole workspace
    // (slow on a big tree / cold FS), and an edit made while it runs would arm
    // a mirror of the old-branch forest that fires onto the NEW branch.
    // The read must therefore run INSIDE the suspension.
    final gate = Completer<void>();
    when(() => ds.read(root)).thenAnswer((_) async {
      await gate.future;
      return const [node];
    });
    // Recorded in the stub rather than via `captured`: mocktail's `verify`
    // fails outright on zero calls, which is exactly the passing case here.
    final written = <CollectionNodeEntity>[];
    when(() => ds.write(any(), any())).thenAnswer((invocation) async {
      written.addAll(
        invocation.positionalArguments[1] as List<CollectionNodeEntity>,
      );
    });

    final repo = _MockCollectionsRepository();
    when(repo.getCollections).thenAnswer((_) async => const []);
    when(() => repo.saveCollections(any())).thenAnswer((_) async {});

    final gitSync = _MockGitSyncBloc();
    final collections = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(repo),
      saveCollectionsUseCase: SaveCollectionsUseCase(repo),
      saveDebounce: const Duration(milliseconds: 5),
    );
    addTearDown(collections.close);
    final settings = buildSettingsBloc();
    addTearDown(settings.close);
    // Debounce well inside the read: the mirror would fire mid-read.
    final sync = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 20),
    );
    addTearDown(sync.dispose);

    whenListen(
      gitSync,
      Stream<GitSyncState>.fromIterable([
        const GitSyncState(
          root: root,
          status: GitSyncStatus.ready,
          reloadToken: 1,
        ),
      ]),
      initialState: const GitSyncState(),
    );

    await tester.pumpWidget(
      host(
        gitSync: gitSync,
        collections: collections,
        settings: settings,
        sync: sync,
        withMirroring: true,
      ),
    );
    // The reload is now blocked on `ds.read`. The user edits a request.
    await tester.pump();
    collections.add(
      const ReplaceCollections([
        CollectionNodeEntity(id: 'old', name: 'Old branch edit'),
      ]),
    );
    // Long enough for the mirror debounce to fire, if it were armed at all.
    await tester.pump(const Duration(milliseconds: 100));
    expect(sync.issue.value, WorkspaceMirrorIssue.reload);
    expect(collections.state.library.workspacePaused, isTrue);

    gate.complete();
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      written.map((n) => n.name),
      isNot(contains('Old branch edit')),
      reason: "the old branch's forest was mirrored onto the new branch",
    );
    expect(collections.state.collections.single.name, 'Old branch edit');
    expect(settings.state.settings.workspacePath, root);
    expect(sync.issue.value, WorkspaceMirrorIssue.reload);
    expect(collections.state.library.workspacePaused, isTrue);
  });

  group('workspace identity without the branch chip', () {
    const other = '/other';
    late _MockBranchService service;
    late GitSyncBloc git;
    late _MockCollectionsBloc collections;
    late SettingsBloc settings;
    late WorkspaceSyncService sync;

    void setupSession() {
      service = _MockBranchService();
      when(() => service.status(any()))
          .thenAnswer((_) async => BranchStatus.none);
      git = GitSyncBloc(service: service);
      addTearDown(git.close);
      settings = buildSettingsBloc();
      addTearDown(settings.close);
      sync = WorkspaceSyncService(ds);
      addTearDown(sync.dispose);
      collections = _MockCollectionsBloc();
      when(() => collections.state).thenReturn(CollectionsState());
    }

    Widget connected() => host(
      gitSync: git,
      collections: collections,
      settings: settings,
      sync: sync,
    );

    for (final path in [other, null]) {
      testWidgets('a pull completed after changing to $path cannot reload', (
        tester,
      ) async {
        setupSession();
        final gate = Completer<PullOutcome>();
        when(() => service.pull(root)).thenAnswer((_) => gate.future);
        when(() => ds.read(other)).thenAnswer((_) async => const [node]);
        await tester.pumpWidget(connected());
        git.add(const PullChanges(root));
        await tester.pump();
        verify(() => service.pull(root)).called(1);
        settings.add(UpdateWorkspacePath(path));
        await tester.pump();
        gate.complete(PullOutcome.clean);
        await tester.pump();
        await tester.pump();
        expect(git.state.reloadToken, 0);
        verifyNever(() => ds.read(any()));
        verifyNever(() => collections.add(any()));
        verifyNever(() => service.status(root));
      });
    }

    testWidgets('a stale disk read cannot replace a reconnected folder', (
      tester,
    ) async {
      setupSession();
      final gate = Completer<List<CollectionNodeEntity>>();
      when(() => ds.read(root)).thenAnswer((_) => gate.future);
      await tester.pumpWidget(connected());
      git.add(const ConflictsResolved(root));
      await tester.pump();
      verify(() => ds.read(root)).called(1);
      settings.add(const UpdateWorkspacePath(null));
      await tester.pump();
      settings.add(const UpdateWorkspacePath(root));
      await tester.pump();
      gate.complete(const [node]);
      await tester.pump();
      verifyNever(() => collections.add(any()));
      expect(sync.isMirroringSuspended, isFalse);
      expect(sync.issue.value, isNull);
    });

    for (final invalid in [false, true]) {
      testWidgets('Git reload explains recovery, invalid data=$invalid', (
        tester,
      ) async {
        setupSession();
        when(() => ds.read(root)).thenThrow(
          invalid
              ? const FormatException('synthetic-detail')
              : StateError('synthetic-detail: malformed file'),
        );
        await tester.pumpWidget(connected());
        git.add(const ConflictsResolved(root));
        await tester.pumpAndSettle();
        expect(sync.isReloadBlocked(root), isTrue);
        verifyNever(() => collections.add(any()));
        verifyNever(() => ds.write(any(), any()));
        expect(find.textContaining('Git succeeded'), findsOneWidget);
        expect(
          tester.widget<SnackBar>(find.byType(SnackBar)).duration,
          const Duration(seconds: 7),
        );
        expect(find.textContaining('paused'), findsOneWidget);
        expect(find.textContaining('RELOAD FROM DISK'), findsOneWidget);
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
      });
    }

    testWidgets('a repeated reload signal cannot race the active scan', (
      tester,
    ) async {
      setupSession();
      final gate = Completer<List<CollectionNodeEntity>>();
      when(() => ds.read(root)).thenAnswer((_) => gate.future);
      await tester.pumpWidget(connected());
      git.add(const ConflictsResolved(root));
      await tester.pump();
      expect(sync.isMirroringSuspended, isTrue);
      git.add(const ConflictsResolved(root));
      await tester.pump();
      verify(() => ds.read(root)).called(1);
      gate.complete(const [node]);
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      expect(sync.isMirroringSuspended, isFalse);
      expect(sync.issue.value, isNull);
      verify(() => collections.add(any())).called(1);
    });

    testWidgets('an edit is protected even if the blocked branch read fails', (
      tester,
    ) async {
      setupSession();
      final gate = Completer<List<CollectionNodeEntity>>();
      when(() => ds.read(root)).thenAnswer((_) => gate.future);
      await tester.pumpWidget(connected());
      git.add(const ConflictsResolved(root));
      await tester.pump();
      sync.scheduleMirror(root, const [node]);
      expect(sync.issue.value, WorkspaceMirrorIssue.reload);
      gate.completeError(const FormatException('offline'));
      await tester.pump(Duration.zero);
      expect(sync.isMirroringSuspended, isFalse);
      expect(sync.issue.value, WorkspaceMirrorIssue.reload);
      expect(sync.isReloadBlocked(root), isTrue);
      verifyNever(() => collections.add(any()));
      verifyNever(() => ds.write(any(), any()));
      expect(find.byType(SnackBar), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a stale resolver cannot reload the next folder', (
      tester,
    ) async {
      setupSession();
      await tester.pumpWidget(connected());
      when(() => ds.read(other)).thenAnswer((_) async => const [node]);
      settings.add(const UpdateWorkspacePath(other));
      await tester.pump();
      git.add(const ConflictsResolved(root));
      await tester.pump();
      verifyNever(() => ds.read(any()));
      verifyNever(() => service.status(any()));

      git.add(const ConflictsResolved(other));
      await tester.pump();
      verify(() => ds.read(other)).called(1);
      verify(() => collections.add(any())).called(1);
      await tester.pump(Duration.zero);
    });
  });

  group('tabsToRefreshAfterReload', () {
    HttpRequestConfigEntity cfg(String id, {String url = 'a'}) =>
        HttpRequestConfigEntity(id: id, url: url);
    HttpRequestTabEntity tab(
      String tabId,
      HttpRequestConfigEntity config, {
      String? nodeId,
    }) => HttpRequestTabEntity(
      config: config,
      tabId: tabId,
      collectionNodeId: nodeId,
    );
    List<PanelEntity> panels(List<HttpRequestTabEntity> tabs) => [
      PanelEntity(id: 'p1', name: 'Panel 1', tabs: tabs, activeTabId: ''),
    ];

    test('refreshes a clean linked tab whose request changed upstream', () {
      final result = tabsToRefreshAfterReload(
        panels([tab('t1', cfg('c1', url: 'old'), nodeId: 'n1')]),
        {'n1': cfg('c1', url: 'old')},
        {'n1': cfg('c1', url: 'new')},
      );
      expect(result, hasLength(1));
      expect(result.single.tabId, 't1');
      expect(result.single.config.url, 'new');
    });

    test('leaves a tab with unsaved edits untouched (never clobbers)', () {
      final result = tabsToRefreshAfterReload(
        panels([tab('t1', cfg('c1', url: 'mine'), nodeId: 'n1')]),
        {'n1': cfg('c1', url: 'old')},
        {'n1': cfg('c1', url: 'new')},
      );
      expect(result, isEmpty);
    });

    test('ignores an unlinked tab (no collectionNodeId)', () {
      final result = tabsToRefreshAfterReload(
        panels([tab('t1', cfg('c1', url: 'old'))]),
        {'n1': cfg('c1', url: 'old')},
        {'n1': cfg('c1', url: 'new')},
      );
      expect(result, isEmpty);
    });

    test('leaves a tab whose node was deleted upstream', () {
      final result = tabsToRefreshAfterReload(
        panels([tab('t1', cfg('c1', url: 'old'), nodeId: 'n1')]),
        {'n1': cfg('c1', url: 'old')},
        const {},
      );
      expect(result, isEmpty);
    });

    test('does not touch a clean tab whose request did not change', () {
      final result = tabsToRefreshAfterReload(
        panels([tab('t1', cfg('c1', url: 'same'), nodeId: 'n1')]),
        {'n1': cfg('c1', url: 'same')},
        {'n1': cfg('c1', url: 'same')},
      );
      expect(result, isEmpty);
    });

    test('reconciles tabs across every panel, not just the active one', () {
      final result = tabsToRefreshAfterReload(
        [
          PanelEntity(
            id: 'p1',
            name: 'Panel 1',
            tabs: [tab('t1', cfg('c1', url: 'old'), nodeId: 'n1')],
            activeTabId: 't1',
          ),
          PanelEntity(
            id: 'p2',
            name: 'Panel 2',
            tabs: [tab('t2', cfg('c2', url: 'x'), nodeId: 'n2')],
            activeTabId: 't2',
          ),
        ],
        {'n1': cfg('c1', url: 'old'), 'n2': cfg('c2', url: 'x')},
        {'n1': cfg('c1', url: 'new'), 'n2': cfg('c2', url: 'y')},
      );
      expect(result.map((t) => t.tabId), containsAll(['t1', 't2']));
    });
  });
}
