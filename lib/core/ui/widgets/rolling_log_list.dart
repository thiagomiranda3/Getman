// Lazily render theme-specific realtime rows. As the bounded log rolls,
// move both the selection and the viewport with surviving frames.
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/ui/material.dart';

/// Pass a row constructor so it never captures a batch or a build context.
/// The sequence stays with the event even as it moves towards the top.
typedef LogRowBuilder = Widget Function(AppLogLine line, int sequence);

/// Live rows carry a stable [AppLogLine.source] per event. The session
/// supplies a new list after each batch and a fresh key on reconnect.
/// Without a source the slot remains a plain, static list.
class RollingLogList extends StatefulWidget {
  const new({
    required this.lines,
    required this.itemBuilder,
    this.controller,
    this.padding,
    super.key,
  });

  final List<AppLogLine> lines;
  final LogRowBuilder itemBuilder;
  final ScrollController? controller;
  final EdgeInsetsGeometry? padding;

  @override
  State<RollingLogList> createState() => _RollingLogListState();
}

class _RollingLogListState extends State<RollingLogList> {
  int _first = 0;

  @override
  void didUpdateWidget(RollingLogList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final lines = widget.lines;
    final prior = oldWidget.lines;
    final source = lines.firstOrNull?.source;
    if (source == null || prior.isEmpty) return;
    // A live batch only appends and trims from the front. Reject a
    // replacement rather than ever assigning selection to another event.
    final trim = prior.indexWhere((line) => identical(line.source, source));
    if (trim < 0 || prior.length - trim > lines.length) {
      _first += prior.length;
      return;
    }
    for (var i = trim; i < prior.length; i++) {
      if (!identical(prior[i].source, lines[i - trim].source)) {
        _first += prior.length;
        return;
      }
    }
    _first += trim;
  }

  @override
  Widget build(BuildContext context) {
    final first = _first;
    final count = widget.lines.length;
    if (widget.lines.firstOrNull?.source == null) {
      return ListView.builder(
        controller: widget.controller,
        padding: widget.padding,
        itemCount: count,
        itemBuilder: (_, i) => widget.itemBuilder(widget.lines[i], i),
      );
    }
    return _LogScrollView(
      controller: widget.controller,
      padding: widget.padding,
      semanticChildCount: count,
      sliver: _RollingSliver(
        first: first,
        delegate: SliverChildBuilderDelegate(
          (_, index) => _LiveLine(
            key: ValueKey(first + index),
            line: widget.lines[index],
            sequence: first + index,
            builder: widget.itemBuilder,
          ),
          childCount: count,
          findChildIndexCallback: (key) {
            final index = (key as ValueKey<int>).value - first;
            return index >= 0 && index < count ? index : null;
          },
        ),
      ),
    );
  }
}

// Cache only the mounted row. The underlying widget still reads its own
// theme, locale and text scale and receives layout changes as usual.
class _LiveLine extends StatefulWidget {
  const new({
    required this.line,
    required this.sequence,
    required this.builder,
    required super.key,
  });

  final AppLogLine line;
  final int sequence;
  final LogRowBuilder builder;

  @override
  State<_LiveLine> createState() => _LiveLineState();
}

class _LiveLineState extends State<_LiveLine> {
  Widget? _row;

  @override
  void didUpdateWidget(_LiveLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.builder != widget.builder ||
        !identical(oldWidget.line.source, widget.line.source) ||
        oldWidget.line.kind != widget.line.kind ||
        oldWidget.line.text != widget.line.text) {
      _row = null;
    }
  }

  @override
  Widget build(BuildContext context) =>
      _row ??= widget.builder(widget.line, widget.sequence);
}

// Retain ListView's controller, safe-area padding and scroll semantics.
class _LogScrollView extends BoxScrollView {
  const new({
    required this.sliver,
    required super.semanticChildCount,
    super.controller,
    super.padding,
  });

  final Widget sliver;

  @override
  Widget buildChildLayout(BuildContext context) => sliver;
}

class _RollingSliver extends SliverList {
  const new({required this.first, required super.delegate});

  final int first;

  // We restore the leading offset ourselves. Don't inflate another row for
  // each slot vacated by a moved child.
  @override
  SliverMultiBoxAdaptorElement createElement() =>
      SliverMultiBoxAdaptorElement(this);

  @override
  _RenderRollingSliver createRenderObject(BuildContext context) =>
      _RenderRollingSliver(
        childManager: context as SliverMultiBoxAdaptorElement,
        first: first,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderRollingSliver renderObject,
  ) {
    renderObject.rollTo(first);
  }
}

class _RenderRollingSliver extends RenderSliverList {
  new({required super.childManager, required this._first});

  int _first;
  int _removed = 0;
  double _leadingOffset = 0;
  int _leadingIndex = 0;
  final _heights = <double>[];

  void rollTo(int value) {
    if (_first == value) return;
    _removed += value - _first;
    _first = value;
    markNeedsLayout();
  }

  // RenderSliverList measures each row as it passes through the viewport,
  // even on a jump. Remember only the numbers, never widgets or messages.
  @override
  double paintExtentOf(RenderBox child) {
    final height = super.paintExtentOf(child);
    final index = indexOf(child);
    while (index >= _heights.length) {
      _heights.add(0);
    }
    _heights[index] = height;
    return height;
  }

  @override
  void performLayout() {
    if (_removed > 0) {
      var shift = 0.0;
      final trim = math.min(_removed, _heights.length);
      for (var i = 0; i < trim; i++) {
        shift += _heights[i];
      }
      _heights.removeRange(0, trim);
      final expected = math.max(0, _leadingIndex - _removed);
      _removed = 0;
      // Flutter can inflate a replacement at the old index of an expired
      // (possibly kept-alive) child. It cannot anchor this viewport.
      final stale = calculateLeadingGarbage(firstIndex: expected);
      if (stale > 0) collectGarbage(stale, 0);
      if (firstChild != null && indexOf(firstChild!) != expected) {
        collectGarbage(childCount, 0);
      }
      // Reindexing invalidates the leading child's offset. Move its origin
      // and the viewport together, before paint and without cancelling a drag.
      final leading = firstChild;
      if (leading != null) {
        (leading.parentData! as SliverMultiBoxAdaptorParentData).layoutOffset =
            indexOf(leading) == 0 ? 0 : math.max(0, _leadingOffset - shift);
      }
      final correction = math.min(shift, constraints.scrollOffset);
      if (correction > 0) {
        geometry = SliverGeometry(scrollOffsetCorrection: -correction);
        return;
      }
    }
    super.performLayout();
    _leadingOffset = firstChild == null
        ? 0
        : childScrollOffset(firstChild!) ?? 0;
    _leadingIndex = firstChild == null ? 0 : indexOf(firstChild!);
  }
}
