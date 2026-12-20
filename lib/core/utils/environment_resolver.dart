// Resolves `{{name}}` tokens in strings/maps against a set of environment
// variables, falling back to dynamic built-ins ($guid/$randomUUID/
// $timestamp/$isoTimestamp/$randomInt). Used on the send path
// (TabsRepositoryImpl) and by the URL/variable highlighter.
//
// Gotchas: the name grammar accepts any non-empty, non-brace text (trimmed)
// — spaces/`@`/`:`/unicode are all valid, matching whatever the env editor,
// Postman import, and `{{` autocomplete can produce. Unknown names are left
// VERBATIM, never blanked. A leading `$` marks a dynamic built-in; each
// occurrence resolves independently (freshly generated, never cached), and
// an environment variable of the same name always wins over the dynamic.
// isDynamic() is the single source of truth for classifying a name as
// dynamic (e.g. what the URL highlighter uses for resolved/unresolved
// coloring).

import 'dart:convert';
import 'dart:math';

import 'package:uuid/uuid.dart';

class VariableMatch {
  const new({required this.start, required this.end, required this.name});
  final int start;
  final int end;
  final String name;
}

class EnvironmentResolver {
  // Names may carry a leading `$` for built-in dynamic variables
  // ({{$timestamp}}, {{$guid}}, …); plain names map to environment variables.
  // The name itself accepts any non-empty, non-brace text (trimmed) — the env
  // editor, Postman import, and the `{{` autocomplete all let a variable name
  // contain spaces/`@`/`:`/unicode, so the resolution grammar must accept
  // whatever they can produce or those variables can never resolve.
  //
  // Whitespace trimming happens on the captured group in Dart (_name), NOT
  // via `\s*` in the pattern: `\s*` bordering `[^{}]+?` overlaps on
  // whitespace, and that ambiguity backtracks quadratically on a large body
  // containing an unclosed `{{` — resolve() runs on the send path.
  static final RegExp _pattern = RegExp(r'\{\{([^{}]+?)\}\}');

  static String _name(Match match) => match.group(1)!.trim();

  static const _uuid = Uuid();
  static final Random _random = Random();

  /// Dynamic variable names recognized regardless of the active environment.
  /// Postman-compatible: $guid/$randomUUID, $timestamp (unix seconds),
  /// $isoTimestamp (UTC ISO-8601), $randomInt (0–1000).
  static const Set<String> dynamicNames = {
    r'$guid',
    r'$randomUUID',
    r'$randomUuid',
    r'$timestamp',
    r'$isoTimestamp',
    r'$randomInt',
  };

  static bool isPrompt(String name) =>
      name.startsWith(r'$prompt:') && name.substring(8).trim().isNotEmpty;

  static bool isDynamic(String name) =>
      dynamicNames.contains(name) || isPrompt(name);

  /// Public accessor for a dynamic variable's freshly-generated value, or null
  /// if [name] is not a recognized dynamic variable. Each call regenerates —
  /// matching send-time behavior — so the hover tooltip shows a representative
  /// sample, not a pinned value.
  static String? resolveDynamic(String name) => _resolveDynamic(name);

  static String? _resolveDynamic(String name) {
    switch (name) {
      case r'$guid':
      case r'$randomUUID':
      case r'$randomUuid':
        return _uuid.v4();
      case r'$timestamp':
        return (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
      case r'$isoTimestamp':
        return DateTime.now().toUtc().toIso8601String();
      case r'$randomInt':
        return _random.nextInt(1001).toString();
      default:
        return null;
    }
  }

  /// Cap on nested-substitution passes in [resolve]: enough for any sane
  /// var-in-var chain while keeping a reference cycle ({{a}} → {{b}} → {{a}})
  /// from looping forever.
  static const int _maxResolveDepth = 10;

  // Exact names have precedence, even if they look like transformations.
  static String sourceKey(String name, Map<String, String> variables) {
    if (variables.containsKey(name)) return name;
    if (name.startsWith(r'$url:') || name.startsWith(r'$base64:')) {
      final key = name.substring(name.indexOf(':') + 1).trim();
      if (key.isNotEmpty) return key;
    }
    return name;
  }

  static bool isDefined(String name, Map<String, String> variables) {
    final key = sourceKey(name, variables);
    return variables.containsKey(key) || isDynamic(key);
  }

  // Follow only reachable names, including aliases under a transformation.
  // A cycle never expands into a tree of repeated references.
  static Set<String> dependencies(
    Iterable<String> texts,
    Map<String, String> variables,
  ) {
    final keys = <String>{};
    final seen = <String, int>{};
    void visit(String text, int depth) {
      if (depth >= _maxResolveDepth) return;
      for (final token in findVariables(text)) {
        final name = token.name;
        if ((seen[name] ?? _maxResolveDepth) <= depth) continue;
        seen[name] = depth;
        final key = sourceKey(name, variables);
        keys
          ..add(name)
          ..add(key);
        final value = variables[key];
        if (value != null && value.contains('{{')) visit(value, depth + 1);
      }
    }

    for (final text in texts) {
      visit(text, 0);
    }
    return keys;
  }

  static String resolve(String input, Map<String, String> variables) =>
      _resolve(input, variables, _maxResolveDepth);

  static String _resolve(
    String input,
    Map<String, String> variables,
    int remaining,
  ) {
    // No early-out on empty variables: dynamic vars resolve without an env.
    if (input.isEmpty) return input;
    // Iterate to a fixpoint (Postman-compatible): a substituted value may
    // itself contain {{var}} (`baseUrl = https://{{host}}/api` is a common
    // imported-environment shape) — a single pass shipped the inner token
    // literally while the UI showed the outer one as resolved.
    var current = input;
    for (var depth = 0; depth < remaining; depth++) {
      if (!current.contains('{{')) break;
      var substituted = false;
      current = current.replaceAllMapped(_pattern, (match) {
        final name = _name(match);
        final key = sourceKey(name, variables);
        var value = variables[key] ?? _resolveDynamic(key);
        if (key != name && value != null) {
          if (value.contains('{{')) {
            value = _resolve(value, variables, remaining - depth - 1);
            if (value.contains('{{')) return match.group(0)!;
          }
          value = name.startsWith(r'$url:')
              ? Uri.encodeComponent(value)
              : base64Encode(utf8.encode(value));
        }
        if (value == null) return match.group(0)!; // unknown → verbatim
        substituted = true;
        return value;
      });
      if (!substituted) break;
    }
    return current;
  }

  static Map<String, String> resolveMap(
    Map<String, String> input,
    Map<String, String> variables,
  ) {
    if (input.isEmpty) return input;
    return input.map((key, value) => MapEntry(key, resolve(value, variables)));
  }

  static Iterable<VariableMatch> findVariables(String input) sync* {
    if (!input.contains('{{')) return;
    for (final match in _pattern.allMatches(input)) {
      yield VariableMatch(
        start: match.start,
        end: match.end,
        name: _name(match),
      );
    }
  }
}
