// Local full-text search. Return labels and identities only, never matching
// payload fragments. Smart collections run this same query on saved requests.
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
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

/// Port-safe input for Universal search and local agent search. The tab itself
/// can own media buffers, a redirect trace and runtime state. Retain just the
/// request, result labels and searchable fields of each response.
typedef WorkspaceTabInput = ({
  String tabId,
  String? collectionNodeId,
  String? collectionName,
  HttpRequestConfigEntity config,
  int? statusCode,
  List<({String body, Map<String, String> headers})> responses,
});

List<WorkspaceTabInput> workspaceTabInputs(
  Iterable<HttpRequestTabEntity> tabs,
) => [
  for (final tab in tabs)
    (
      tabId: tab.tabId,
      collectionNodeId: tab.collectionNodeId,
      collectionName: tab.collectionName,
      config: tab.config,
      statusCode: tab.response?.statusCode,
      responses: [
        if (tab.response case final current?)
          (body: current.body, headers: current.headers),
        // The displayed entry often also occurs in the timeline.
        for (final entry in tab.responseHistory)
          if (!identical(entry.response, tab.response))
            (body: entry.response.body, headers: entry.response.headers),
      ],
    ),
];

typedef WorkspaceQuery = ({
  String text,
  bool savedOnly,
  List<CollectionNodeEntity> roots,
  Map<String, Set<String>> tags,
  List<WorkspaceTabInput> tabs,
  List<HttpRequestConfigEntity> history,
});

final _term = RegExp(r'[^\s"]*"[^"]*"|[^\s]+');

Iterable<String> _terms(String text) => _term
    .allMatches(text.toLowerCase())
    .map((m) => m[0]!.replaceAll('"', ''))
    .where((t) => t.isNotEmpty);

/// Source filters are conjunctive. One recognized restriction is enough to
/// exclude other sources. Open tabs still need the tree for inherited tags.
({bool tree, bool tabs, bool history}) workspaceSearchSources(
  String text, {
  required bool savedOnly,
}) {
  if (savedOnly) return (tree: true, tabs: false, history: false);
  for (final term in _terms(text)) {
    switch (term) {
      case 'in:history':
        return (tree: false, tabs: false, history: true);
      case 'in:tab':
        return (tree: true, tabs: true, history: false);
      case 'in:collection':
      case 'in:example':
        return (tree: true, tabs: false, history: false);
    }
  }
  return (tree: true, tabs: true, history: true);
}

/// Ignore panel names and transient tab state. Check the same immutable
/// sources used by [workspaceTabInputs] without walking response bodies.
bool workspaceSearchTabsChanged(List<PanelEntity> a, List<PanelEntity> b) {
  if (identical(a, b)) return false;
  if (a.length != b.length) return true;
  for (var i = 0; i < a.length; i++) {
    final before = a[i].tabs;
    final after = b[i].tabs;
    if (identical(before, after)) continue;
    if (before.length != after.length) return true;
    for (var j = 0; j < before.length; j++) {
      final x = before[j];
      final y = after[j];
      if (identical(x, y)) continue;
      if (x.tabId != y.tabId ||
          x.collectionName != y.collectionName ||
          x.collectionNodeId != y.collectionNodeId ||
          !identical(x.config, y.config) ||
          !identical(x.response, y.response) ||
          !identical(x.responseHistory, y.responseHistory)) {
        return true;
      }
    }
  }
  return false;
}

/// Every term must match. Run cheap exclusions first, even if the user
/// wrote the phrase first, and fold each candidate text at most once.
class _Criteria {
  new(String text) {
    for (final term in _terms(text)) {
      final colon = term.indexOf(':');
      if (colon > 0 && colon < term.length - 1) {
        final key = term.substring(0, colon);
        if (_keys.contains(key)) {
          _filters.add((key, term.substring(colon + 1)));
          continue;
        }
      }
      _phrases.add(term);
    }
  }

  static const _keys = {'tag', 'method', 'status', 'favorite', 'in'};
  final _filters = <(String, String)>[];
  final _phrases = <String>{};

  bool get needsText => _phrases.isNotEmpty;

  bool accepts(
    SearchSource source,
    String method,
    int? status,
    Set<String> tags,
    bool favorite,
  ) {
    for (final (key, value) in _filters) {
      final matches = switch (key) {
        'tag' => tags.contains(value),
        'method' => method.toLowerCase() == value,
        'status' =>
          status != null &&
              (value == '$status' || value == '${status ~/ 100}xx'),
        'favorite' => value == '$favorite',
        'in' => source.name == value,
        _ => false,
      };
      if (!matches) return false;
    }
    return true;
  }

  bool matchesText(List<String> fields) {
    if (_phrases.length == 1) {
      final phrase = _phrases.single;
      for (final field in fields) {
        if (field.isNotEmpty && field.toLowerCase().contains(phrase)) {
          return true;
        }
      }
      return false;
    }
    final remaining = _phrases.toList();
    for (final field in fields) {
      if (field.isEmpty) continue;
      final value = field.toLowerCase();
      for (var i = remaining.length - 1; i >= 0; i--) {
        if (value.contains(remaining[i])) remaining.removeAt(i);
      }
      if (remaining.isEmpty) return true;
    }
    return false;
  }
}

List<SearchHit> searchWorkspace(WorkspaceQuery input) =>
    _matches(input).whereType<SearchHit>().toList();

/// On the web large scans share the UI event loop. Keep whole records and
/// Unicode strings intact and let the owner retire a job between slices.
/// A cancelled search never publishes the partial list.
Future<List<SearchHit>?> searchWorkspaceInSlices(
  WorkspaceQuery input, {
  required bool Function() current,
  required Future<void> Function() yieldControl,
  Duration budget = const Duration(milliseconds: 3),
}) async {
  if (!current()) return null;
  final hits = <SearchHit>[];
  final elapsed = Stopwatch()..start();
  for (final hit in _matches(input)) {
    if (hit != null) hits.add(hit);
    if (elapsed.elapsedMicroseconds < budget.inMicroseconds) continue;
    await yieldControl();
    if (!current()) return null;
    elapsed.reset();
  }
  return hits;
}

// A miss is also a chance to yield. A query with zero results can be the
// most expensive one, especially across many large responses.
Iterable<SearchHit?> _matches(WorkspaceQuery input) sync* {
  final criteria = _Criteria(input.text);
  final favorites = <String>{};
  final origins = <String, List<TagOrigin>>{};
  final inherited = <String, Set<String>>{};
  SearchHit? check(
    SearchSource source,
    String id,
    String? node,
    String title,
    HttpRequestConfigEntity c,
    Set<String> tags, {
    String note = '',
    bool favorite = false,
    WorkspaceTabInput? tab,
  }) {
    final status = tab?.statusCode ?? c.statusCode;
    if (!criteria.accepts(source, c.method, status, tags, favorite)) {
      return null;
    }
    if (criteria.needsText &&
        !criteria.matchesText(<String>[
          title,
          c.method,
          c.url,
          note,
          ...tags,
          ...c.headers.keys,
          ...c.headers.values,
          ...?c.responseHeaders?.keys,
          ...?c.responseHeaders?.values,
          if (tab != null)
            for (final r in tab.responses) ...[
              ...r.headers.keys,
              ...r.headers.values,
            ],
          for (final f in c.formFields) ...[f.name, f.value],
          c.graphqlVariables,
          c.scripts.preRequest,
          c.scripts.postResponse,
          c.body,
          if (c.responseBody != null) c.responseBody!,
          if (tab != null)
            for (final r in tab.responses) r.body,
        ])) {
      return null;
    }
    return (
      source: source,
      id: id,
      node: node,
      title: title,
      method: c.method,
      tags: tags,
      origins: origins[node] ?? const [],
    );
  }

  Iterable<SearchHit?> walk(
    List<CollectionNodeEntity> nodes,
    String prefix,
    Set<String> parentTags, {
    List<TagOrigin> parentOrigins = const [],
    bool parentFavorite = false,
  }) sync* {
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
        yield check(
          SearchSource.collection,
          n.id,
          n.id,
          title,
          c,
          tags,
          note: n.description ?? '',
          favorite: favorite,
        );
      } else {
        yield null;
      }
      if (!input.savedOnly) {
        for (final e in n.examples) {
          yield check(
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
      if (n.children.isEmpty) continue;
      yield* walk(
        n.children,
        '$title / ',
        tags,
        parentOrigins: sources,
        parentFavorite: favorite,
      );
    }
  }

  yield* walk(input.roots, '', {});
  if (!input.savedOnly) {
    for (final tab in input.tabs) {
      yield check(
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
      yield check(SearchSource.history, c.id, null, c.url, c, {});
    }
  }
}
