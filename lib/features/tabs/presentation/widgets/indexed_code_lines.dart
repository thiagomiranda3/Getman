// A document-wide UTF-16 index, split into re_editor's copy-on-write pages.
// Reading a line materializes only that line. A write clones only its page.
// The original source and offsets remain immutable for undo and redo.
import 'dart:collection';

import 'package:getman/core/processing/engine.dart';
import 'package:re_editor/re_editor.dart';

/// Bounds Skia layout for a single minified line. re_editor shows an ellipsis;
/// the controller retains every character for copying, saving and sending.
const maxRenderedLineChars = 16384;

// The code finder also checks this before launching a scan. Keep the
// answer on the immutable revision so a giant selection is never scanned twice.
final _longLines = Expando<({int limit, bool found})>();

bool needsWindowedFind(CodeLines lines, int limit) {
  final cached = _longLines[lines];
  if (cached != null && cached.limit == limit) return cached.found;
  final found = _hasLongLine(lines, limit);
  _longLines[lines] = (limit: limit, found: found);
  return found;
}

bool _hasLongLine(CodeLines lines, int limit) {
  // Iterative traversal includes folded chunks without recursive stack growth
  // or CodeLines[index]'s repeated segment scans.
  final pending = <Iterator<CodeLine>>[];
  for (final segment in lines.segments) {
    final long = indexedPageHasLongLine(segment, limit);
    if (long == true) return true;
    if (long == null) pending.add(segment.iterator);
  }
  while (pending.isNotEmpty) {
    final iterator = pending.last;
    if (!iterator.moveNext()) {
      pending.removeLast();
      continue;
    }
    final line = iterator.current;
    if (line.length > limit) return true;
    if (line.chunks.isNotEmpty) pending.add(line.chunks.iterator);
  }
  return false;
}

Future<CodeLines> indexCodeLines(String text) async {
  final starts = await processDocument<List<int>>(DocumentTask.lines, text);
  if (starts == null) return await text.codeLinesAsync;
  final count = starts.first;
  const pageSize = 256;
  final document = _Source(text);
  return _IndexedDocument(document, [
    for (var i = 0; i < count; i += pageSize)
      _Page(_Lines(document, starts, i, (count - i).clamp(0, pageSize))),
  ]);
}

// An immutable input shared across copy-on-write pages, including after edits.
class _Source {
  new(this.text);
  final String text;
  late final bool hasCr = text.contains('\r');
  late final String lf = normalize(text);

  String normalize(String value) =>
      hasCr ? value.replaceAll('\r\n', '\n').replaceAll('\r', '\n') : value;
}

// re_editor normally joins every line for controller.text. Request
// diagnostics and completion ask for text at mount, before the first edit.
class _IndexedDocument extends CodeLines {
  new(this.source, List<CodeLineSegment> pages)
    : original = List.of(pages),
      super(pages);

  final _Source source;
  final List<CodeLineSegment> original;
  String get lf => source.lf;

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

// Each editor edit publishes new CodeLines. Keep one snapshot per live
// controller so listeners share the result without pinning undo revisions.
typedef _PageOffsets = Map<List<CodeLine>, ({int start, int end})>;
typedef _Snapshot = ({
  CodeLines lines,
  TextLineBreak separator,
  String text,
  _PageOffsets? offsets,
});
final _snapshots = Expando<_Snapshot>();

String currentDocumentText(CodeLineEditingController controller) {
  final lines = controller.codeLines;
  final separator = controller.options.lineBreak;
  final cached = _snapshots[controller];
  if (cached != null &&
      identical(cached.lines, lines) &&
      cached.separator == separator) {
    return cached.text;
  }
  final offsets = lines is _IndexedDocument || lines.segments.length < 2
      ? null
      : _PageOffsets.identity();
  final text = offsets == null
      ? controller.text
      : _joinPages(
          lines,
          separator,
          offsets,
          cached?.separator == separator ? cached : null,
        );
  _snapshots[controller] = (
    lines: lines,
    separator: separator,
    text: text,
    offsets: offsets,
  );
  return text;
}

// Adjacent original pages form a single slice. Preserve a separator between
// runs, including when the last line is empty or an edit removed a whole page.
String _joinPages(
  CodeLines lines,
  TextLineBreak separator,
  _PageOffsets offsets,
  _Snapshot? previous,
) {
  final parts = <String>[];
  var offset = 0;
  void append(String part) {
    parts.add(part);
    offset += part.length + separator.value.length;
  }

  final pages = lines.segments;
  for (var i = 0; i < pages.length; i++) {
    final page = pages[i].codeLines;
    if (page.isEmpty) continue;
    if (page is! _Lines) {
      // Paste creates ordinary pages. re_editor replaces their wrappers
      // on each edit but shares the untouched lists through copy-on-write.
      // Reuse slices of the last snapshot, never strings per undo revision.
      final range = previous?.offsets?[page];
      if (previous == null || range == null) {
        final part = page
            .map(
              (line) =>
                  line.chunkParent ? line.asString(0, separator) : line.text,
            )
            .join(separator.value);
        offsets[page] = (start: offset, end: offset + part.length);
        append(part);
        continue;
      }
      final start = range.start;
      var end = range.end;
      final shift = offset - start;
      offsets[page] = (start: offset, end: end + shift);
      // Copy a contiguous run once, even if an earlier edit shifted it.
      while (i + 1 < pages.length) {
        final next = pages[i + 1].codeLines;
        final following = previous.offsets?[next];
        if (following == null ||
            following.start != end + separator.value.length) {
          break;
        }
        end = following.end;
        offsets[next] = (start: following.start + shift, end: end + shift);
        i++;
      }
      append(previous.text.substring(start, end));
      continue;
    }
    var end = page.firstIndex + page.length;
    while (i + 1 < pages.length) {
      final next = pages[i + 1].codeLines;
      if (next is! _Lines ||
          !identical(page.document, next.document) ||
          next.firstIndex != end) {
        break;
      }
      end += next.length;
      i++;
    }
    append(page.asText(separator, end));
  }
  return parts.join(separator.value);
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
  new(this.document, this.starts, this.firstIndex, this.length);

  final _Source document;
  String get text => document.text;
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

  String asText(TextLineBreak lineBreak, int endIndex) {
    final start = starts[1 + firstIndex * 2];
    final end = _endOfLine(endIndex - 1);
    final slice = document.normalize(text.substring(start, end));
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

/// A response replacement must release its previous pages, including any
/// flattened text retained for Find. Request editors keep their undo history.
void installReadOnlyDocument(
  CodeLineEditingController controller,
  CodeLineEditingValue value,
) {
  _snapshots[controller] = null;
  controller
    ..value = value
    ..clearHistory();

  // re_editor 0.10.0 keeps preValue separately from Undo. Listeners need
  // the old revision during notification. Reapply the live value afterwards
  // to retire that reference without another notification or a text copy.
  final current = controller.value;
  if (!identical(controller.preValue?.codeLines, current.codeLines)) {
    controller.value = current;
  }
}
