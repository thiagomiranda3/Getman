// Get/SaveCollectionsUseCase: thin use-case wrappers over
// CollectionsRepository for loading and persisting the collections tree.
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';

class GetCollectionsUseCase {
  new(this.repository);
  final CollectionsRepository repository;
  Future<List<CollectionNodeEntity>> call() => repository.getCollections();
}

class SaveCollectionsUseCase {
  new(this.repository);
  final CollectionsRepository repository;
  Future<void> call(List<CollectionNodeEntity> collections) =>
      repository.saveCollections(collections);
}
