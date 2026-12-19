// Lightweight GraphQL field completion and advisory unknown-field checks.
// Token offsets are UTF-16 editor offsets. Ignore arguments, aliases, strings,
// comments, directives and spreads. Unknown branches stop type propagation.
import 'package:getman/features/tabs/domain/logic/body_completion.dart';
import 'package:getman/features/tabs/domain/logic/graphql_schema.dart';

typedef GraphAnalysis = ({
  String? unknown,
  BodyCompletionTarget? target,
  List<GraphField> suggestions,
});

const GraphAnalysis _none = (
  unknown: null,
  target: null,
  suggestions: <GraphField>[],
);
final _token = RegExp(
  r'#[^\r\n]*|"""[\s\S]*?(?:"""|$)|"(?:[^"\\\n]|\\.)*(?:"|$)|'
  r'\{\{[^{}]*\}\}|\.\.\.|[_a-zA-Z][_a-zA-Z0-9]*|[{}():@]',
);
final _identifier = RegExp('^[_a-zA-Z]');

/// Index once on explicit schema load, not on every editor notification.
class GraphIndex {
  new(GraphSchema schema)
    : roots = {for (final e in schema.roots.entries) e.value: e.key},
      types = {
        for (final e in schema.types.entries)
          e.key: {for (final field in e.value) field.name: field},
      };

  final Map<String, String> roots;
  final Map<String, Map<String, GraphField>> types;

  GraphAnalysis analyze(String query, {int? caret, bool explicit = false}) {
    if (query.length > 65536 ||
        (caret != null && (caret < 0 || caret > query.length))) {
      return _none;
    }
    final tokens = _token.allMatches(query).toList(growable: false);
    final parents = <String?>[];
    var next = roots['query'];
    String? unknown;
    var arguments = 0;
    var fragment = false;
    var directive = false;

    GraphAnalysis complete(int start, int end) {
      final fields = parents.isEmpty ? null : types[parents.last];
      if (fields == null || arguments != 0 || directive || fragment) {
        return _none;
      }
      final prefix = query.substring(start, caret);
      if (prefix.isEmpty && !explicit) return _none;
      final candidates = fields.values
          .where(
            (field) =>
                field.name.toLowerCase().startsWith(prefix.toLowerCase()) &&
                (explicit || field.name != prefix),
          )
          .take(50)
          .toList();
      return (
        unknown: unknown,
        target: BodyCompletionTarget(
          kind: BodyCompletionKind.graphField,
          query: prefix,
          replaceStart: start,
          replaceEnd: end,
        ),
        suggestions: candidates,
      );
    }

    for (var i = 0; i < tokens.length; i++) {
      final match = tokens[i];
      final token = match[0]!;
      final identifier = _identifier.hasMatch(token);
      final alias = i + 1 < tokens.length && tokens[i + 1][0] == ':';
      if (caret != null) {
        if (caret < match.start) return complete(caret, caret);
        if (identifier && caret <= match.end) {
          if (alias) return _none;
          return complete(match.start, match.end);
        }
        if (caret < match.end ||
            (token.startsWith('#') && caret == match.end)) {
          return token == '}' && caret == match.start
              ? complete(caret, caret)
              : _none;
        }
      }
      if (token == '(') {
        arguments++;
      } else if (token == ')') {
        if (arguments > 0) arguments--;
      } else if (arguments != 0 || token.startsWith('#')) {
        continue;
      } else if (token == '{') {
        parents.add(next);
        next = null;
        fragment = false;
      } else if (token == '}') {
        if (parents.isNotEmpty) parents.removeLast();
        next = parents.isEmpty ? roots['query'] : null;
      } else if (token == '@') {
        directive = true;
      } else if (token == '...') {
        fragment = true;
        next = parents.lastOrNull;
      } else if (identifier) {
        if (directive) {
          directive = false;
        } else if (fragment && token == 'on') {
          if (i + 1 < tokens.length) next = tokens[++i][0];
          fragment = false;
        } else if (fragment) {
          fragment = false;
        } else if (parents.isEmpty) {
          if (token == 'fragment') {
            fragment = true;
            if (i + 1 < tokens.length) i++;
          } else if (i == 0 ||
              tokens[i - 1][0] == '}' ||
              tokens[i - 1][0]!.startsWith('#')) {
            next = roots[token] ?? roots['query'];
          }
        } else if (!alias) {
          final parent = parents.last;
          final fields = types[parent];
          final field = fields?[token];
          if (fields != null && field == null && !token.startsWith('__')) {
            unknown ??= '$parent.$token';
          }
          next = field?.target;
        }
      }
    }
    if (caret != null) return complete(caret, caret);
    return (unknown: unknown, target: null, suggestions: const <GraphField>[]);
  }
}
