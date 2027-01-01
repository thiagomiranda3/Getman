// Verify portable backup through the production storage worker and a cold boot.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/di/injection_container.dart' as di;
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/network_cookie.dart';
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/settings/domain/repositories/backup_repository.dart';
import 'package:getman/features/tabs/domain/entities/body_field_entry.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('a portable restore excludes Playground duplicates', () async {
    final dir = await Directory.systemTemp.createTemp(
      'getman_playground_backup',
    );
    addTearDown(() async {
      await di.reset();
      await dir.delete(recursive: true);
    });
    final settings = await di.init(storageDirectoryOverride: dir.path);
    final bloc = di.sl<TabsBloc>()..add(const LoadTabs());
    final ready = await bloc.stream.firstWhere((s) => s.tabs.length == 1);
    final original = ready.tabs.single;
    bloc.add(StartPlayground(original.tabId, createdTabId: 'scratch'));
    await bloc.stream.firstWhere((s) => s.tabs.length == 2);
    bloc.add(const EditTabText('scratch', TabTextField.body, 'only in memory'));
    await bloc.stream.firstWhere(
      (s) => s.tabs.last.config.body == 'only in memory',
    );
    bloc.add(const DuplicateTab('scratch'));
    final copy = (await bloc.stream.firstWhere((s) => s.tabs.length == 3))
        .tabs
        .last;
    bloc.add(EditTabText(copy.tabId, TabTextField.body, 'edited copy'));
    await bloc.stream.firstWhere(
      (s) => s.tabs.last.config.body == 'edited copy',
    );
    await bloc.flushPendingSaves();
    await bloc.close();

    final backups = di.sl<BackupRepository>();
    const password = 'test password';
    final data = await backups.export(settings, password);
    await backups.scheduleRestore(data, password);
    await di.reset();
    await di.init(storageDirectoryOverride: dir.path);
    final repo = di.sl<TabsRepository>();
    expect((await repo.getPanels()).single.tabs, [original]);
    expect((await repo.getTabs()).map((t) => t.tabId), [original.tabId]);
    expect(await di.sl<RequestJournal>().revisions(copy.config.id), isEmpty);
  });

  test(
    'encrypted restore retains pins and timings after a cold launch',
    () async {
      final dir = await Directory.systemTemp.createTemp('getman_backup_test');
      addTearDown(() async {
        await di.reset();
        await dir.delete(recursive: true);
      });
      final initial = await di.init(storageDirectoryOverride: dir.path);
      final storage = di.sl<StorageConnection>();
      final backups = di.sl<BackupRepository>();
      final tabs = di.sl<TabsRepository>();
      final env = EnvironmentEntity(
        name: 'Local',
        variables: const {'k': 'private-value'},
        secretKeys: const {'k'},
      );
      await storage.invoke<void>(StorageOperation.environmentPut, env);
      const scripts = RequestScripts(preRequest: 'gm.variables.set("x",1)');
      const cookie = NetworkCookie(
        name: 'sid',
        value: 'session',
        domain: 'api.dev',
      );
      await storage.invoke<void>(StorageOperation.cookiePut, cookie);
      await storage.invoke<void>(StorageOperation.dictionaryRecord, {
        'email': 3,
      });
      await storage.invoke<void>(StorageOperation.trustSave, ('req', scripts));
      const tab = HttpRequestTabEntity(
        tabId: 't',
        config: HttpRequestConfigEntity(
          id: 'req',
          url: 'https://test.invalid',
          scripts: scripts,
        ),
        isPinned: true,
        response: HttpResponseEntity(
          statusCode: 200,
          body: 'ok',
          headers: {},
          durationMs: 3,
          timingUs: [1200, 3000],
        ),
      );
      final sample = HttpRequestTabEntity.sample('starter');
      final draft = HttpRequestTabEntity(
        tabId: 'draft',
        config: sample.config.withId('draft'),
      );
      final originals = [tab, sample, draft];
      for (final entry in originals) {
        await tabs.putTab(entry);
      }
      await tabs.putPanel(
        PanelEntity(id: 'p', name: 'First', tabs: originals, activeTabId: 't'),
      );
      await tabs.savePanelMeta(['p'], 'p');
      const roots = [
        CollectionNodeEntity(
          id: 'root',
          name: 'Root',
          children: [
            CollectionNodeEntity(
              id: 'leaf',
              name: 'Leaf',
              isFolder: false,
              config: HttpRequestConfigEntity(id: 'c'),
            ),
          ],
        ),
      ];
      await storage.invoke<void>(StorageOperation.collectionsSave, roots);
      await storage.invoke<void>(StorageOperation.historyAdd, (tab.config, 10));
      final deleted = CollectionNodeEntity(
        id: 'removed',
        name: 'Removed',
        children: [
          CollectionNodeEntity(
            id: 'old',
            name: 'Old',
            isFolder: false,
            config: tab.config,
          ),
        ],
      );
      final annotations = const CollectionLibrary()
          .tag('root', [' Billing '])
          .filter('Billing', 'tag:billing')
          .capture([deleted], deleted);
      await di.sl<CollectionLibraryRepository>().save(annotations);
      const password = 'test password';
      const library = EditorLibrary(
        groups: {'t': 'API'},
        colors: {'API': 2},
        collapsed: {'API'},
        snippets: {'log': (kind: SnippetKind.pre, text: 'gm.log(1)')},
      );
      await di.sl<EditorLibraryRepository>().save(library);
      final journal = di.sl<RequestJournal>();
      await journal.checkpoint(tab.config, name: 'original');
      for (var i = 0; i < maxRequestRevisions + 2; i++) {
        await journal.checkpoint(tab.config.copyWith(body: i.toString()));
      }
      await journal.setBaseline('req', tab.response);
      final data = await backups.export(
        initial.copyWith(
          languageCode: 'es',
          workspacePath: '/old',
          tabSplitRatio: 0.62,
          splitRatio: 0.43,
        ),
        password,
      );
      expect(latin1.decode(data), isNot(contains('private-value')));
      await storage.invoke<void>(StorageOperation.environmentDelete, env.id);
      await storage.invoke<void>(StorageOperation.cookiesClear);
      await storage.invoke<void>(StorageOperation.dictionaryRecord, {
        'other': 1,
      });
      await di.sl<EditorLibraryRepository>().save(const EditorLibrary());
      await di.sl<CollectionLibraryRepository>().save(
        const CollectionLibrary(),
      );
      final shown = await journal.revisionSnapshot('req');
      expect(await journal.clearRevisions(shown.receipt), isTrue);
      await journal.setBaseline('req', null);
      await tabs.deleteTabs([for (final entry in originals) entry.tabId]);
      await storage.invoke<void>(StorageOperation.historyClear);
      await storage.invoke<void>(
        StorageOperation.collectionsSave,
        <CollectionNodeEntity>[],
      );
      await expectLater(
        backups.scheduleRestore(data, 'wrong password'),
        throwsA(anything),
      );
      expect(backups.restorePending, isFalse);
      await backups.scheduleRestore(data, password);
      expect(backups.restorePending, isTrue);
      await backups.cancelRestore();
      expect(backups.restorePending, isFalse);
      await backups.scheduleRestore(data, password);
      expect(await tabs.getTabs(), isEmpty);
      await di.reset();
      final restored = await di.init(storageDirectoryOverride: dir.path);
      expect(restored.languageCode, 'es');
      expect(restored.tabSplitRatio, 0.62);
      expect(restored.splitRatio, 0.43);
      expect(restored.workspacePath, isNull);
      final loaded = (await di.sl<TabsRepository>().getPanels()).single.tabs;
      expect(loaded, originals);
      const dirty = TabDirtyChecker();
      expect(
        dirty(tab: loaded.byId('starter')!, savedConfigs: const {}),
        isFalse,
      );
      expect(dirty(tab: loaded.byId('draft')!, savedConfigs: const {}), isTrue);
      expect(await di.sl<EditorLibraryRepository>().load(), library);
      final metadata = await di.sl<CollectionLibraryRepository>().load();
      expect(metadata.smart, annotations.smart);
      expect(metadata.tags, {
        'root': {'billing'},
      });
      expect(metadata.trash['removed']?.node, deleted);
      expect(
        metadata.trash['removed']?.deletedAt,
        annotations.trash['removed']?.deletedAt,
      );
      final saved = di.sl<RequestJournal>();
      final revisions = await saved.revisions('req');
      expect(revisions, hasLength(maxRequestRevisions));
      expect(revisions.last.name, 'original');
      expect(revisions.last.config, tab.config);
      expect(revisions.first.config.body, '21');
      expect(await saved.baseline('req'), tab.response);
      final after = di.sl<StorageConnection>();
      expect(
        await after.invoke<bool>(StorageOperation.trustCheck, ('req', scripts)),
        isFalse,
      );
      expect(
        (await after.invoke<List<NetworkCookie>>(StorageOperation.cookiesGet))
            .single
            .value,
        cookie.value,
      );
      expect(
        await after.invoke<List<BodyFieldEntry>>(
          StorageOperation.dictionaryGet,
        ),
        const [BodyFieldEntry(name: 'email', usageCount: 3)],
      );
      expect(
        await after.invoke<List<EnvironmentEntity>>(
          StorageOperation.environmentsGet,
        ),
        [env],
      );
      expect(
        await after.invoke<List<CollectionNodeEntity>>(
          StorageOperation.collectionsGet,
        ),
        roots,
      );
      expect(
        (await after
                .watch<List<HttpRequestConfigEntity>>(
                  StorageOperation.historyWatch,
                )
                .first)
            .single
            .url,
        tab.config.url,
      );
      expect(di.sl<BackupRepository>().restorePending, isFalse);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
