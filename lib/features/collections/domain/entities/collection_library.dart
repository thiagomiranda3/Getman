// Local annotations and reversible collection removals, keyed by stable ID.
// Smart folders hold search expressions, never duplicated request configs.
import 'package:equatable/equatable.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';

typedef TrashedNode = ({
  CollectionNodeEntity node,
  List<String> ancestors,
  int index,
  int deletedAt,
});

class CollectionLibrary extends Equatable {
  const CollectionLibrary({
    this.tags = const {},
    this.smart = const {},
    this.trash = const {},
  });
  final Map<String, Set<String>> tags;
  final Map<String, String> smart;
  final Map<String, TrashedNode> trash;

  CollectionLibrary copyWith({
    Map<String, Set<String>>? tags,
    Map<String, String>? smart,
    Map<String, TrashedNode>? trash,
  }) => CollectionLibrary(
    tags: tags ?? this.tags,
    smart: smart ?? this.smart,
    trash: trash ?? this.trash,
  );
  @override
  List<Object?> get props => [tags, smart, trash];

  CollectionLibrary tag(String id, Iterable<String> input) {
    final next = {...tags}..remove(id);
    final values = input
        .map((s) => s.trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toSet();
    if (values.isNotEmpty) next[id] = Set.unmodifiable(values);
    return copyWith(tags: Map.unmodifiable(next));
  }

  CollectionLibrary filter(String name, String? expression) {
    if (name.trim().isEmpty) return this;
    final next = {...smart}..remove(name.trim());
    if (expression != null && expression.trim().isNotEmpty) {
      next[name.trim()] = expression.trim();
    }
    return copyWith(smart: Map.unmodifiable(next));
  }

  CollectionLibrary capture(
    List<CollectionNodeEntity> roots,
    CollectionNodeEntity node,
  ) {
    return copyWith(
      trash: Map.unmodifiable({
        ...trash,
        node.id: (
          node: node,
          ancestors: CollectionsTreeHelper.ancestorFolderIds(roots, node.id),
          index: CollectionsTreeHelper.siblingIndexOf(roots, node.id),
          deletedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      }),
    );
  }

  CollectionLibrary removeTrash(
    String id, {
    List<CollectionNodeEntity>? purgeAgainst,
  }) {
    final item = trash[id];
    if (item == null) return this;
    final labels = {...tags};
    void clear(CollectionNodeEntity node) {
      if (purgeAgainst != null &&
          CollectionsTreeHelper.findNode(purgeAgainst, node.id) == null) {
        labels.remove(node.id);
      }
      node.children.forEach(clear);
    }

    if (purgeAgainst != null) clear(item.node);
    return copyWith(
      tags: Map.unmodifiable(labels),
      trash: Map.unmodifiable({...trash}..remove(id)),
    );
  }
}

abstract interface class CollectionLibraryRepository {
  Future<CollectionLibrary> load();
  Future<void> save(CollectionLibrary library);
}

bool canRestore(List<CollectionNodeEntity> roots, CollectionNodeEntity node) =>
    CollectionsTreeHelper.findNode(roots, node.id) == null &&
    node.children.every((child) => canRestore(roots, child));
