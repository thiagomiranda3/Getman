// Subsequence fuzzy matcher + ranked filter backing the command palette's
// search (Cmd/Ctrl+K).

/// Tiny subsequence fuzzy matcher for the command palette. No package — keeps
/// the local-first/lightweight dependency surface small.
class FuzzyMatcher {
  new _();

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
        if (c.codeUnitAt(ci) == q.codeUnitAt(qi)) {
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
    // Equal scores keep insertion order. Sorting the distinct scores avoids
    // comparing thousands of tied pairs on short, common queries.
    final buckets = <int, List<T>>{};
    for (final item in items) {
      final score = _score(needle, normalized(item));
      if (score != null) (buckets[score] ??= []).add(item);
    }
    final scores = buckets.keys.toList()..sort();
    return [for (final score in scores.reversed) ...buckets[score]!];
  }

  static bool _isBoundary(String ch) =>
      ch == ' ' || ch == '/' || ch == '_' || ch == '-' || ch == '.';
}

/// Scoped to one catalog snapshot. Build the search text just once per item.
/// A list preserves duplicates and the original order for equal scores.
class FuzzyIndex<T> {
  new(Iterable<T> items, String Function(T) text)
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
  const new(this.item, this.text);
  final T item;
  final String text;
}
