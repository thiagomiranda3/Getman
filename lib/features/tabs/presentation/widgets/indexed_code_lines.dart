// A document-wide UTF-16 index, split into re_editor's copy-on-write pages.
// Reading a line materializes only that line. A write clones only its page.
// The original source and offsets remain immutable for undo and redo.
import 'dart:collection';

import 'package:getman/core/processing/engine.dart';
import 'package:re_editor/re_editor.dart';

Future<CodeLines> indexCodeLines(String text) async {
  final starts = await processDocument<List<int>>(DocumentTask.lines, text);
  if (starts == null) return await text.codeLinesAsync;
  final count = starts.first;
  const pageSize = 256;
  return _IndexedDocument(text, [
    for (var i = 0; i < count; i += pageSize)
      _Page(_Lines(text, starts, i, (count - i).clamp(0, pageSize))),
  ]);
}

// re_editor normally joins every line for controller.text. Request
// diagnostics and completion ask for text at mount, before the first edit.
class _IndexedDocument extends CodeLines {
  new(this.source, List<CodeLineSegment> pages)
    : original = List.of(pages),
      super(pages);

  final String source;
  final List<CodeLineSegment> original;
  late final String lf = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

  @override
  String asString(TextLineBreak lineBreak, [bool expandChunks = true]) {
    if (segments.length != original.length) {
      return super.asString(lineBreak, expandChunks);
    }
    for (var i = 0; i < segments.length; i++) {
      if (!identical(segments[i], original[i])) {
        return super.asString(lineBreak, expandChunks);
      }
    }
    return lineBreak == TextLineBreak.lf
        ? lf
        : lf.replaceAll('\n', lineBreak.value);
  }
}

/// For a modified document join the original page slices directly. Avoid
/// materializing the untouched lines just to send a new body to the bloc.
String currentDocumentText(CodeLineEditingController controller) {
  final lines = controller.codeLines;
  if (lines is _IndexedDocument || !lines.segments.any((s) => s is _Page)) {
    return controller.text;
  }
  final lineBreak = controller.options.lineBreak;
  return lines.segments
      .where((s) => s.isNotEmpty)
      .map((segment) {
        final page = segment.codeLines;
        if (page is _Lines) return page.asText(lineBreak);
        return page
            .map((line) => line.asString(0, lineBreak))
            .join(lineBreak.value);
      })
      .join(lineBreak.value);
}

/// Native scopes reference this line only. Replacing a line via re_editor
/// creates a regular CodeLine and uses the live editor highlighter.
class IndexedCodeLine extends CodeLine {
  const new(super.text, this.tokens);
  final List<int> tokens;
}

/// Inspect the compact offsets without constructing every CodeLine on Find.
/// Mutable pages can contain folds and need the standard recursive check.
bool? indexedPageHasLongLine(CodeLineSegment segment, int limit) {
  final page = segment.codeLines;
  if (page is! _Lines) return null;
  return page.longest > limit;
}

class _Page extends CodeLineSegment {
  const new(List<CodeLine> lines) : super(codeLines: lines, dirty: true);

  // Indexed lines never contain folded subtrees. Mutable clones use the
  // standard segment implementation, including its nested line counter.
  @override
  int get lineCount => length;

  @override
  CodeLineSegment copyWith({List<CodeLine>? codeLines, bool? dirty}) {
    if (codeLines == null && dirty != false) return this;
    return CodeLineSegment.of(
      codeLines: codeLines ?? this.codeLines.toList(),
      dirty: dirty ?? this.dirty,
    );
  }
}

class _Lines extends ListBase<CodeLine> {
  new(this.text, this.starts, this.firstIndex, this.length);

  final String text;
  final List<int> starts;
  final int firstIndex;
  final _loaded = <int, CodeLine>{};

  @override
  final int length;
  @override
  set length(int value) => throw UnsupportedError('Immutable document page');

  @override
  CodeLine operator [](int index) {
    RangeError.checkValidIndex(index, this);
    return _loaded[index] ??= _read(firstIndex + index);
  }

  late final int longest = _longest();

  int _longest() {
    var max = 0;
    for (var i = firstIndex; i < firstIndex + length; i++) {
      final start = starts[1 + i * 2];
      final end = _endOfLine(i);
      if (end - start > max) max = end - start;
    }
    return max;
  }

  int _endOfLine(int line) {
    final start = starts[1 + line * 2];
    final next = starts[3 + line * 2];
    if (line + 1 == starts.first) return next;
    final crlf =
        next - start >= 2 &&
        text.codeUnitAt(next - 1) == 10 &&
        text.codeUnitAt(next - 2) == 13;
    return next - (crlf ? 2 : 1);
  }

  String asText(TextLineBreak lineBreak) {
    final start = starts[1 + firstIndex * 2];
    final end = _endOfLine(firstIndex + length - 1);
    final slice = text
        .substring(start, end)
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    return lineBreak == TextLineBreak.lf
        ? slice
        : slice.replaceAll('\n', lineBreak.value);
  }

  CodeLine _read(int line) {
    final pos = 1 + line * 2;
    final start = starts[pos];
    final end = _endOfLine(line);
    final base = 3 + starts.first * 2;
    final value = text.substring(start, end);
    if (starts[pos + 1] == starts[pos + 3]) return CodeLine(value);
    return IndexedCodeLine(
      value,
      starts.sublist(base + starts[pos + 1], base + starts[pos + 3]),
    );
  }

  @override
  void operator []=(int index, CodeLine value) =>
      throw UnsupportedError('Immutable document page');
}
