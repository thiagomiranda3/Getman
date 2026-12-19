// The UI isolate owns settings and staged backup restores. Other counts
// come from the storage worker so no file is read by two Hive instances.
import 'package:getman/core/storage/box_size_stub.dart'
    if (dart.library.io) 'package:getman/core/storage/box_size_io.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/features/settings/data/models/settings_model.dart';
import 'package:getman/features/settings/domain/repositories/backup_repository.dart';
import 'package:getman/features/settings/domain/repositories/storage_inspector.dart';
import 'package:hive_ce/hive.dart';

class StorageInspectorImpl implements StorageInspector {
  const new(this.storage, this.backups, {required this.vaultActive});
  final StorageConnection storage;
  final BackupRepository backups;
  // Capture actual protection at boot. A password set later is still pending.
  final bool vaultActive;

  @override
  Future<List<StorageEntry>> inspect() async {
    final settings = Hive.box<SettingsModel>(HiveBoxes.settings);
    return [
      ...await storage.invoke<List<StorageEntry>>(StorageOperation.inspect),
      (
        category: StorageCategory.settings,
        records: settings.length,
        protected: false,
        bytes: await boxSize(settings.path),
      ),
      (
        category: StorageCategory.pendingRestore,
        records: backups.restorePending ? 1 : 0,
        protected: vaultActive,
        bytes: null,
      ),
    ];
  }

  @override
  Future<void> clearHistory() =>
      storage.invoke<void>(StorageOperation.historyClear);
}
