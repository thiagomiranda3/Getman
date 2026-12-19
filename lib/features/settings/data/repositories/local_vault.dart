// A random Hive key is wrapped with the same authenticated, password-based
// envelope as a portable backup. Rotation only changes this small record.
import 'package:flutter/foundation.dart';
import 'package:getman/features/settings/data/repositories/backup_repository_impl.dart';
import 'package:getman/features/settings/domain/repositories/vault_repository.dart';
import 'package:hive_ce/hive.dart';

class LocalVault implements VaultRepository {
  static const _store = 'local_vault';
  static const _record = 'key_v1';
  Uint8List? _wrapped;
  Uint8List? _key;
  @override
  bool pending = false;
  @override
  bool get enabled => _wrapped != null;
  @override
  bool get locked => enabled && _key == null;

  List<int>? get storageKey {
    if (locked) throw StateError('Vault locked');
    return _key;
  }

  Future<void> load() async {
    if (!await Hive.boxExists(_store)) return;
    final box = await Hive.openBox<Uint8List>(_store, crashRecovery: false);
    try {
      final record = box.get(_record);
      if (record == null || record.isEmpty) {
        throw StateError('Missing local vault metadata');
      }
      _wrapped = record;
    } finally {
      await box.close();
    }
  }

  @override
  Future<bool> unlock(String password) async {
    if (!locked) return true;
    try {
      final key = await compute(unlockBytes, (_wrapped!, password));
      if (key.length != 32) return false;
      _key = key;
      return true;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> setPassword(String password) async {
    if (locked) throw StateError('Vault locked');
    final key = _key ?? Uint8List.fromList(Hive.generateSecureKey());
    final encrypted = await compute(protectBytes, (key, password));
    final box = await Hive.openBox<Uint8List>(_store, crashRecovery: false);
    try {
      await box.put(_record, encrypted);
      await box.flush();
      pending = pending || !enabled;
      _wrapped = encrypted;
      _key = key;
      await box.compact();
    } finally {
      await box.close();
    }
  }
}
