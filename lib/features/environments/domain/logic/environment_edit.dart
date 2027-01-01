// Merge just the editor's changed fields into the live environment. The UI
// and storage owner share these rules, including ordering and secret checks.
import 'package:collection/collection.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';

/// A failed draft loses same-key conflicts to newer script captures. A fresh
/// edit on top of that draft still wins. Make this decision inside the write
/// queue too, since the UI may not have received the script's snapshot yet.
EnvironmentEntity mergeEnvironmentEdit({
  required EnvironmentEntity current,
  required EnvironmentEntity previous,
  required EnvironmentEntity environment,
  EnvironmentEntity? retrying,
}) {
  if (retrying == null) return _apply(current, previous, environment);
  final recovered = _apply(current, previous, retrying, retry: true);
  if (retrying == environment) return recovered;
  return _apply(recovered, retrying, environment);
}

EnvironmentEntity _apply(
  EnvironmentEntity current,
  EnvironmentEntity previous,
  EnvironmentEntity environment, {
  bool retry = false,
}) {
  bool writable(String key) =>
      !retry ||
      (current.variables[key] == previous.variables[key] &&
          current.secretKeys.contains(key) ==
              previous.secretKeys.contains(key) &&
          current.restricted[key] == previous.restricted[key]);
  final variables = {...current.variables};
  for (final key in previous.variables.keys) {
    if (!environment.variables.containsKey(key) && writable(key)) {
      variables.remove(key);
    }
  }
  for (final entry in environment.variables.entries) {
    if (!writable(entry.key)) continue;
    if (!previous.variables.containsKey(entry.key) ||
        previous.variables[entry.key] != entry.value) {
      variables[entry.key] = entry.value;
    }
  }
  final reordered = !const ListEquality<String>().equals(
    previous.variables.keys.toList(),
    environment.variables.keys.toList(),
  );
  final ordered = reordered
      ? <String, String>{
          for (final key in environment.variables.keys)
            if (variables.containsKey(key)) key: variables[key]!,
          for (final entry in variables.entries)
            if (!environment.variables.containsKey(entry.key))
              entry.key: entry.value,
        }
      : variables;
  final restricted = {...current.restricted};
  for (final key in {
    ...previous.restricted.keys,
    ...environment.restricted.keys,
  }) {
    if (environment.restricted[key] == previous.restricted[key]) continue;
    if ((!writable(key) ||
            current.restricted[key] != previous.restricted[key]) &&
        current.restricted[key] != environment.restricted[key]) {
      throw const PersistenceFailure(
        'Secret destinations changed during editing',
      );
    }
    final value = environment.restricted[key];
    if (value == null) {
      restricted.remove(key);
    } else {
      restricted[key] = value;
    }
  }
  if (ordered.keys.any(restricted.containsKey)) {
    throw const PersistenceFailure('Name already used by a restricted secret');
  }
  // A lock belongs to the value being merged. An earlier failed unlock
  // must never unmask a newer value that won the conflict.
  final secrets = {...current.secretKeys}
    ..removeAll(
      previous.secretKeys.difference(environment.secretKeys).where(writable),
    )
    ..addAll(environment.secretEditsSince(previous).where(writable));

  return current.copyWith(
    name:
        previous.name == environment.name ||
            (retry && current.name != previous.name)
        ? current.name
        : environment.name,
    variables: ordered,
    restricted: restricted,
    secretKeys: secrets.intersection(ordered.keys.toSet()),
  );
}
