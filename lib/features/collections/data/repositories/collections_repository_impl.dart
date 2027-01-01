// CollectionsRepositoryImpl: translates CollectionsLocalDataSource models to
// CollectionNodeEntity and back. Diffs per-root against the last-persisted
// snapshot so saveCollections rewrites only changed/removed root subtrees
// (L12 per-root diff) instead of the whole forest on every edit.
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/error/guard.dart';
import 'package:getman/features/collections/data/datasources/collections_local_data_source.dart';
import 'package:getman/features/collections/data/models/collection_node_model.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';

class CollectionsRepositoryImpl implements CollectionsRepository {
  new(this.localDataSource);
  final CollectionsLocalDataSource localDataSource;

  /// Snapshot of the roots last written to disk, by id. Lets [saveCollections]
  /// rewrite only the roots whose subtree changed (and delete removed ones)
  /// rather than serializing + writing the entire forest on every edit (L12,
  /// per-root diff). Null until [getCollections] (or a save) establishes the
  /// disk state — in which case we fall back to a full keyed replace.
  Map<String, CollectionNodeEntity>? _persisted;

  void invalidateSnapshot() => _persisted = null;

  @override
  Future<List<CollectionNodeEntity>> getCollections() =>
      guardPersistence(() async {
        final models = await localDataSource.getCollections();
        final entities = models.map((m) => m.toEntity()).toList();
        _persisted = {for (final e in entities) e.id: e};
        return entities;
      });

  @override
  Future<void> saveCollections(
    List<CollectionNodeEntity> collections, {
    List<String> retainedIds = const [],
  }) => guardPersistence(() async {
    final snapshot = _persisted;
    // putRoots can land before deleteRoots fails. A retry, even an undo to
    // the original tree, must reconcile against the entire box in that case.
    _persisted = null;
    final current = {for (final root in collections) root.id: root};
    // Native storage can omit unchanged roots after an acknowledged save.
    // An unknown or ambiguous reference must never become a deletion.
    for (final id in retainedIds) {
      final root = snapshot?[id];
      if (root == null || current.containsKey(id)) {
        throw const PersistenceFailure('Unknown collection snapshot');
      }
      current[id] = root;
    }
    if (snapshot == null ||
        current.length != collections.length + retainedIds.length) {
      // Unknown disk state or duplicate ids: the last keyed record wins.
      await localDataSource.saveCollections(
        current.values.map(CollectionNode.fromEntity).toList(),
      );
    } else {
      // A root's entity is non-equal (Equatable) iff anything in its subtree
      // changed, so only touched roots are re-serialized + written.
      final changed = collections.where((e) => snapshot[e.id] != e).toList();
      final removed = snapshot.keys
          .where((id) => !current.containsKey(id))
          .toList();
      if (changed.isNotEmpty) {
        await localDataSource.putRoots(
          changed.map(CollectionNode.fromEntity).toList(),
        );
      }
      if (removed.isNotEmpty) {
        await localDataSource.deleteRoots(removed);
      }
    }
    _persisted = current;
  });
}
