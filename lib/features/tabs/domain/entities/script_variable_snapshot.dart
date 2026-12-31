// Captured variable layers for one SEND; never reads active settings later.
import 'package:equatable/equatable.dart';

import 'package:getman/core/domain/entities/folder_chain.dart';

import 'package:getman/core/domain/entities/restricted_secret.dart';

const _unchanged = Object();

class ScriptVariableSnapshot extends Equatable {
  new({
    this.environmentId,
    this.environmentName,
    Map<String, RestrictedSecret> restricted = const {},
    this.folders = const FolderChain(),
    Map<String, String> environmentVariables = const {},
    Map<String, String> collectionVariables = const {},
    Set<String> secretKeys = const {},
  }) : restricted = Map.unmodifiable(restricted),
       environmentVariables = Map.unmodifiable(environmentVariables),
       collectionVariables = Map.unmodifiable(collectionVariables),
       secretKeys = Set.unmodifiable(secretKeys);
  final FolderChain folders;
  final Map<String, RestrictedSecret> restricted;
  final String? environmentId;
  final String? environmentName;
  final Map<String, String> environmentVariables;
  final Map<String, String> collectionVariables;
  final Set<String> secretKeys;
  Map<String, String> get resolved => {
    ...collectionVariables,
    ...environmentVariables,
  };
  ScriptVariableSnapshot copyWith({
    Object? environmentId = _unchanged,
    Object? environmentName = _unchanged,
    FolderChain? folders,
    Map<String, RestrictedSecret>? restricted,
    Map<String, String>? environmentVariables,
    Map<String, String>? collectionVariables,
    Set<String>? secretKeys,
  }) => ScriptVariableSnapshot(
    environmentName: identical(environmentName, _unchanged)
        ? this.environmentName
        : environmentName as String?,
    folders: folders ?? this.folders,
    restricted: restricted ?? this.restricted,
    environmentId: identical(environmentId, _unchanged)
        ? this.environmentId
        : environmentId as String?,
    environmentVariables: environmentVariables ?? this.environmentVariables,
    collectionVariables: collectionVariables ?? this.collectionVariables,
    secretKeys: secretKeys ?? this.secretKeys,
  );
  @override
  List<Object?> get props => [
    environmentId,
    environmentName,
    restricted,
    folders,
    environmentVariables,
    collectionVariables,
    secretKeys,
  ];
}
