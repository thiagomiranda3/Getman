// Hive model (typeId 4) for an environment: name + variables map +
// secretKeys. Converts to/from EnvironmentEntity.

import 'dart:convert';

import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:hive_ce/hive.dart';
import 'package:uuid/uuid.dart';

part 'environment_model.g.dart';

@HiveType(typeId: 4)
class EnvironmentModel extends HiveObject {
  new({
    required this.name,
    String? id,
    Map<String, String>? variables,
    List<String>? secretKeys,
    this.restrictedJson,
  }) : id = id ?? const Uuid().v4(),
       variables = variables ?? <String, String>{},
       secretKeys = secretKeys ?? <String>[];

  factory fromEntity(EnvironmentEntity entity) => EnvironmentModel(
    id: entity.id,
    name: entity.name,
    variables: Map<String, String>.from(entity.variables),
    secretKeys: entity.secretKeys.toList(),
    restrictedJson: entity.restricted.isEmpty
        ? null
        : jsonEncode({
            for (final e in entity.restricted.entries)
              e.key: {
                'value': e.value.value,
                'origins': e.value.destinations.toList(),
              },
          }),
  );
  @HiveField(0)
  String id;

  @HiveField(1)
  String name;

  @HiveField(2)
  Map<String, String> variables;

  /// Names of variables flagged secret. Defaults to empty for pre-existing
  /// environments persisted before this field existed.
  @HiveField(3, defaultValue: <String>[])
  List<String> secretKeys;

  @HiveField(4)
  String? restrictedJson;

  Map<String, RestrictedSecret> _readRestricted() {
    final text = restrictedJson;
    if (text == null) return const {};
    final data = jsonDecode(text) as Map<String, dynamic>;
    return Map.unmodifiable(
      data.map((key, raw) {
        final entry = raw as Map;
        return MapEntry(
          key,
          RestrictedSecret(
            value: entry['value'] as String,
            destinations: (entry['origins'] as List).cast<String>(),
          ),
        );
      }),
    );
  }

  EnvironmentEntity toEntity() => EnvironmentEntity(
    id: id,
    name: name,
    variables: Map<String, String>.unmodifiable(variables),
    secretKeys: Set<String>.unmodifiable(secretKeys),
    restricted: _readRestricted(),
  );
}
