// Web/no-filesystem stub for WorkspaceCollectionsDataSource: read/write are
// inert no-ops (workspace mode never activates on web).
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';

WorkspaceCollectionsDataSource createWorkspaceDataSource() =>
    _StubWorkspaceDataSource();

/// Web has no filesystem; workspace mode is desktop/mobile-only and never
/// activated on web, so these are inert.
class _StubWorkspaceDataSource implements WorkspaceCollectionsDataSource {
  @override
  Future<WorkspaceInspection> inspect(String root) async =>
      (forest: await read(root), revision: '');

  @override
  Future<void> checkExport(
    String root,
    List<CollectionNodeEntity> forest,
  ) async {}

  @override
  Future<List<CollectionNodeEntity>> read(String root) async => const [];

  @override
  Future<void> write(String root, List<CollectionNodeEntity> forest) async {}
}
