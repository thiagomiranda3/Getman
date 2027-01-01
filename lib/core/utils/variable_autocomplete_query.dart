// Detects the in-progress `{{name` token at the caret to drive the variable
// autocomplete menu and compute its replacement range.

/// The `{{variable}}` token currently being typed at the caret, used to drive
/// the variable autocomplete menu and to compute the insertion. Pure Dart.
class ActiveVariableQuery {
  const new({
    required this.replaceStart,
    required this.replaceEnd,
    required this.query,
    required this.hasClosingBraces,
  });

  /// Index where the variable name starts (just after the opening `{{`).
  final int replaceStart;

  /// The end of the paired name, or the caret for an unfinished token.
  final int replaceEnd;

  /// Text between `{{` and the caret. May be empty (just opened).
  final String query;

  /// Whether a `}}` immediately follows [replaceEnd].
  final bool hasClosingBraces;
}

final RegExp _identifierChar = RegExp(r'[A-Za-z0-9:_\-.$]');
final RegExp _brace = RegExp('[{}]');

/// Detects the open `{{` token at [caretOffset], or null if the caret is not
/// inside an in-progress `{{name` (e.g. no opening braces, a closed token, or
/// a non-identifier char between `{{` and the caret). Explicit completion
/// checks the start of a selected range to reuse existing paired braces.
ActiveVariableQuery? detectActiveVariableQuery(String text, int caretOffset) {
  if (caretOffset < 2 || caretOffset > text.length) return null;
  final open = text.lastIndexOf('{{', caretOffset - 2);
  if (open < 0) return null;
  final nameStart = open + 2;
  if (nameStart > caretOffset) return null;
  final query = text.substring(nameStart, caretOffset);
  for (var i = 0; i < query.length; i++) {
    if (!_identifierChar.hasMatch(query[i])) return null;
  }
  // Only a paired token has an unambiguous end. An unpaired prefix might
  // be followed by a path, literal text or the start of another variable.
  final end = text.indexOf(_brace, caretOffset);
  final hasClosingBraces = end >= 0 && text.startsWith('}}', end);
  return ActiveVariableQuery(
    replaceStart: nameStart,
    replaceEnd: hasClosingBraces ? end : caretOffset,
    query: query,
    hasClosingBraces: hasClosingBraces,
  );
}
