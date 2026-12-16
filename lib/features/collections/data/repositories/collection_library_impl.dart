// The storage worker encodes the full deleted subtree using the portable
// collection adapter, including saved examples and local variable flags.
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';

class BackgroundCollectionLibrary implements CollectionLibraryRepository {
  const BackgroundCollectionLibrary(this.storage);
  final StorageConnection storage;
  @override
  Future<CollectionLibrary> load() =>
      storage.invoke(StorageOperation.collectionLibraryGet);
  @override
  Future<void> save(CollectionLibrary library) =>
      storage.invoke(StorageOperation.collectionLibraryPut, library);
}
