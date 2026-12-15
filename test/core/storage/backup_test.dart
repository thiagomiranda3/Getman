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
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/settings/domain/repositories/backup_repository.dart';
import 'package:getman/features/tabs/domain/entities/body_field_entry.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
      await tabs.putTab(tab);
      await tabs.putPanel(
        const PanelEntity(
          id: 'p',
          name: 'First',
          tabs: [tab],
          activeTabId: 't',
        ),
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
      const password = 'test password';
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
      await tabs.deleteTabs(['t']);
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
      expect(
        (await di.sl<TabsRepository>().getPanels()).single.tabs.single,
        tab,
      );
      final after = di.sl<StorageConnection>();
      expect(
        await after.invoke<bool>(StorageOperation.trustCheck, ('req', scripts)),
        isFalse,
      );
      expect(
        (await after.invoke<List<NetworkCookie>>(
          StorageOperation.cookiesGet,
        )).single.value,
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
