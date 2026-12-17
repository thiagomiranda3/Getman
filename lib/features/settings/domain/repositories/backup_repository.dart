// Portable snapshots include the persisted workspace and user preferences.
// Restore runs at boot before editors can overwrite imported data.
import 'dart:typed_data';

import 'package:getman/features/settings/domain/entities/settings_entity.dart';

abstract interface class BackupRepository {
  bool get restorePending;
  Future<Uint8List> export(SettingsEntity settings, String password);
  Future<void> scheduleRestore(Uint8List file, String password);
  Future<void> cancelRestore();
}
