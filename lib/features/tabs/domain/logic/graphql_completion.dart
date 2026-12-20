// Lightweight GraphQL field and argument completion. Token offsets are UTF-16
// editor offsets. Only propagate known selection types. Never resolve spreads
// or inspect quoted content, comments, nested input objects or directives.
import 'package:getman/features/tabs/domain/logic/body_completion.dart';
import 'package:getman/features/tabs/domain/logic/graphql_schema.dart';

typedef _Choice = ({String name, String type});
typedef GraphAnalysis = ({
  String? unknown,
  String? missing,
  BodyCompletionTarget? target,
  List<_Choice> suggestions,
});

const GraphAnalysis _none = (
  unknown: null,
  missing: null,
  target: null,
  suggestions: <_Choice>[],
);
final _token = RegExp(
  r'#[^\r\n]*|"""[\s\S]*?(?:"""|$)|"(?:[^"\\\n]|\\.)*(?:"|$)|'
  r'\{\{[^{}]*\}\}|\.\.\.|\$[_a-zA-Z0-9]*|[_a-zA-Z][_a-zA-Z0-9]*|'
  r'-?[0-9.]+(?:[eE][+-]?[0-9]+)?|[{}():@!\[\]=]',
);
final _identifier = RegExp('^[_a-zA-Z]');

GraphAnalysis _complete(
  String query,
  int caret,
  RegExpMatch? token,
  Iterable<_Choice> choices, {
  required bool explicit,
  bool appendColon = false,
}) {
  final start = token?.start ?? caret;
  final prefix = query.substring(start, caret);
  if (prefix.isEmpty && !explicit) return _none;
  return (
    unknown: null,
    missing: null,
    target: BodyCompletionTarget(
      kind: BodyCompletionKind.graphField,
      query: prefix,
      replaceStart: start,
      replaceEnd: token?.end ?? caret,
      appendColon: appendColon,
    ),
    suggestions: choices
        .where(
          (f) =>
              f.name.toLowerCase().startsWith(prefix.toLowerCase()) &&
              (explicit || f.name != prefix || appendColon),
        )
        .take(50)
        .toList(),
  );
}

typedef _Variable = ({String type, bool hasDefault});

// Only top-level operation declarations belong to this selection.
Map<String, _Variable> _variables(List<RegExpMatch> tokens, int from, int end) {
  final result = <String, _Variable>{};
  for (var i = from; i + 2 < end; i++) {
    final name = tokens[i][0]!;
    if (!name.startsWith(r'$') || tokens[i + 1][0] != ':') continue;
    var j = i + 2;
    final type = StringBuffer();
    while (j < end) {
      final part = tokens[j][0]!;
      if (part != '[' &&
          part != ']' &&
          part != '!' &&
          !_identifier.hasMatch(part)) {
        break;
      }
      type.write(part);
      j++;
    }
    result[name] = (
      type: type.toString(),
      hasDefault:
          j + 1 < end && tokens[j][0] == '=' && tokens[j + 1][0] != 'null',
    );
  }
  return result;
}

bool _compatible(_Variable variable, String expectedType, bool hasDefault) {
  var expected = expectedType;
  var type = variable.type;
  if (type.length > 256) return false;
  if (expected.endsWith('!') &&
      !type.endsWith('!') &&
      !variable.hasDefault &&
      !hasDefault) {
    return false;
  }
  type = type.replaceFirst(RegExp(r'!$'), '');
  expected = expected.replaceFirst(RegExp(r'!$'), '');
  while (type.startsWith('[') &&
      type.endsWith(']') &&
      expected.startsWith('[') &&
      expected.endsWith(']')) {
    type = type.substring(1, type.length - 1);
    expected = expected.substring(1, expected.length - 1);
    if (expected.endsWith('!') && !type.endsWith('!')) return false;
    type = type.replaceFirst(RegExp(r'!$'), '');
    expected = expected.replaceFirst(RegExp(r'!$'), '');
  }
  return type == expected;
}

/// Scan a field's own argument list once. Do not interpret nested input
/// object keys as supplied arguments, even when they share the same name.
({Set<String> supplied, GraphAnalysis completion}) _arguments(
  GraphField field,
  Map<String, _Variable> variables,
  String query,
  List<RegExpMatch> tokens,
  int from,
  int end,
  int? caret,
  bool explicit,
) {
  final supplied = <String>{};
  var depth = 0;
  int? active;
  var nested = false;
  for (var i = from; i < end; i++) {
    final token = tokens[i][0]!;
    if (caret != null && tokens[i].start < caret) {
      active = i;
      nested = depth != 0;
    }
    if (token == '{' || token == '[') {
      depth++;
    } else if (token == '}' || token == ']') {
      depth--;
    } else if (depth == 0 &&
        _identifier.hasMatch(token) &&
        i + 1 < end &&
        tokens[i + 1][0] == ':') {
      supplied.add(token);
    }
  }

  GraphAnalysis complete(int offset) {
    final index = active;
    final last = index == null ? null : tokens[index];
    final value = last?[0] ?? '';
    if ((nested && value != '}' && value != ']') ||
        value == '[' ||
        value == '{') {
      return _none;
    }
    final editing = last != null && offset <= last.end;
    final variable = editing && value.startsWith(r'$');
    if (editing && !variable && !_identifier.hasMatch(value) && value != ':') {
      return _none;
    }
    if (index != null && (value == ':' || variable)) {
      final argIndex = index - (variable ? 2 : 1);
      if (argIndex < from || tokens[argIndex + 1][0] != ':') return _none;
      final name = tokens[argIndex][0]!;
      final type = field.args[name];
      if (type == null) return _none;
      return _complete(query, offset, variable ? last : null, [
        for (final v in variables.entries)
          if (_compatible(v.value, type, field.defaults.contains(name)))
            (name: v.key, type: v.value.type),
      ], explicit: true);
    }
    final colon =
        editing &&
        index != null &&
        index + 1 < end &&
        tokens[index + 1][0] == ':';
    return _complete(
      query,
      offset,
      editing ? last : null,
      [
        for (final arg in field.args.entries)
          if (!supplied.contains(arg.key) || (colon && arg.key == value))
            (name: arg.key, type: arg.value),
      ],
      explicit: explicit || !editing,
      appendColon: !colon,
    );
  }

  return (
    supplied: supplied,
    completion: caret == null ? _none : complete(caret),
  );
}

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
    final tokens = _tokens(query, caret);
    if (tokens == null) return _none;
    final parents = <String?>[];
    var next = roots['query'];
    String? unknown;
    String? missing;
    var variables = <String, _Variable>{};
    var fragment = false;
    var directive = false;

    GraphAnalysis complete(RegExpMatch? match) {
      final fields = parents.isEmpty ? null : types[parents.last];
      if (fields == null || directive || fragment || caret == null) {
        return _none;
      }
      return _complete(
        query,
        caret,
        match,
        fields.values.map((f) => (name: f.name, type: f.type)),
        explicit: explicit,
      );
    }

    for (var i = 0; i < tokens.length; i++) {
      final match = tokens[i];
      final token = match[0]!;
      final identifier = _identifier.hasMatch(token);
      final after = i + 1 < tokens.length ? tokens[i + 1][0] : null;
      final alias = after == ':';
      if (caret != null) {
        final selection = _atToken(caret, match, alias, complete);
        if (selection != null) return selection;
      }
      if (token == '(') {
        final end = _close(tokens, i);
        if (caret != null &&
            (end == tokens.length || caret <= tokens[end].start)) {
          return _none;
        }
        if (parents.isEmpty && (i < 2 || tokens[i - 2][0] != '@')) {
          variables = _variables(tokens, i + 1, end);
        }
        i = end;
      } else if (token == '{') {
        parents.add(next);
        next = null;
        fragment = false;
      } else if (token == '}') {
        if (parents.isNotEmpty) parents.removeLast();
        if (parents.isEmpty) variables.clear();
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
          } else if (i == 0 || tokens[i - 1][0] == '}') {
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
          if (field == null || field.args.isEmpty) continue;
          var supplied = const <String>{};
          if (after == '(') {
            final end = _close(tokens, i + 1);
            final inside =
                caret != null &&
                (end == tokens.length || caret <= tokens[end].start);
            final args = _arguments(
              field,
              variables,
              query,
              tokens,
              i + 2,
              end,
              inside ? caret : null,
              explicit,
            );
            if (inside) return args.completion;
            if (end == tokens.length) break;
            supplied = args.supplied;
            i = end;
          }
          missing ??= _missing(field, supplied);
        }
      }
    }
    if (caret != null) return complete(null);
    return (
      unknown: unknown,
      missing: missing,
      target: null,
      suggestions: const <_Choice>[],
    );
  }

  GraphAnalysis? _atToken(
    int caret,
    RegExpMatch match,
    bool alias,
    GraphAnalysis Function(RegExpMatch?) complete,
  ) {
    if (caret < match.start) return complete(null);
    final token = match[0]!;
    if (_identifier.hasMatch(token) && caret <= match.end) {
      return alias ? _none : complete(match);
    }
    if (caret < match.end) {
      return token == '}' && caret == match.start ? complete(null) : _none;
    }
    return null;
  }

  List<RegExpMatch>? _tokens(String query, int? caret) {
    if (query.length > 65536 ||
        (caret != null && (caret < 0 || caret > query.length))) {
      return null;
    }
    final tokens = <RegExpMatch>[];
    for (final match in _token.allMatches(query)) {
      if (match[0]!.startsWith('#')) {
        if (caret != null && caret > match.start && caret <= match.end) {
          return null;
        }
      } else {
        tokens.add(match);
      }
    }
    return tokens;
  }

  int _close(List<RegExpMatch> tokens, int start) {
    var end = start + 1;
    while (end < tokens.length && tokens[end][0] != ')') {
      end++;
    }
    return end;
  }

  String? _missing(GraphField field, Set<String> supplied) {
    for (final arg in field.args.entries) {
      if (arg.value.endsWith('!') &&
          !field.defaults.contains(arg.key) &&
          !supplied.contains(arg.key)) {
        return '${field.name}(${arg.key}: ${arg.value})';
      }
    }
    return null;
  }
}
