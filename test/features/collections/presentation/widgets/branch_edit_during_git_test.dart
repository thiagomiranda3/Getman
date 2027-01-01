// Exercise an edit between the start of a Git command and the reload signal.
// Both workspace listeners, the real branch service and both BLoCs must agree
// on preserving the local copy and the tree Git left on disk.
import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/git/git_service.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/services/git_branch_service.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/widgets/branch_sync_listener.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_sync_listener.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';

class _Git extends Mock implements GitService;

class _Disk extends Mock implements WorkspaceCollectionsDataSource;

class _Local extends Mock implements CollectionsRepository;

class _Library implements CollectionLibraryRepository {
  CollectionLibrary saved = const CollectionLibrary();

  @override
  Future<CollectionLibrary> load() async => saved;

  @override
  Future<void> save(CollectionLibrary library) async => saved = library;
}

class _SaveSettings extends Mock implements SaveSettingsUseCase;

class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

void main() {
  const root = '/synthetic';
  const initial = HttpRequestConfigEntity(id: 'r', url: 'https://old.invalid');
  const mine = HttpRequestConfigEntity(id: 'r', url: 'https://local.invalid');
  const theirs = HttpRequestConfigEntity(id: 'r', url: 'https://disk.invalid');
  const node = CollectionNodeEntity(
    id: 'n',
    name: 'Request',
    isFolder: false,
    config: initial,
  );
  const tab = HttpRequestTabEntity(
    tabId: 't',
    collectionNodeId: 'n',
    config: initial,
  );

  setUpAll(() {
    registerFallbackValue(<CollectionNodeEntity>[]);
    registerFallbackValue(const UpdateTab(tab));
  });

  late _Git git;
  late _Tabs tabs;
  late _Disk disk;
  late _Local local;
  late _Library library;
  late WorkspaceSyncService sync;
  late CollectionsBloc collections;
  late GitSyncBloc operations;
  late Completer<PullOutcome> pull;

  void openTab(HttpRequestConfigEntity config) {
    when(() => tabs.state).thenReturn(
      TabsState(
        panels: [
          PanelEntity(
            id: 'p',
            name: 'Panel',
            activeTabId: tab.tabId,
            tabs: [tab.copyWith(config: config)],
          ),
        ],
      ),
    );
  }

  Future<void> startPull(WidgetTester tester) async {
    disk = _Disk();
    when(() => disk.read(root)).thenAnswer((_) async => const [node]);
    when(() => disk.write(any(), any())).thenAnswer((_) async {});
    sync = WorkspaceSyncService(disk);
    addTearDown(sync.dispose);
    local = _Local();
    library = _Library();
    when(local.getCollections).thenAnswer((_) async => const [node]);
    when(() => local.saveCollections(any())).thenAnswer((_) async {});
    collections = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(local),
      saveCollectionsUseCase: SaveCollectionsUseCase(local),
      library: library,
    );
    addTearDown(collections.close);
    final settings = SettingsBloc(
      saveSettingsUseCase: _SaveSettings(),
      initialSettings: const SettingsEntity(workspacePath: root),
    );
    addTearDown(settings.close);
    tabs = _Tabs();
    openTab(initial);
    pull = Completer<PullOutcome>();
    git = _Git();
    when(() => git.isAvailable()).thenAnswer((_) async => false);
    when(() => git.pull(root)).thenAnswer((_) => pull.future);
    operations = GitSyncBloc(service: GitBranchService(git, sync));
    addTearDown(operations.close);
    await tester.pumpWidget(
      MaterialApp(
        home: RepositoryProvider<WorkspaceSyncService>.value(
          value: sync,
          child: MultiBlocProvider(
            providers: [
              BlocProvider<CollectionsBloc>.value(value: collections),
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<GitSyncBloc>.value(value: operations),
              BlocProvider<TabsBloc>.value(value: tabs),
            ],
            child: const WorkspaceSyncListener(
              child: BranchSyncListener(child: SizedBox()),
            ),
          ),
        ),
      ),
    );
    collections.add(const LoadCollections());
    await tester.pump();
    verify(() => disk.read(root)).called(1);
    expect(sync.isMirroringSuspended, isFalse);
    when(() => disk.read(root))
        .thenAnswer((_) async => [node.copyWith(config: theirs)]);
    operations.add(const PullChanges(root));
    await tester.pump();
    verify(() => git.pull(root)).called(1);
    expect(sync.isMirroringSuspended, isTrue);
  }

  testWidgets('a linked save during pull survives the Git reload', (
    tester,
  ) async {
    await startPull(tester);
    openTab(mine);
    collections.add(const UpdateNodeRequest('n', mine));
    await tester.pump();
    expect(collections.state.configById['n'], mine);

    pull.complete(PullOutcome.clean);
    await tester.pump(Duration.zero);
    expect(operations.state.reloadToken, 1);
    expect(collections.state.configById['n'], mine);
    expect(sync.isPaused(root), isTrue);
    verifyNever(() => tabs.add(any()));

    // Later edits must stay local until the user reviews the two versions.
    collections.add(const RenameNode('n', 'My request'));
    await tester.pump(const Duration(seconds: 3));
    expect(library.saved.workspacePaused, isTrue);
    expect(await sync.flushPending(), isFalse);
    verifyNever(() => disk.write(any(), any()));
    expect(collections.state.configById['n'], mine);
  });

  testWidgets('a local edit and completion in one turn keep both copies', (
    tester,
  ) async {
    await startPull(tester);
    pull.complete(PullOutcome.clean);
    collections.add(const RenameNode('n', 'Edited'));
    await tester.pump();
    await tester.pump(Duration.zero);
    expect(collections.state.collections.single.name, 'Edited');
    expect(library.saved.workspacePaused, isTrue);
    verifyNever(() => disk.write(any(), any()));
  });

  testWidgets('edits during a failed pull remain protected on restart', (
    tester,
  ) async {
    await startPull(tester);
    collections.add(const RenameNode('n', 'Local'));
    await tester.pump();
    pull.completeError(GitException('offline'));
    await tester.pump(Duration.zero);
    expect(sync.isMirroringSuspended, isFalse);
    expect(collections.state.collections.single.name, 'Local');
    expect(library.saved.workspacePaused, isTrue);
    expect(await sync.flushPending(), isFalse);
    verifyNever(() => disk.write(any(), any()));
  });

  testWidgets('a later conflict resolution cannot release an edit pause', (
    tester,
  ) async {
    await startPull(tester);
    collections.add(const RenameNode('n', 'Local'));
    await tester.pump();
    pull.complete(PullOutcome.conflicted);
    await tester.pump(Duration.zero);
    expect(operations.state.conflictToken, 1);
    operations.add(const ConflictsResolved(root));
    await tester.pump();
    expect(operations.state.reloadToken, 1);
    expect(collections.state.collections.single.name, 'Local');
    expect(library.saved.workspacePaused, isTrue);
    verifyNever(() => disk.write(any(), any()));
  });

  testWidgets('without concurrent edits a pull refreshes the linked tab', (
    tester,
  ) async {
    await startPull(tester);
    pull.complete(PullOutcome.clean);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(collections.state.configById['n'], theirs);
    verify(() => tabs.add(UpdateTab(tab.copyWith(config: theirs)))).called(1);
    expect(sync.isPaused(root), isFalse);
    expect(await sync.flushPending(), isTrue);
    verifyNever(() => disk.write(any(), any()));
  });
}
