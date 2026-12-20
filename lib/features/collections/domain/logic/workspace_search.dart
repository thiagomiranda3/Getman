// Local full-text search. Return labels and identities only, never matching
// payload fragments. Smart collections run this same query on saved requests.
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';

enum SearchSource { tab, collection, example, history }

typedef TagOrigin = ({String tag, String id, String path, bool shared});
typedef SearchHit = ({
  SearchSource source,
  String id,
  String? node,
  String title,
  String method,
  Set<String> tags,
  List<TagOrigin> origins,
});
typedef WorkspaceQuery = ({
  String text,
  bool savedOnly,
  List<CollectionNodeEntity> roots,
  Map<String, Set<String>> tags,
  List<HttpRequestTabEntity> tabs,
  List<HttpRequestConfigEntity> history,
});

List<SearchHit> searchWorkspace(WorkspaceQuery input) {
  final terms = RegExp(r'[^\s"]*"[^"]*"|[^\s]+')
      .allMatches(input.text.toLowerCase())
      .map((m) => m[0]!.replaceAll('"', ''))
      .where((t) => t.isNotEmpty)
      .toList();
  final hits = <SearchHit>[];
  final favorites = <String>{};
  final origins = <String, List<TagOrigin>>{};
  final inherited = <String, Set<String>>{};
  void check(
    SearchSource source,
    String id,
    String? node,
    String title,
    HttpRequestConfigEntity c,
    Set<String> tags, {
    String note = '',
    bool favorite = false,
    HttpRequestTabEntity? tab,
  }) {
    final status = tab?.response?.statusCode ?? c.statusCode;
    final values = <String>[
      title,
      c.method,
      c.url,
      note,
      ...tags,
      ...c.headers.keys,
      ...c.headers.values,
      c.body,
      c.graphqlVariables,
      for (final f in c.formFields) ...[f.name, f.value],
      c.scripts.preRequest,
      c.scripts.postResponse,
      ...?c.responseHeaders?.keys,
      ...?c.responseHeaders?.values,
      if (c.responseBody != null) c.responseBody!,
      if (tab?.response case final r?) ...[
        r.body,
        ...r.headers.keys,
        ...r.headers.values,
      ],
      if (tab != null)
        for (final e in tab.responseHistory) ...[
          e.response.body,
          ...e.response.headers.keys,
          ...e.response.headers.values,
        ],
    ];
    for (final term in terms) {
      final filter = term.split(':').first;
      final value = term.contains(':') ? term.substring(filter.length + 1) : '';
      final matches = switch (value.isEmpty ? '' : filter) {
        'tag' => tags.contains(value),
        'method' => c.method.toLowerCase() == value,
        'status' =>
          status != null &&
              (value == '$status' || value == '${status ~/ 100}xx'),
        'favorite' => value == '$favorite',
        'in' => source.name == value,
        _ => values.any((s) => s.toLowerCase().contains(term)),
      };
      if (!matches) return;
    }
    hits.add((
      source: source,
      id: id,
      node: node,
      title: title,
      method: c.method,
      tags: tags,
      origins: origins[node] ?? const [],
    ));
  }

  void walk(
    List<CollectionNodeEntity> nodes,
    String prefix,
    Set<String> parentTags, {
    List<TagOrigin> parentOrigins = const [],
    bool parentFavorite = false,
  }) {
    for (final n in nodes) {
      final title = '$prefix${n.name}';
      final personal = input.tags[n.id] ?? const <String>{};
      final tags = {...parentTags, ...personal, ...n.sharedTags};
      final sources = origins[n.id] = [
        ...parentOrigins,
        for (final tag in personal)
          (tag: tag, id: n.id, path: title, shared: false),
        for (final tag in n.sharedTags)
          (tag: tag, id: n.id, path: title, shared: true),
      ];
      inherited[n.id] = tags;
      final favorite = parentFavorite || n.isFavorite;
      if (favorite) favorites.add(n.id);
      if (n.config case final c?) {
        check(
          SearchSource.collection,
          n.id,
          n.id,
          title,
          c,
          tags,
          note: n.description ?? '',
          favorite: favorite,
        );
      }
      if (!input.savedOnly) {
        for (final e in n.examples) {
          check(
            SearchSource.example,
            e.id,
            n.id,
            '$title / ${e.name}',
            e.config,
            tags,
            favorite: favorite,
          );
        }
      }
      walk(
        n.children,
        '$title / ',
        tags,
        parentOrigins: sources,
        parentFavorite: favorite,
      );
    }
  }

  walk(input.roots, '', {});
  if (!input.savedOnly) {
    for (final tab in input.tabs) {
      check(
        SearchSource.tab,
        tab.tabId,
        tab.collectionNodeId,
        tab.collectionName ?? tab.config.url,
        tab.config,
        inherited[tab.collectionNodeId] ?? {},
        favorite: favorites.contains(tab.collectionNodeId),
        tab: tab,
      );
    }
    for (final c in input.history) {
      check(SearchSource.history, c.id, null, c.url, c, {});
    }
  }
  return hits;
}
