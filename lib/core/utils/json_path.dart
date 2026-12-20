// A deliberately small JSONPath subset (optional leading `$`, dot member
// access, bracket-quoted keys, array indices — no wildcards/filters/
// recursive descent/negative indices/slices) for no-code response extraction
// and assertions. Pure Dart; never throws, a miss or parse failure yields
// null/false.

import 'dart:convert';

import 'package:getman/core/utils/json_path_builder.dart';

typedef ProjectionSuggestion = ({String key, String path, int offset});

/// A bounded list of complete matches. A JSON null is a match, while a
/// missing path has count zero. A null result denotes an invalid expression.
typedef JsonProjection = ({String output, int count, bool limited});

enum _Segment { wildcard }

/// A deliberately small JSONPath subset for no-code response extraction and
/// assertions. Pure; never throws — a miss or a parse failure returns null.
///
/// Supported:
///   - optional leading `$`
///   - dot member access:        `a.b.c`
///   - bracket-quoted keys:       `a["k with space"]`, `a['k.with.dots']`
///   - array index:              `a[0]`, `a.b[2].c`
///
/// NOT supported (documented limitations): wildcards `*`, filters `?(...)`,
/// recursive descent `..`, negative indices, slices.
class JsonPath {
  new _();

  /// Reads the value at [path] within already-decoded JSON [root], or null if
  /// the path is invalid or doesn't resolve.
  ///
  /// A legitimately-null leaf is indistinguishable from a miss here — callers
  /// that must tell them apart (exists assertions, extraction) use [lookup].
  static Object? read(Object? root, String path) {
    final r = lookup(root, path);
    return r.found ? r.value : null;
  }

  /// Like [read], but reports whether the path actually RESOLVED: a JSON
  /// `null` leaf is `(found: true, value: null)`, a missing/invalid path is
  /// `(found: false, value: null)`.
  static ({bool found, Object? value}) lookup(Object? root, String path) {
    const miss = (found: false, value: null);
    final segments = _parse(path);
    if (segments == null) return miss;
    var current = root;
    for (final seg in segments) {
      if (seg is int) {
        if (current is List && seg < current.length) {
          current = current[seg];
        } else {
          return miss;
        }
      } else {
        final key = seg as String;
        if (current is Map && current.containsKey(key)) {
          current = current[key];
        } else {
          return miss;
        }
      }
    }
    return (found: true, value: current);
  }

  /// Decodes [rawJson] then reads [path]. Null on parse failure or miss.
  static Object? readFromString(String rawJson, String path) =>
      read(tryDecode(rawJson), path);

  /// Decodes [rawJson] to a JSON object/array/scalar, or null on parse failure.
  /// Lets callers decode a body **once** and run many [read]s against the
  /// result (instead of re-decoding per path).
  static Object? tryDecode(String rawJson) {
    try {
      return jsonDecode(rawJson);
    } on Object catch (_) {
      return null;
    }
  }

  /// Multi-match projection for the response viewer. Keep the scalar lookup
  /// API unchanged. Traverse depth-first so a wide array never expands to a
  /// second large list. Stop at a complete match, keeping output valid JSON.
  static JsonProjection? project(({String body, String path}) input) {
    const limit = (output: '[]', count: 0, limited: true);
    if (input.body.length > 8 * 1024 * 1024 || input.path.length > 4096) {
      return limit;
    }
    final segments = _parse(input.path, wildcards: true);
    if (segments == null) return null;
    if (segments.length > 128) return limit;
    final matches = <String>[];
    var remaining = 128 * 1024;
    try {
      final limited = _walk(jsonDecode(input.body), segments, 250000, (node) {
        if (matches.length == 1000) return false;
        final encoded = jsonEncode(node);
        remaining -= encoded.length + 2;
        if (remaining < 0) return false;
        matches.add(encoded);
        return true;
      });
      return (
        output: '[${matches.join(',\n')}]',
        count: matches.length,
        limited: limited,
      );
    } on Object catch (error) {
      return error is StackOverflowError ? limit : null;
    }
  }

  /// Suggest a member at the caret without enumerating whole wildcards or
  /// encoding matches. The replacement covers the entire current member.
  static List<ProjectionSuggestion> suggest(
    ({String body, String path, int caret}) input,
  ) {
    final (:body, :path, :caret) = input;
    if (caret <= 0 ||
        caret > path.length ||
        path.length > 4096 ||
        body.length > 8 * 1024 * 1024) {
      return const [];
    }
    final dot = path.lastIndexOf('.', caret - 1);
    if (dot < 0 || path.lastIndexOf('[', dot) > path.lastIndexOf(']', dot)) {
      return const [];
    }
    final parent = path.substring(0, dot);
    final prefix = path.substring(dot + 1, caret).toLowerCase();
    if (prefix.contains('[')) return const [];
    final segments = _parse(parent.isEmpty ? r'$' : parent, wildcards: true);
    if (segments == null || segments.length > 128) return const [];
    final end = path.indexOf(RegExp(r'[.\[]'), caret);
    final tail = end == -1 ? '' : path.substring(end);
    final results = <String, ProjectionSuggestion>{};
    var sampled = 0;
    var inspected = 0;
    _walk(tryDecode(body), segments, 2048, (node) {
      if (++sampled > 32) return false;
      if (node is! Map) return true;
      for (final key in node.keys.cast<String>()) {
        if (++inspected > 512) return false;
        if (key.length > 128 ||
            key.contains(']') ||
            results.containsKey(key) ||
            !key.toLowerCase().startsWith(prefix)) {
          continue;
        }
        final head = JsonPathBuilder.appendKey(parent, key);
        if ('$head$tail' == path) continue;
        results[key] = (key: key, path: '$head$tail', offset: head.length);
        if (results.length == 12) return false;
      }
      return true;
    });
    return results.values.toList(growable: false);
  }

  /// Returns true on exhaustion of the visit or callback budget.
  static bool _walk(
    Object? root,
    List<Object> segments,
    int budget,
    bool Function(Object?) accept,
  ) {
    var remaining = budget;
    bool visit(Object? node, int at) {
      if (--remaining < 0) return true;
      if (at == segments.length) return !accept(node);
      final key = segments[at];
      if (key == _Segment.wildcard) {
        final children = switch (node) {
          List() => node,
          Map() => node.values,
          _ => const <Object?>[],
        };
        for (final value in children) {
          if (visit(value, at + 1)) return true;
        }
      } else if (key is int && node is List && key < node.length) {
        return visit(node[key], at + 1);
      } else if (key is String && node is Map && node.containsKey(key)) {
        return visit(node[key], at + 1);
      }
      return false;
    }

    return visit(root, 0);
  }

  /// Whether [path] is syntactically valid (distinguishes "bad path" from
  /// "valid path that didn't resolve" for the rule editor).
  static bool isValid(String path) => _parse(path) != null;

  /// Parses [path] into key (String) / index (int) segments, or null if the
  /// syntax is invalid. `$` alone parses to an empty segment list (whole doc).
  static List<Object>? _parse(String path, {bool wildcards = false}) {
    var p = path.trim();
    if (p.isEmpty) return null;
    if (p == r'$') return const [];
    if (p.startsWith(r'$')) p = p.substring(1);

    final segments = <Object>[];
    var i = 0;
    while (i < p.length) {
      final ch = p[i];
      if (ch == '[') {
        final end = p.indexOf(']', i);
        if (end == -1) return null;
        final inner = p.substring(i + 1, end).trim();
        if (inner.isEmpty) return null;
        if (wildcards && inner == '*') {
          segments.add(_Segment.wildcard);
        } else if ((inner.startsWith('"') &&
                inner.endsWith('"') &&
                inner.length >= 2) ||
            (inner.startsWith("'") &&
                inner.endsWith("'") &&
                inner.length >= 2)) {
          segments.add(inner.substring(1, inner.length - 1));
        } else {
          final idx = int.tryParse(inner);
          if (idx == null || idx < 0) return null;
          segments.add(idx);
        }
        i = end + 1;
      } else {
        // Skip a leading/separating dot.
        if (ch == '.') {
          i++;
          if (i >= p.length) return null; // trailing dot
        }
        final start = i;
        while (i < p.length && p[i] != '.' && p[i] != '[') {
          i++;
        }
        final key = p.substring(start, i);
        if (key.isEmpty) return null; // e.g. `a..b`
        segments.add(wildcards && key == '*' ? _Segment.wildcard : key);
      }
    }
    return segments;
  }
}
