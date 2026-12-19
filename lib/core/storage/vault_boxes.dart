// Keep portable names stable while moving selected stores to encrypted files.
// During migration the old file stays authoritative until the copy is flushed,
// reopened and verified. A cancelled boot safely retries the same copy.
import 'package:collection/collection.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/features/collections/data/models/collection_node_model.dart';
import 'package:getman/features/environments/data/models/environment_model.dart';
import 'package:hive_ce/hive.dart';

const Set<String> _protected = {
  HiveBoxes.environments,
  HiveBoxes.collections,
  HiveBoxes.tabsMeta,
  HiveBoxes.pendingRestore,
};

String logicalName(String name) =>
    name.startsWith('vault_') ? name.substring(6) : name;

Box<T> localBox<T>(String name) =>
    Hive.box<T>(Hive.isBoxOpen('vault_$name') ? 'vault_$name' : name);

Object? _detached(Object? value) => switch (value) {
  final EnvironmentModel e => EnvironmentModel.fromEntity(e.toEntity()),
  final CollectionNode c => CollectionNode.fromEntity(c.toEntity()),
  _ => value,
};

Object? _entity(Object? value) => switch (value) {
  final EnvironmentModel e => e.toEntity(),
  final CollectionNode c => c.toEntity(),
  _ => value,
};

// Native Hive files may have an unfinished trailing frame after a crash.
// Allow tail recovery only on a new destination that this migration marked
// before writing. On web, IndexedDB commits putAll as a single transaction.
Future<bool> _beginCopy(String encrypted, String marker, List<int> key) async {
  if (!const bool.fromEnvironment('dart.library.io')) return false;
  final fresh = !await Hive.boxExists(encrypted);
  if (!fresh && !await Hive.boxExists(marker)) return false;
  final box = await Hive.openBox<bool>(
    marker,
    encryptionCipher: HiveAesCipher(key),
    crashRecovery: fresh,
  );
  try {
    if (fresh) {
      await box.put('copying', true);
      await box.flush();
    }
    return box.get('copying') == true;
  } finally {
    await box.close();
  }
}

Future<Box<T>> openLocalBox<T>(String name, List<int>? key) async {
  if (!_protected.contains(name)) return await Hive.openBox<T>(name);
  final encrypted = 'vault_$name';
  if (key == null) {
    if (await Hive.boxExists(encrypted)) throw StateError('Vault locked');
    return await Hive.openBox<T>(name);
  }
  Future<Box<T>> open({bool recover = false}) => Hive.openBox<T>(
    encrypted,
    encryptionCipher: HiveAesCipher(key),
    crashRecovery: recover,
  );
  if (!await Hive.boxExists(name)) return await open();
  final source = await Hive.openBox<T>(name, crashRecovery: false);
  Box<T>? target;
  try {
    final marker = 'copy_$encrypted';
    final copying = await _beginCopy(encrypted, marker, key);
    target = await open(recover: copying);
    // An older client could have created a second plain store. Never
    // overwrite a divergent vault or silently discard records from either.
    if (target.keys.any(
      (k) =>
          !source.containsKey(k) ||
          !const DeepCollectionEquality().equals(
            _entity(source.get(k)),
            _entity(target!.get(k)),
          ),
    )) {
      throw StateError('Conflicting local and encrypted stores');
    }
    final missing = <dynamic, T>{
      for (final k in source.keys)
        if (!target.containsKey(k)) k: _detached(source.get(k)) as T,
    };
    if (missing.isNotEmpty) await target.putAll(missing);
    await target.flush();
    await target.close();
    target = await open();
    if (target.length != source.length ||
        source.keys.any(
          (k) =>
              !target!.containsKey(k) ||
              !const DeepCollectionEquality().equals(
                _entity(source.get(k)),
                _entity(target.get(k)),
              ),
        )) {
      throw StateError('Vault migration verification failed');
    }
    // Retire the recovery permission before the source. On a crash in
    // between, both copies already match and no rows need to be rewritten.
    if (copying) await Hive.deleteBoxFromDisk(marker);
    await source.deleteFromDisk();
    return target;
  } on Object {
    if (source.isOpen) await source.close();
    if (target != null && target.isOpen) await target.close();
    rethrow;
  }
}
