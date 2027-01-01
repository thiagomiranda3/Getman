// Match the ranges from re_editor 0.10's default fold analyzer in linear
// time. Read visible rows page by page and keep only unmatched openings
// and one end per row. The editor still owns folding and selection.
import 'dart:typed_data';

import 'package:re_editor/re_editor.dart';

class CodeFoldAnalyzer implements CodeChunkAnalyzer {
  const new();

  static const _pairs = {'(': ')', '[': ']', '{': '}'};

  @override
  List<CodeChunk> run(CodeLines codeLines) {
    final count = codeLines.length;
    if (count < 2) return const [];

    // Keep the first multiline match per opening row. Zero is never a valid
    // end row. Reading these in order also avoids sorting nested matches.
    final ends = Uint32List(count);
    final stack = <({String closer, int row})>[];

    void scan(String text, int row) {
      // Quotes reset on every visible line, even while typing. re_editor
      // treats a quote immediately following a backslash as escaped and
      // tracks pairs of escaped delimiters outside ordinary strings too.
      String? quote;
      Set<String>? escaped;
      for (var i = 0; i < text.length; i++) {
        // Only ASCII can be a delimiter. Avoid allocating one-character
        // strings for every UTF-16 unit of non-Latin text and emoji.
        if (text.codeUnitAt(i) > 0x7f) continue;
        final token = text[i];
        if (token == '"' || token == "'") {
          final slash = i > 0 && text[i - 1] == r'\';
          if (quote != null) {
            if (token == quote && !slash) quote = null;
          } else if (slash) {
            final open = escaped ??= <String>{};
            if (!open.add(token)) open.remove(token);
          } else if (escaped?.contains(token) ?? false) {
            break; // Unbalanced escaped quote. Resume on the next line.
          } else {
            quote = token;
          }
          continue;
        }
        if (quote != null || (escaped?.isNotEmpty ?? false)) continue;
        switch (token) {
          case '(' || '[' || '{':
            stack.add((closer: _pairs[token]!, row: row));
          case ')' || ']' || '}':
            // A mismatched closer discards intervening unfinished pairs.
            while (stack.isNotEmpty) {
              final start = stack.removeLast();
              if (start.closer != token) continue;
              if (start.row < row && ends[start.row] == 0) {
                ends[start.row] = row;
              }
              break;
            }
        }
      }
    }

    var row = 0;
    for (final segment in codeLines.segments) {
      for (final line in segment.codeLines) {
        scan(line.text, row++);
      }
    }
    return [
      for (var i = 0; i < count; i++)
        if (ends[i] != 0) CodeChunk(i, ends[i]),
    ];
  }
}
