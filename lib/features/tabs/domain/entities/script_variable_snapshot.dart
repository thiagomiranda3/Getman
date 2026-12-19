// Captured variable layers for one SEND; never reads active settings later.
import 'package:equatable/equatable.dart';

import 'package:getman/core/domain/entities/folder_chain.dart';

const _unchanged = Object();

class ScriptVariableSnapshot extends Equatable {
  new({
    this.environmentId,
    this.folders = const FolderChain(),
    Map<String, String> environmentVariables = const {},
    Map<String, String> collectionVariables = const {},
    Set<String> secretKeys = const {},
  }) : environmentVariables = Map.unmodifiable(environmentVariables),
       collectionVariables = Map.unmodifiable(collectionVariables),
       secretKeys = Set.unmodifiable(secretKeys);
  final FolderChain folders;
  final String? environmentId;
  final Map<String, String> environmentVariables;
  final Map<String, String> collectionVariables;
  final Set<String> secretKeys;
  Map<String, String> get resolved => {
    ...collectionVariables,
    ...environmentVariables,
  };
  ScriptVariableSnapshot copyWith({
    Object? environmentId = _unchanged,
    FolderChain? folders,
    Map<String, String>? environmentVariables,
    Map<String, String>? collectionVariables,
    Set<String>? secretKeys,
  }) => ScriptVariableSnapshot(
    folders: folders ?? this.folders,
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
    folders,
    environmentVariables,
    collectionVariables,
    secretKeys,
  ];
}
