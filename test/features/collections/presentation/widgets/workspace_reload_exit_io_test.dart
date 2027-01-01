// A slow disk scan must not keep the last local edit from surviving a real
// storage worker restart. Only the delivery of the scan result is held back.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/storage/background_repositories.dart';
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/datasources/workspace_data_source_factory.dart';
import 'package:getman/features/collections/data/repositories/collection_library_impl.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/widgets/branch_sync_listener.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_sync_listener.dart';
import 'package:getman/features/home/presentation/widgets/exit_flush_guard.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';

class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class _Branches extends Mock implements BranchService;

class _Settings extends Mock implements SaveSettingsUseCase;

class _Workspace extends Mock implements WorkspaceCollectionsDataSource;

enum _EditDuring { scan, dispatch, notification }

void main() {
  setUpAll(() => registerFallbackValue(<CollectionNodeEntity>[]));

  const before = [CollectionNodeEntity(id: 'local', name: 'Before checkout')];
  const remote = [CollectionNodeEntity(id: 'remote', name: 'From disk')];
  for (final (boot, stage) in [
    for (final boot in [true, false])
      for (final stage in _EditDuring.values) (boot, stage),
  ]) {
    testWidgets('exit during ${boot ? 'boot' : 'branch'} ${stage.name} '
        'keeps the local edit on the next boot', (tester) async {
      final profile = Directory.systemTemp.createTempSync('getman_reload_');
      addTearDown(() => profile.delete(recursive: true));
      final root = Directory('${profile.path}/workspace')..createSync();
      final disk = createWorkspaceDataSource();
      final source = _Workspace();
      final gate = Completer<List<CollectionNodeEntity>>();
      var reads = 0;
      when(() => source.read(root.path)).thenAnswer((_) {
        if (++reads == 1 && !boot) return Future.syncValue(before);
        return gate.future;
      });
      await tester.runAsync(() => disk.write(root.path, remote));
      late StorageConnection worker;

      // Worker commands are FIFO. Drain a bounded number of handoffs from
      // the widget's fake clock to the real storage isolate and back.
      Future<void> drainUntil(bool Function() done) async {
        for (var i = 0; i < 12 && !done(); i++) {
          await tester.pump(Duration.zero);
          await tester.runAsync(worker.flush);
        }
        await tester.pump(Duration.zero);
        expect(done(), isTrue);
      }

      late CollectionsBloc collections;
      late WorkspaceSyncService sync;
      late GitSyncBloc git;
      Future<void> start() async {
        worker = (await tester.runAsync(
          () => openStorageConnection('${profile.path}/settings.hive'),
        ))!;
        final repo = BackgroundCollectionsRepository(worker);
        final tabs = _Tabs();
        when(() => tabs.state).thenReturn(const TabsState());
        when(tabs.flushPendingSaves).thenAnswer((_) async {});
        final branches = _Branches();
        when(() => branches.status(root.path))
            .thenAnswer((_) async => BranchStatus.none);
        git = GitSyncBloc(service: branches);
        final settings = SettingsBloc(
          saveSettingsUseCase: _Settings(),
          initialSettings: SettingsEntity(workspacePath: root.path),
        );
        sync = WorkspaceSyncService(source);
        collections = CollectionsBloc(
          getCollectionsUseCase: GetCollectionsUseCase(repo),
          saveCollectionsUseCase: SaveCollectionsUseCase(repo),
          library: BackgroundCollectionLibrary(worker),
        );
        await tester.pumpWidget(
          RepositoryProvider.value(
            value: sync,
            child: MultiBlocProvider(
              providers: [
                BlocProvider<TabsBloc>(create: (_) => tabs),
                BlocProvider(create: (_) => git),
                BlocProvider(create: (_) => settings),
                BlocProvider(create: (_) => collections),
              ],
              child: ExitFlushGuard(
                flushStorage: worker.flush,
                child: const WorkspaceSyncListener(
                  child: BranchSyncListener(child: SizedBox()),
                ),
              ),
            ),
          ),
        );
        collections.add(const LoadCollections());
        await tester.pump();
        await drainUntil(() => !collections.state.isLoading);
      }

      Future<void> stop() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(worker.close);
        sync.dispose();
      }

      try {
        await start();
        if (!boot) {
          await drainUntil(() => !sync.isMirroringSuspended);
          git.add(ConflictsResolved(root.path));
          await tester.pump();
        }
        expect(sync.isMirroringSuspended, isTrue);
        final scanned = (await tester.runAsync(() => disk.read(root.path)))!;
        expect(scanned, remote);
        const edit = AddFolder('Local only');
        if (stage == _EditDuring.notification) {
          final imported = collections.stream.firstWhere(
            (s) => s.collections.contains(remote.single),
          );
          unawaited(imported.then((_) => collections.add(edit)));
        }
        if (stage != _EditDuring.scan) gate.complete(scanned);
        if (stage != _EditDuring.notification) collections.add(edit);
        await tester.pump(Duration.zero);
        AppExitResponse? response;
        unawaited(
          tester.binding.handleRequestAppExit().then(
            (value) => response = value,
          ),
        );
        await drainUntil(() => response != null);
        expect(response, AppExitResponse.exit);
        expect(sync.issue.value, WorkspaceMirrorIssue.reload);
        expect(gate.isCompleted, stage != _EditDuring.scan);
        verifyNever(() => source.write(any(), any()));
        final library = await tester.runAsync(
          BackgroundCollectionLibrary(worker).load,
        );
        expect(library?.workspacePaused, isTrue);
        final local = await tester.runAsync(
          BackgroundCollectionsRepository(worker).getCollections,
        );
        expect(local!.map((node) => node.name), contains('Local only'));
        expect(
          local.contains(remote.single),
          stage == _EditDuring.notification,
          reason: 'an earlier queued edit invalidates the replacement',
        );
        final started = reads;
        await stop();

        if (!gate.isCompleted) gate.complete(scanned);
        await tester.pump();
        await start();
        await tester.pump(Duration.zero);
        expect(collections.state.collections, local);
        expect(collections.state.library.workspacePaused, isTrue);
        expect(sync.issue.value, WorkspaceMirrorIssue.reload);
        expect(reads, started, reason: 'a paused boot cannot import from disk');
        expect(await tester.runAsync(() => disk.read(root.path)), remote);
      } finally {
        await stop();
      }
    });
  }
}
