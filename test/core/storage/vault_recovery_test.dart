// Interrupted native migrations and damaged metadata must fail safely.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/di/injection_container.dart' as di;
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/core/storage/vault_boxes.dart';
import 'package:getman/main.dart' show prepareStartup;
import 'package:hive_ce/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late List<int> key;
  const name = HiveBoxes.tabsMeta;
  const encrypted = 'vault_$name';
  const marker = 'copy_$encrypted';
  const rows = {'a': 'first', 'b': 'second'};

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('getman_recovery');
    Hive.init(dir.path);
    key = Hive.generateSecureKey();
  });
  tearDown(() async {
    await di.reset();
    await dir.delete(recursive: true);
  });

  Future<void> seed({bool copying = false, String? conflict}) async {
    final source = await Hive.openBox<String>(name);
    await source.putAll(rows);
    await source.close();
    if (copying) {
      final box = await Hive.openBox<bool>(
        marker,
        encryptionCipher: HiveAesCipher(key),
      );
      await box.put('copying', true);
      await box.close();
    }
    final target = await Hive.openBox<String>(
      encrypted,
      encryptionCipher: HiveAesCipher(key),
    );
    await target.putAll(conflict == null ? rows : {'a': conflict});
    await target.close();
  }

  Future<File> truncate(String box) async {
    final file = File('${dir.path}/$box.hive');
    final writer = await file.open(mode: FileMode.append);
    await writer.truncate(await writer.length() - 3);
    await writer.close();
    return file;
  }

  test('recovers an interrupted vault copy and removes the marker', () async {
    await seed(copying: true);
    await truncate(encrypted);
    final migrated = await openLocalBox<String>(name, key);
    expect(migrated.toMap(), rows);
    expect(await Hive.boxExists(marker), isFalse);
    expect(await Hive.boxExists(name), isFalse);
    await migrated.close();
    expect((await openLocalBox<String>(name, key)).toMap(), rows);
  });

  test('never truncates a damaged unmarked vault', () async {
    await seed();
    final file = await truncate(encrypted);
    final before = await file.readAsBytes();
    await expectLater(
      openLocalBox<String>(name, key),
      throwsA(isA<HiveError>()),
    );
    expect(await file.readAsBytes(), before);
    expect((await Hive.openBox<String>(name)).toMap(), rows);
  });

  test('preserves both stores if their contents diverge', () async {
    await seed(conflict: 'different');
    await expectLater(openLocalBox<String>(name, key), throwsStateError);
    expect((await Hive.openBox<String>(name)).toMap(), rows);
    final target = await Hive.openBox<String>(
      encrypted,
      encryptionCipher: HiveAesCipher(key),
    );
    expect(target.toMap(), {'a': 'different'});
  });

  for (final damaged in [false, true]) {
    test(
      'startup gate reports ${damaged ? 'truncated' : 'missing'} metadata',
      () async {
        final box = await Hive.openBox<Uint8List>('local_vault');
        await box.put('other', Uint8List(8));
        await box.close();
        if (damaged) await truncate('local_vault');
        final gate = await prepareStartup(storageDirectoryOverride: dir.path);
        expect(gate.vault, isNull);
        await expectLater(
          gate.initialize(),
          damaged ? throwsA(isA<HiveError>()) : throwsStateError,
        );
        expect(di.sl.isRegistered<StorageConnection>(), isFalse);
      },
    );
  }
}
