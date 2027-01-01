// Native collection RPC. A tree edit shares the unchanged immutable roots
// with the previous tree. Reference them in the owner's existing snapshot
// instead of copying their entire request graphs through SendPort again.
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';

class CollectionRootDelta {
  const new _({required this.changed, required this.retained});

  final List<CollectionNodeEntity> changed;
  final List<String> retained;
}

/// One per connection, shared by every repository proxy. Never queue behind
/// another save here: send a complete snapshot if the last one is in flight.
class CollectionTransfer {
  int _revision = 0;
  Map<String, WeakReference<CollectionNodeEntity>> _confirmed = const {};

  void invalidate() {
    _revision++;
    _confirmed = const {};
  }

  // Weak references keep even an abandoned workspace out of this cache.
  // Repeated ids cannot unambiguously identify a stored root.
  static Map<String, WeakReference<CollectionNodeEntity>>? _index(
    List<CollectionNodeEntity> roots,
  ) {
    final index = <String, WeakReference<CollectionNodeEntity>>{};
    for (final root in roots) {
      if (index.containsKey(root.id)) return null;
      index[root.id] = WeakReference(root);
    }
    return index;
  }

  Future<Object?> read(Future<Object?> pending) {
    invalidate();
    final revision = _revision;
    return pending.then((result) {
      if (revision == _revision && result is List<CollectionNodeEntity>) {
        _confirmed = _index(result) ?? const {};
      }
      return result;
    });
  }

  Future<Object?> save(Object? roots, Future<Object?> Function(Object?) send) {
    final previous = _confirmed;
    invalidate();
    final revision = _revision;
    if (roots is! List<CollectionNodeEntity>) return send(roots);
    final next = _index(roots);
    if (next == null) return send(roots);
    final changed = <CollectionNodeEntity>[];
    final retained = <String>[];
    if (previous.isNotEmpty) {
      for (final root in roots) {
        if (identical(previous[root.id]?.target, root)) {
          retained.add(root.id);
        } else {
          changed.add(root);
        }
      }
    }
    final payload = retained.isEmpty
        ? roots
        : CollectionRootDelta._(changed: changed, retained: retained);
    return send(payload).then((result) {
      if (revision == _revision) _confirmed = next;
      return result;
    });
  }
}
