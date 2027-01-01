// Search an immutable code document once. Only visible hits need editor
// selections. Keep compact UTF-16 offsets for navigation and replacement.
import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:getman/core/processing/engine.dart';
import 'package:getman/core/utils/plain_text_find.dart';
import 'package:re_editor/re_editor.dart';

typedef CodeFindQuery = ({
  String text,
  String separator,
  CodeFindOption option,
});

/// On the web a missing worker means the fallback will scan on the UI
/// thread. Both viewers can be superseded while waiting for the worker.
Future<List<int>> resolveFindOffsets(
  Future<List<int>?> worker, {
  required FutureOr<List<int>> Function() fallback,
  bool Function()? isCurrent,
}) async {
  final result = await worker;
  if (isCurrent?.call() == false) return const [];
  return result ?? await fallback();
}

/// Both viewers use the same literal scan, including Unicode case matching.
Future<CodeFindIndex> searchCodeText(
  CodeFindQuery query, {
  bool Function()? isCurrent,
}) async {
  if (isCurrent?.call() == false) return CodeFindIndex.empty;
  final option = query.option;
  // Editor selections use one LF unit per logical newline on every platform.
  final text = query.separator == '\n'
      ? query.text
      : query.text.replaceAll(query.separator, '\n');
  if (option.pattern.isEmpty) return CodeFindIndex.empty;
  final literal = !option.regex && !option.caseSensitive;
  List<int>? offsets;
  List<int>? ends;
  if (literal) {
    offsets = await resolveFindOffsets(
      browserIndex(DocumentTask.find, text, option.pattern),
      isCurrent: isCurrent,
      fallback: () => findMatchOffsets(
        PlainTextFindArgs(haystack: text, query: option.pattern),
      ),
    );
  } else {
    final pattern = option.regExp;
    if (pattern == null) return CodeFindIndex.empty;
    offsets = [];
    if (option.regex) ends = [];
    for (final match in pattern.allMatches(text)) {
      offsets.add(match.start);
      ends?.add(match.end);
    }
  }
  if (offsets.isEmpty || isCurrent?.call() == false) return CodeFindIndex.empty;
  final pages = await browserIndex(DocumentTask.lines, text);
  if (isCurrent?.call() == false) return CodeFindIndex.empty;
  final starts =
      pages ??
      Uint32List.fromList([
        0,
        for (var i = text.indexOf('\n'); i >= 0; i = text.indexOf('\n', i + 1))
          i + 1,
      ]);
  return CodeFindIndex._(
    starts,
    pages != null,
    offsets is Uint32List ? offsets : Uint32List.fromList(offsets),
    ends == null ? null : Uint32List.fromList(ends),
    option.pattern.length,
  );
}

class CodeFindIndex extends ListBase<CodeLineSelection> {
  new _(this._lines, this._pages, this._starts, this._ends, this._width);

  static final empty = CodeFindIndex._(const [], false, const [], null, 0);
  final List<int> _lines;
  final bool _pages;
  final List<int> _starts;
  final List<int>? _ends;
  final int _width;

  @override
  int get length => _starts.length;
  @override
  set length(int value) => throw UnsupportedError('Immutable search index');
  @override
  void operator []=(int index, CodeLineSelection value) =>
      throw UnsupportedError('Immutable search index');

  int get _count => _pages ? _lines.first : _lines.length;
  int _line(int i) => _pages ? _lines[1 + i * 2] : _lines[i];
  int _end(int i) => _ends?[i] ?? _starts[i] + _width;

  int _row(int offset) => _first(_count, (i) => _line(i) > offset) - 1;

  @override
  CodeLineSelection operator [](int index) {
    final start = _starts[index];
    final end = _end(index);
    final first = _row(start);
    final last = first + 1 == _count || end < _line(first + 1)
        ? first
        : _row(end);
    return CodeLineSelection(
      baseIndex: first,
      baseOffset: start - _line(first),
      extentIndex: last,
      extentOffset: end - _line(last),
    );
  }

  // re_editor starts on the containing or preceding match. After replacing
  // one occurrence it advances to the next one at or after the new caret.
  int near(CodeLineSelection selection, {required bool afterReplacement}) {
    final start = _line(selection.startIndex) + selection.startOffset;
    final end = _line(selection.endIndex) + selection.endOffset;
    final next = _first(length, (i) => _starts[i] > start);
    if (next > 0 && _end(next - 1) >= end) return next - 1;
    if (!afterReplacement) {
      final before = _first(length, (i) => _end(i) > start) - 1;
      return before.clamp(0, length - 1);
    }
    return _first(length, (i) => _starts[i] >= end).clamp(0, length - 1);
  }

  /// Half-open match range intersecting the visible, unfolded lines.
  (int, int) window(int first, int last) {
    final start = _line(first);
    final from = _first(length, (i) => _end(i) >= start);
    if (last + 1 >= _count) return (from, length);
    final end = _line(last + 1);
    return (from, _first(length, (i) => _starts[i] >= end));
  }
}

int _first(int length, bool Function(int) test) {
  var low = 0;
  var high = length;
  while (low < high) {
    final mid = (low + high) >> 1;
    if (test(mid)) {
      high = mid;
    } else {
      low = mid + 1;
    }
  }
  return low;
}
