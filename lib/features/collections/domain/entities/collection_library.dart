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
  const new({
    this.tags = const {},
    this.smart = const {},
    this.operations = const {},
    this.sourceOrder = const {},
    this.trash = const {},
    this.workspacePaused = false,
  });
  final Map<String, Set<String>> tags;
  final Map<String, String> operations;
  final Map<String, int> sourceOrder;
  final Map<String, String> smart;
  final Map<String, TrashedNode> trash;

  /// A mirror failed or both sides changed. Do not let the next boot
  /// replace local edits with the folder until an explicit reload.
  final bool workspacePaused;

  CollectionLibrary copyWith({
    Map<String, Set<String>>? tags,
    Map<String, String>? operations,
    Map<String, int>? sourceOrder,
    Map<String, String>? smart,
    Map<String, TrashedNode>? trash,
    bool? workspacePaused,
  }) => CollectionLibrary(
    tags: tags ?? this.tags,
    smart: smart ?? this.smart,
    operations: operations ?? this.operations,
    sourceOrder: sourceOrder ?? this.sourceOrder,
    trash: trash ?? this.trash,
    workspacePaused: workspacePaused ?? this.workspacePaused,
  );
  @override
  List<Object?> get props => [
    tags,
    smart,
    trash,
    operations,
    sourceOrder,
    workspacePaused,
  ];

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
    final links = {...operations};
    final positions = {...sourceOrder};
    void clear(CollectionNodeEntity node) {
      if (purgeAgainst != null &&
          CollectionsTreeHelper.findNode(purgeAgainst, node.id) == null) {
        labels.remove(node.id);
        links.remove(node.id);
        positions.remove(node.id);
      }
      node.children.forEach(clear);
    }

    if (purgeAgainst != null) clear(item.node);
    return copyWith(
      tags: Map.unmodifiable(labels),
      operations: Map.unmodifiable(links),
      sourceOrder: Map.unmodifiable(positions),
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

/// Preserve explicit source order only in the local tree view. Unrelated
/// collections retain their ordinary alphabetical order and object identity.
List<CollectionNodeEntity> inSourceOrder(
  List<CollectionNodeEntity> nodes,
  Map<String, int> positions,
) {
  if (positions.isEmpty ||
      nodes.length < 2 ||
      !nodes.any((n) => positions.containsKey(n.id))) {
    return nodes;
  }
  final sorted = nodes.indexed.toList()
    ..sort((a, b) {
      if (a.$2.isFavorite != b.$2.isFavorite) return a.$2.isFavorite ? -1 : 1;
      final left = positions[a.$2.id];
      final right = positions[b.$2.id];
      if (left == null && right == null) return a.$1.compareTo(b.$1);
      if (left == null) return 1;
      if (right == null) return -1;
      return left.compareTo(right);
    });
  return sorted.map((e) => e.$2).toList();
}

Map<String, int> sourceOrderFor(CollectionNodeEntity root) {
  final result = <String, int>{};
  void visit(CollectionNodeEntity node) {
    for (final (i, n) in node.children.indexed) {
      result[n.id] = i;
      visit(n);
    }
  }

  visit(root);
  return result;
}
