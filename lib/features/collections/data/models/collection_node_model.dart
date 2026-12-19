// Hive model for a collections-tree node (box: 'collections', typeId 3).
// Converts CollectionNode <-> CollectionNodeEntity; nests SavedExampleModel
// (examples) and HttpRequestConfig (config); consumed by
// CollectionsLocalDataSourceImpl / CollectionsRepositoryImpl.
import 'dart:convert';

import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/features/collections/data/models/saved_example_model.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/history/data/models/request_config_model.dart';
import 'package:hive_ce/hive.dart';
import 'package:uuid/uuid.dart';

part 'collection_node_model.g.dart';

@HiveType(typeId: 3)
class CollectionNode extends HiveObject {
  new({
    required this.name,
    String? id,
    this.isFolder = true,
    List<CollectionNode>? children,
    this.config,
    this.isFavorite = false,
    this.description,
    List<SavedExampleModel>? examples,
    Map<String, String>? variables,
    List<String>? secretKeys,
    this.defaultsJson,
    this.sharedTags,
  }) : id = id ?? const Uuid().v4(),
       children = children ?? [],
       examples = examples ?? [],
       variables = variables ?? {},
       secretKeys = secretKeys ?? [];

  factory fromEntity(CollectionNodeEntity entity) => CollectionNode(
    id: entity.id,
    name: entity.name,
    isFolder: entity.isFolder,
    children: entity.children.map(CollectionNode.fromEntity).toList(),
    config: entity.config != null
        ? HttpRequestConfig.fromEntity(entity.config!)
        : null,
    isFavorite: entity.isFavorite,
    description: entity.description,
    examples: entity.examples.map(SavedExampleModel.fromEntity).toList(),
    variables: Map<String, String>.from(entity.variables),
    secretKeys: entity.secretKeys.toList(),
    sharedTags: entity.sharedTags.isEmpty
        ? null
        : (entity.sharedTags.toList()..sort()),
    defaultsJson: entity.folderDefaults.isEmpty
        ? null
        : jsonEncode(entity.folderDefaults.toJson()),
  );
  @HiveField(0)
  String id;

  @HiveField(1)
  String name;

  @HiveField(2)
  bool isFolder;

  @HiveField(3)
  List<CollectionNode> children;

  @HiveField(4)
  HttpRequestConfig? config;

  @HiveField(5)
  bool isFavorite;

  @HiveField(6)
  String? description;

  @HiveField(7)
  List<SavedExampleModel> examples;

  @HiveField(8)
  Map<String, String> variables;

  @HiveField(9)
  List<String> secretKeys;

  @HiveField(10)
  String? defaultsJson;

  @HiveField(11)
  List<String>? sharedTags;

  CollectionNodeEntity toEntity() => CollectionNodeEntity(
    id: id,
    name: name,
    isFolder: isFolder,
    children: children.map((c) => c.toEntity()).toList(),
    config: config?.toEntity(),
    isFavorite: isFavorite,
    description: description,
    examples: examples.map((e) => e.toEntity()).toList(),
    variables: Map<String, String>.from(variables),
    secretKeys: secretKeys.toSet(),
    sharedTags: sharedTags?.toSet() ?? const {},
    folderDefaults: FolderDefaults.fromJson(
      defaultsJson == null ? null : jsonDecode(defaultsJson!),
    ),
  );
}
