// Subsequence fuzzy matcher + ranked filter backing the command palette's
// search (Cmd/Ctrl+K).

/// Tiny subsequence fuzzy matcher for the command palette. No package — keeps
/// the local-first/lightweight dependency surface small.
class FuzzyMatcher {
  FuzzyMatcher._();

  /// Returns a relevance score (higher is better) when [query] is a
  /// case-insensitive subsequence of [candidate], else null. An empty query
  /// matches everything with score 0. Consecutive matches and word-start hits
  /// (after space/`/`/`_`/`-`) score higher.
  static int? score(String query, String candidate) {
    if (query.isEmpty) return 0;
    return _score(query.toLowerCase(), candidate.toLowerCase());
  }

  static int? _score(String q, String c) {
    var ci = 0;
    var total = 0;
    var streak = 0;
    for (var qi = 0; qi < q.length; qi++) {
      var found = false;
      while (ci < c.length) {
        if (c[ci] == q[qi]) {
          total += 1 + streak;
          if (ci == 0 || _isBoundary(c[ci - 1])) total += 2;
          streak++;
          ci++;
          found = true;
          break;
        }
        streak = 0;
        ci++;
      }
      if (!found) return null;
    }
    return total;
  }

  /// Filters + ranks [items] by [query] against [label]. Stable for ties.
  static List<T> filter<T>(
    String query,
    Iterable<T> items,
    String Function(T) label,
  ) {
    return _filter(query, items, (item) => label(item).toLowerCase());
  }

  static List<T> _filter<T>(
    String query,
    Iterable<T> items,
    String Function(T) normalized,
  ) {
    if (query.trim().isEmpty) return items.toList();
    final needle = query.toLowerCase();
    final matches = <T>[];
    final scores = <int>[];
    for (final item in items) {
      final value = normalized(item);
      final score = _score(needle, value);
      if (score == null) continue;
      matches.add(item);
      scores.add(score);
    }
    final order = List<int>.generate(matches.length, (i) => i)
      ..sort((a, b) {
        final cmp = scores[b].compareTo(scores[a]);
        return cmp == 0 ? a.compareTo(b) : cmp;
      });
    return [for (final i in order) matches[i]];
  }

  static bool _isBoundary(String ch) =>
      ch == ' ' || ch == '/' || ch == '_' || ch == '-' || ch == '.';
}

/// Scoped to one catalog snapshot. Build the search text just once per item.
/// A list preserves duplicates and the original order for equal scores.
class FuzzyIndex<T> {
  FuzzyIndex(Iterable<T> items, String Function(T) text)
    : _entries = [
        for (final item in items) _SearchEntry(item, text(item).toLowerCase()),
      ];

  final List<_SearchEntry<T>> _entries;

  List<T> search(String query, {bool Function(T)? include}) {
    final candidates = include == null
        ? _entries
        : _entries.where((e) => include(e.item));
    return [
      for (final hit in FuzzyMatcher._filter(query, candidates, (e) => e.text))
        hit.item,
    ];
  }
}

class _SearchEntry<T> {
  const _SearchEntry(this.item, this.text);
  final T item;
  final String text;
}
