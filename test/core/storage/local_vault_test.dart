// Cold-start migration exercises the actual native storage worker and Hive.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/di/injection_container.dart' as di;
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/settings/domain/repositories/backup_repository.dart';
import 'package:getman/features/settings/domain/repositories/storage_inspector.dart';
import 'package:getman/features/settings/domain/repositories/vault_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'vault migration, bad password, rotation and portable restore',
    () async {
      final dir = await Directory.systemTemp.createTemp('getman_vault');
      addTearDown(() async {
        await di.reset();
        await dir.delete(recursive: true);
      });
      final settings = await di.init(storageDirectoryOverride: dir.path);
      const clear = 'secret-in-both-stores-48323';
      final env = EnvironmentEntity(
        name: 'QA',
        variables: const {'key': clear},
        secretKeys: const {'key'},
      );
      const root = CollectionNodeEntity(
        id: 'root',
        name: 'Root',
        variables: {'key': clear},
        secretKeys: {'key'},
      );
      final storage = di.sl<StorageConnection>();
      await storage.invoke<void>(StorageOperation.environmentPut, env);
      await storage.invoke<void>(StorageOperation.collectionsSave, [root]);
      final inspector = di.sl<StorageInspector>();
      final plain = await inspector.inspect();
      expect(
        plain.map((row) => row.category),
        unorderedEquals(StorageCategory.values),
      );
      expect(plain.any((row) => row.protected), isFalse);
      expect(plain.toString(), isNot(contains(clear)));
      expect(
        plain
            .singleWhere((row) => row.category == StorageCategory.environments)
            .records,
        1,
      );
      await di.sl<VaultRepository>().setPassword('my password');
      expect(di.sl<VaultRepository>().pending, isTrue);
      expect((await inspector.inspect()).any((row) => row.protected), isFalse);
      await di.reset();
      Future<void> unlock(String password) async {
        await di.initSettings(storageDirectoryOverride: dir.path);
        final vault = di.sl<VaultRepository>();
        expect(vault.locked, isTrue);
        expect(await vault.unlock(password), isTrue);
        await di.initServices(await di.unlockedSettings());
      }

      await di.initSettings(storageDirectoryOverride: dir.path);
      final vault = di.sl<VaultRepository>();
      expect(await vault.unlock('incorrect'), isFalse);
      expect(vault.locked, isTrue);
      await expectLater(di.initServices(settings), throwsStateError);
      expect(await vault.unlock('my password'), isTrue);
      await di.initServices(await di.unlockedSettings());
      final migrated = di.sl<StorageConnection>();
      expect(await migrated.invoke<Object>(StorageOperation.environmentsGet), [
        env,
      ]);
      expect(await migrated.invoke<Object>(StorageOperation.collectionsGet), [
        root,
      ]);
      final active = di.sl<StorageInspector>();
      final rows = await active.inspect();
      expect(
        rows.where((row) => row.protected).map((row) => row.category),
        unorderedEquals([
          StorageCategory.environments,
          StorageCategory.collections,
          StorageCategory.tabsMeta,
          StorageCategory.pendingRestore,
        ]),
      );
      expect(
        rows
            .singleWhere((row) => row.category == StorageCategory.environments)
            .bytes,
        greaterThan(0),
      );
      await migrated.invoke<void>(StorageOperation.historyAdd, (
        const HttpRequestConfigEntity(id: 'a', url: 'https://example.org'),
        10,
      ));
      final before = await active.inspect();
      expect(
        before
            .singleWhere((row) => row.category == StorageCategory.history)
            .records,
        1,
      );
      await active.clearHistory();
      final after = await active.inspect();
      for (final row in after) {
        expect(
          row.records,
          row.category == StorageCategory.history
              ? 0
              : before
                    .singleWhere((other) => other.category == row.category)
                    .records,
        );
      }
      await vault.setPassword('replacement');
      final backup = di.sl<BackupRepository>();
      final snapshot = await backup.export(settings, 'backup password');
      await backup.scheduleRestore(snapshot, 'backup password');
      expect(
        (await active.inspect())
            .singleWhere(
              (row) => row.category == StorageCategory.pendingRestore,
            )
            .records,
        1,
      );
      await migrated.invoke<void>(StorageOperation.environmentDelete, env.id);
      await di.reset();
      await for (final file in dir.list()) {
        if (file is File && file.path.endsWith('.hive')) {
          expect(
            latin1.decode(await file.readAsBytes()),
            isNot(contains(clear)),
            reason: file.path,
          );
        }
      }
      await unlock('replacement');
      expect(
        await di.sl<StorageConnection>().invoke<Object>(
          StorageOperation.environmentsGet,
        ),
        [env],
      );
      expect(
        await di.sl<StorageConnection>().invoke<Object>(
          StorageOperation.collectionsGet,
        ),
        [root],
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
