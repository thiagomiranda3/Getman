// Abstract data source for mirroring the collections forest to a workspace
// directory on disk; implemented by the io/stub pair selected in
// workspace_data_source_factory.dart.
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';

/// One read of a chosen folder. The ephemeral revision covers the file
/// paths and contents before missing or repeated IDs are repaired in memory.
typedef WorkspaceInspection = ({
  List<CollectionNodeEntity> forest,
  String revision,
});

/// The selected destination overlaps a separate workspace or would claim
/// files that were not part of the tree Getman read. Never include a path.
class WorkspaceOverlap implements Exception {
  const new();
}

/// Reads/writes the collection forest to a workspace directory on disk.
/// Native-only; on web a no-op stub is used (web never sets a workspace path).
abstract class WorkspaceCollectionsDataSource {
  /// Reconstructs the forest from the workspace at [root].
  ///
  /// Throws when [root] does not exist (unmounted drive, deleted folder): a
  /// missing root must never masquerade as an empty workspace — callers
  /// replace the in-app tree with the result, so `[]` would wipe it.
  Future<List<CollectionNodeEntity>> read(String root);

  /// Read the same tree as [read], including a revision for confirmation.
  /// Does not connect to the folder or write anything into it.
  Future<WorkspaceInspection> inspect(String root);

  /// Checks the proposed destination before a first export, without writing.
  /// A successful preview does not replace the check inside [write].
  Future<void> checkExport(String root, List<CollectionNodeEntity> forest);

  /// Mirrors [forest] to disk under [root], reconciling orphaned files.
  Future<void> write(String root, List<CollectionNodeEntity> forest);
}
