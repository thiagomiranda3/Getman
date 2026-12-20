// Password-protected portable snapshot. Encryption runs off the UI isolate on
// desktop. Only validated data enters the local pending-restore box, never the
// password. Restore before any live editor, script or workspace mirror starts.
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/core/storage/vault_boxes.dart';
import 'package:getman/features/settings/data/models/settings_model.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/repositories/backup_repository.dart';
import 'package:hive_ce/hive.dart';

class BackupRepositoryImpl implements BackupRepository {
  new(this._storage, {this.vaultKey});
  final List<int>? vaultKey;
  final StorageConnection _storage;
  static const _payload = 'snapshot';
  @override
  bool restorePending = false;

  @override
  Future<Uint8List> export(SettingsEntity settings, String password) async {
    final data = await _storage.invoke<Uint8List>(
      StorageOperation.backupExport,
      settings,
    );
    return await compute(protectBytes, (data, password));
  }

  @override
  Future<void> scheduleRestore(Uint8List file, String password) async {
    final bytes = await compute(unlockBytes, (file, password));
    await _storage.invoke<void>(StorageOperation.backupValidate, bytes);
    final box = await openLocalBox<Uint8List>(
      HiveBoxes.pendingRestore,
      vaultKey,
    );
    try {
      await box.put(_payload, bytes);
      await box.flush();
      restorePending = true;
    } finally {
      await box.close();
    }
  }

  @override
  Future<void> cancelRestore() async {
    await Hive.deleteBoxFromDisk(
      vaultKey == null
          ? HiveBoxes.pendingRestore
          : 'vault_${HiveBoxes.pendingRestore}',
    );
    restorePending = false;
  }

  static Future<void> applyPending(
    Box<SettingsModel> settings, {
    List<int>? vaultKey,
  }) async {
    if (!await Hive.boxExists(HiveBoxes.pendingRestore) &&
        !await Hive.boxExists('vault_${HiveBoxes.pendingRestore}')) {
      return;
    }
    final pending = await openLocalBox<Uint8List>(
      HiveBoxes.pendingRestore,
      vaultKey,
    );
    try {
      final bytes = pending.get(_payload);
      if (bytes != null) {
        final storage = await openStorageConnection(
          settings.path,
          vaultKey: vaultKey,
        );
        try {
          final restored = await storage.invoke<SettingsEntity>(
            StorageOperation.backupApply,
            bytes,
          );
          await settings.put('current', SettingsModel.fromEntity(restored));
          await settings.flush();
        } finally {
          await storage.close();
        }
      }
    } finally {
      await pending.close();
    }
    await Hive.deleteBoxFromDisk(
      vaultKey == null
          ? HiveBoxes.pendingRestore
          : 'vault_${HiveBoxes.pendingRestore}',
    );
  }
}

// File format v1: magic/version, 16-byte salt, then nonce + ciphertext + tag.
final Uint8List _magic = ascii.encode('GETMAN01');
const _saltLength = 16;
Future<SecretKey> _key(String password, List<int> salt) => Pbkdf2(
  macAlgorithm: Hmac.sha256(),
  iterations: 600000,
  bits: 256,
).deriveKeyFromPassword(password: password, nonce: salt);

Future<Uint8List> protectBytes((Uint8List, String) input) async {
  final (data, password) = input;
  if (password.length < 8) throw const FormatException();
  final cipher = AesGcm.with256bits();
  final salt = await SecretKeyData.random(length: _saltLength).extractBytes();
  final box = await cipher.encrypt(
    data,
    secretKey: await _key(password, salt),
    aad: _magic,
  );
  return (BytesBuilder(copy: false)
        ..add(_magic)
        ..add(salt)
        ..add(box.concatenation()))
      .takeBytes();
}

Future<Uint8List> unlockBytes((Uint8List, String) input) async {
  final (file, password) = input;
  final start = _magic.length + _saltLength;
  if (file.length <= start ||
      !listEquals(file.sublist(0, _magic.length), _magic)) {
    throw const FormatException();
  }
  final cipher = AesGcm.with256bits();
  final salt = file.sublist(_magic.length, start);
  final box = SecretBox.fromConcatenation(
    Uint8List.sublistView(file, start),
    nonceLength: cipher.nonceLength,
    macLength: cipher.macAlgorithm.macLength,
    copy: false,
  );
  final plain = await cipher.decrypt(
    box,
    secretKey: await _key(password, salt),
    aad: _magic,
  );
  return plain is Uint8List ? plain : Uint8List.fromList(plain);
}
