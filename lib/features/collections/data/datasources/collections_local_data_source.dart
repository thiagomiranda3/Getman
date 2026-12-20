// Hive data source for the collections tree (box: 'collections', typeId 3),
// keyed by root node id so an edit rewrites only the affected root subtree.
// migrateLegacyKeysIfNeeded re-keys a legacy auto-increment-int-keyed box on
// the first cold-start read. Full replaces go through replaceAllKeyedInBox —
// never clear()-then-write, which wipes the box on a mid-replace crash (H2b).
import 'package:getman/core/error/exceptions.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/core/storage/hive_helpers.dart';
import 'package:getman/core/storage/vault_boxes.dart';
import 'package:getman/features/collections/data/models/collection_node_model.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';

abstract class CollectionsLocalDataSource {
  Future<List<CollectionNode>> getCollections();

  /// Full keyed replace: upserts every root keyed by id, then deletes roots
  /// no longer present. Never `clear()` — a crash mid-replace must leave the
  /// previous roots on disk, not an empty box (H2b).
  Future<void> saveCollections(List<CollectionNode> collections);

  /// Upserts the given root subtrees by id (leaves other roots untouched).
  Future<void> putRoots(List<CollectionNode> roots);

  /// Deletes the roots with the given ids.
  Future<void> deleteRoots(Iterable<String> ids);
}

/// Collections persist keyed by **root node id** (not the legacy auto-increment
/// int keys), so an edit can rewrite only the affected root subtree instead of
/// the whole forest (L12). Root order is not stored — the BLoC re-sorts on load
/// (favorites → folders → leaves, alphabetical), so `box.values` order is moot.
class CollectionsLocalDataSourceImpl implements CollectionsLocalDataSource {
  static Box<CollectionNode> _box() =>
      localBox<CollectionNode>(HiveBoxes.collections);

  @override
  Future<List<CollectionNode>> getCollections() async {
    try {
      await migrateLegacyKeysIfNeeded();
      return _box().values.toList();
    } catch (e) {
      throw PersistenceException('Failed to read collections', cause: e);
    }
  }

  @override
  Future<void> saveCollections(List<CollectionNode> collections) async {
    try {
      await replaceAllKeyedInBox(_box(), {
        for (final c in collections) c.id: c,
      });
    } catch (e) {
      throw PersistenceException('Failed to save collections', cause: e);
    }
  }

  @override
  Future<void> putRoots(List<CollectionNode> roots) async {
    try {
      await _box().putAll({for (final r in roots) r.id: r});
    } catch (e) {
      throw PersistenceException('Failed to save collections', cause: e);
    }
  }

  @override
  Future<void> deleteRoots(Iterable<String> ids) async {
    try {
      await _box().deleteAll(ids);
    } catch (e) {
      throw PersistenceException('Failed to delete collections', cause: e);
    }
  }

  /// One-time migration from the legacy auto-increment int-keyed layout: re-key
  /// every root by its node id so later id-keyed put/delete overwrite the same
  /// logical root. No-op once the keys are strings. Runs on the cold-start path
  /// before collections are first read.
  ///
  /// Uses the keyed non-destructive replace (put by id, then delete the int
  /// keys) — never clear()-then-write, which wiped the box if the process died
  /// between the phases (H2b). A crash mid-migration instead leaves roots
  /// under both keyings; the int keys make this guard re-run on the next boot
  /// and the by-id map dedups, so it self-heals.
  static Future<void> migrateLegacyKeysIfNeeded() async {
    final box = _box();
    if (box.isEmpty || !box.keys.any((k) => k is int)) return;
    // Detach each root via an entity round-trip: a HiveObject still stored
    // under its legacy int key cannot be put under a second (id) key.
    final detached = {
      for (final r in box.values) r.id: CollectionNode.fromEntity(r.toEntity()),
    };
    await replaceAllKeyedInBox(box, detached);
  }
}
