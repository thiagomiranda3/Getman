// Local snippets and tab group membership. Stable tab IDs survive relaunch.
import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';

enum SnippetKind { body, headers, pre, post, graphql }

typedef Snippet = ({SnippetKind kind, String text});

class EditorLibrary extends Equatable {
  const EditorLibrary({
    this.groups = const {},
    this.colors = const {},
    this.collapsed = const {},
    this.snippets = const {},
  });
  final Map<String, String> groups;
  final Map<String, int> colors;
  final Set<String> collapsed;
  final Map<String, Snippet> snippets;
  EditorLibrary copyWith({
    Map<String, String>? groups,
    Map<String, int>? colors,
    Set<String>? collapsed,
    Map<String, Snippet>? snippets,
  }) => EditorLibrary(
    groups: groups ?? this.groups,
    colors: colors ?? this.colors,
    collapsed: collapsed ?? this.collapsed,
    snippets: snippets ?? this.snippets,
  );
  @override
  List<Object?> get props => [groups, colors, collapsed, snippets];
}

abstract interface class EditorLibraryRepository {
  Future<EditorLibrary> load();
  Future<void> save(EditorLibrary library);
}

Map<String, String> snippetHeaders(String text) {
  final map = <String, String>{};
  for (final line in text.split('\n')) {
    if (line.trim().isEmpty) continue;
    final at = line.indexOf(':');
    if (at <= 0 || line.substring(0, at).trim().isEmpty) {
      throw const FormatException();
    }
    final name = line.substring(0, at).trim();
    map[name] = line.substring(at + 1).trim();
  }
  return map;
}

HttpRequestConfigEntity insertSnippet(
  HttpRequestConfigEntity c,
  Snippet snippet, {
  required bool replace,
}) {
  String join(String existing) =>
      replace || existing.isEmpty ? snippet.text : '$existing\n${snippet.text}';
  final scripts = c.scripts;
  switch (snippet.kind) {
    case SnippetKind.body:
    case SnippetKind.graphql:
      return c
          .withBodyType(
            snippet.kind == SnippetKind.body ? BodyType.raw : BodyType.graphql,
          )
          .copyWith(body: join(c.body));
    case SnippetKind.pre:
      return c.copyWith(
        scripts: scripts.copyWith(preRequest: join(scripts.preRequest)),
      );
    case SnippetKind.post:
      return c.copyWith(
        scripts: scripts.copyWith(postResponse: join(scripts.postResponse)),
      );
    case SnippetKind.headers:
      final additions = snippetHeaders(snippet.text);
      final names = additions.keys.map((s) => s.toLowerCase()).toSet();
      return c.copyWith(
        headers: {
          if (!replace)
            for (final e in c.headers.entries)
              if (!names.contains(e.key.toLowerCase())) e.key: e.value,
          ...additions,
        },
        disabledHeaderKeys: {
          if (!replace)
            for (final k in c.disabledHeaderKeys)
              if (!names.contains(k.toLowerCase())) k,
        },
      );
  }
}
