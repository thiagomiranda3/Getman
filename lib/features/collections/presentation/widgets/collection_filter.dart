// Search the collection tree while keeping ancestors of matches.
part of 'package:getman/features/collections/presentation/widgets/collections_list.dart';

// Normalize immutable search text lazily and let removed nodes be collected.
final _searchFields = Expando<({String name, String url, String method})>();

class _CollectionFilter {
  new(String query, this.tags) : lowerQuery = query.toLowerCase();
  final String lowerQuery;
  final Map<String, Set<String>> tags;
  late final String tagQuery = lowerQuery.startsWith('#')
      ? lowerQuery.substring(1)
      : lowerQuery;
  List<CollectionNodeEntity> filter(List<CollectionNodeEntity> nodes) {
    final result = <CollectionNodeEntity>[];
    for (final node in nodes) {
      if (node.sharedTags.any((tag) => tag.contains(tagQuery)) ||
          (tags[node.id]?.any((tag) => tag.contains(tagQuery)) ?? false)) {
        result.add(node);
        continue;
      }
      final fields = _searchFields[node] ??= (
        name: node.name.toLowerCase(),
        url: node.config?.url.toLowerCase() ?? '',
        method: node.config?.method.toLowerCase() ?? '',
      );
      final matchesSelf =
          fields.name.contains(lowerQuery) ||
          fields.url.contains(lowerQuery) ||
          fields.method.contains(lowerQuery);
      if (node.isFolder) {
        final filteredChildren = filter(node.children);
        if (matchesSelf || filteredChildren.isNotEmpty) {
          result.add(node.copyWith(children: filteredChildren));
        }
      } else if (matchesSelf) {
        result.add(node);
      }
    }
    return result;
  }
}
