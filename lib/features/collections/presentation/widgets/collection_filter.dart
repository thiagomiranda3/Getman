// Search the collection tree while keeping ancestors of matches.
part of 'package:getman/features/collections/presentation/widgets/collections_list.dart';

// A sidebar owns just its current projection. The source tree and tag map
// are immutable. Extending a query can only remove matches, unless either
// input changed (even an earlier miss can now match a new name or tag).
class _CollectionFilter {
  final _fields = Expando<({String name, String url, String method})>();
  List<CollectionNodeEntity> _source = const [];
  Map<String, Set<String>> _tags = const {};
  String _query = '';
  String _tagQuery = '';
  List<CollectionNodeEntity> matches = const [];

  List<CollectionNodeEntity> filter(
    List<CollectionNodeEntity> nodes,
    Map<String, Set<String>> tags,
    String lowerQuery,
  ) {
    final sameSource = identical(nodes, _source);
    final current = sameSource && identical(tags, _tags);
    if (current && lowerQuery == _query) return matches;
    final refine =
        current && _query.isNotEmpty && lowerQuery.startsWith(_query);
    _source = nodes;
    _tags = lowerQuery.isEmpty ? const {} : tags;
    _query = lowerQuery;
    _tagQuery = lowerQuery.startsWith('#')
        ? lowerQuery.substring(1)
        : lowerQuery;
    if (lowerQuery.isEmpty) return matches = nodes;
    final next = _filter(refine ? matches : nodes);
    if (!refine && sameSource && _sameRows(matches, next)) return matches;
    return matches = next;
  }

  // Backspacing or editing a private tag can widen the search. Compare
  // row identities only within the same immutable source snapshot. The
  // filter may copy folders, but it never clones requests or examples.
  bool _sameRows(List<CollectionNodeEntity> a, List<CollectionNodeEntity> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final left = a[i];
      final right = b[i];
      if (identical(left, right)) continue;
      if (!left.isFolder ||
          left.id != right.id ||
          !_sameRows(left.children, right.children)) {
        return false;
      }
    }
    return true;
  }

  // Keep lists and folders by identity until the first difference. If
  // every match survives a refinement the mounted TreeView stays intact.
  List<CollectionNodeEntity> _filter(List<CollectionNodeEntity> nodes) {
    List<CollectionNodeEntity>? result;
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      final match = _match(node);
      if (result == null) {
        if (identical(node, match)) continue;
        result = nodes.take(i).toList();
      }
      if (match != null) result.add(match);
    }
    return result ?? nodes;
  }

  CollectionNodeEntity? _match(CollectionNodeEntity node) {
    if (node.sharedTags.isNotEmpty && node.sharedTags.any(_matchesTag) ||
        (_tags.isNotEmpty && (_tags[node.id]?.any(_matchesTag) ?? false))) {
      return node;
    }
    final fields = _fields[node] ??= (
      name: node.name.toLowerCase(),
      url: node.config?.url.toLowerCase() ?? '',
      method: node.config?.method.toLowerCase() ?? '',
    );
    final matchesSelf =
        fields.name.contains(_query) ||
        fields.url.contains(_query) ||
        fields.method.contains(_query);
    if (!node.isFolder) return matchesSelf ? node : null;
    final children = _filter(node.children);
    if (!matchesSelf && children.isEmpty) return null;
    return identical(children, node.children)
        ? node
        : node.copyWith(children: children);
  }

  bool _matchesTag(String tag) => tag.contains(_tagQuery);
}
