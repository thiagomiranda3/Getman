// re_editor paints text on a canvas. Its gutter already receives the laid-out
// paragraphs, including folds and soft wrapping. Read those in the semantics
// pass only, so scrolling never joins or caches another copy of the document.
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:getman/core/utils/large_response_text.dart';
import 'package:re_editor/re_editor.dart';

class ReadOnlyCodeSemantics extends SingleChildRenderObjectWidget {
  new({
    required this.controller,
    required this.viewport,
    required this.horizontal,
    required this.label,
    required this.width,
    required this.top,
    required super.child,
  }) : super(key: ValueKey((viewport, horizontal)));

  final CodeLineEditingController controller;
  final CodeIndicatorValueNotifier viewport;
  final ScrollController horizontal;
  final String label;
  final double width;
  final double top;

  @override
  RenderProxyBox createRenderObject(BuildContext context) =>
      _RenderCodeText(this);

  @override
  void updateRenderObject(BuildContext context, RenderProxyBox renderObject) {
    (renderObject as _RenderCodeText).update(this);
  }
}

class _RenderCodeText extends RenderProxyBox {
  new(this._source);

  ReadOnlyCodeSemantics _source;
  double _horizontalAtLayout = 0;
  Size _gutter = Size.zero;

  void update(ReadOnlyCodeSemantics source) {
    // The widget key ties both listeners to this render object's lifetime.
    final old = _source;
    _source = source;
    if (old.label != source.label ||
        old.controller != source.controller ||
        old.width != source.width ||
        old.top != source.top) {
      markNeedsSemanticsUpdate();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _source.viewport.addListener(_laidOut);
    _source.horizontal.addListener(markNeedsSemanticsUpdate);
  }

  @override
  void detach() {
    _source.viewport.removeListener(_laidOut);
    _source.horizontal.removeListener(markNeedsSemanticsUpdate);
    super.detach();
  }

  double get _horizontal =>
      _source.horizontal.hasClients ? _source.horizontal.offset : 0;

  void _laidOut() {
    // Horizontal scrolling can repaint without another paragraph layout.
    _horizontalAtLayout = _horizontal;
    markNeedsSemanticsUpdate();
  }

  // The editor reports paragraphs while its own layout is still running.
  // Snapshot the gutter in its layout, before its sibling asks for semantics.
  @override
  void performLayout() {
    super.performLayout();
    _gutter = size;
  }

  // The gutter shares the text viewport's origin. Exclude the Find overlay.
  @override
  Rect get semanticBounds =>
      Rect.fromLTRB(_gutter.width, _source.top, _source.width, _gutter.height);

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..explicitChildNodes = true;
    final rows = _source.viewport.value?.paragraphs;
    if (rows == null || semanticBounds.isEmpty) return;
    // Keep private content out of names, hints and editable control values
    // exposed by getman_ui. Nothing here requests focus or a live announcement.
    config
      ..textDirection = TextDirection.ltr
      ..label = _source.label
      ..value = _visibleText(rows);
  }

  String _visibleText(List<CodeLineRenderParagraph> rows) {
    final text = StringBuffer();
    final lines = _source.controller.codeLines;
    final view = semanticBounds;
    final shift = _horizontal - _horizontalAtLayout;
    var first = true;
    for (final row in rows) {
      if (row.index >= lines.length || row.top >= view.bottom) break;
      if (row.bottom <= view.top) continue;
      final left = shift - row.offset.dx;
      final right = left + view.width;
      final top = view.top - row.top;
      final bottom = view.bottom - row.top;
      if (left > row.width || right <= 0) continue;
      final line = lines[row.index].text;
      var start = left > 0 || top > 0
          ? row.getPosition(Offset(left, top.clamp(0, row.height))).offset
          : 0;
      var end = row.length;
      if (right < row.width || bottom < row.height) {
        // The exact lower edge belongs to the next (hidden) wrap. Hit-test
        // inside the last visible wrap, even if the viewport ends between them.
        final height = row.preferredLineHeight;
        final last = (bottom.clamp(0, row.height) / height).ceil();
        end = row.getPosition(Offset(right, (last - .5) * height)).offset;
      }
      if (!first) text.writeln();
      first = false;
      final remaining = kResponseTextChunkChars - text.length;
      if (remaining <= 0) break;
      if (start < line.length &&
          TextPainter.isLowSurrogate(line.codeUnitAt(start))) {
        start++;
      }
      end = end.clamp(0, line.length);
      final cut = end - start > remaining;
      if (cut) end = start + remaining;
      if (end > start &&
          TextPainter.isHighSurrogate(line.codeUnitAt(end - 1))) {
        end--;
      }
      if (end > start) text.write(line.substring(start, end));
      if (cut || text.length == kResponseTextChunkChars) break;
    }
    return text.toString();
  }
}
