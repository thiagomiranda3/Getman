// Anchor the history reader to a visible request, even with variable-height
// timestamps and day headings. The closed drawer retains no request data.
part of 'package:getman/features/history/presentation/widgets/history_list.dart';

/// Restore each list independently. A different search starts at the first
/// match. Clearing even an empty result resumes the unfiltered history.
class HistoryListSession extends SidebarListSession {
  final _unfiltered = _HistoryPlace();
  _HistoryPlace _filtered = _HistoryPlace();
  String _active = '';

  _HistoryPlace _forQuery(String text) {
    if (text != _active) {
      _active = text;
      _filtered = _HistoryPlace();
    }
    return text.isEmpty ? _unfiltered : _filtered;
  }
}

typedef _Anchor = ({String id, int index, double offset, double height});

class _HistoryPlace {
  double pixels = 0;
  // A burst of re-sends can replace several adjacent IDs at once.
  final visible = <_Anchor>[];
}

typedef _HistoryMetrics = ({
  TextScaler text,
  bool clock24,
  bool compact,
  double target,
});

class _HistoryViewport extends StatefulWidget {
  new({
    required this.place,
    required this.rows,
    required this.builder,
    super.key,
  }) : indices = {
         for (final (index, row) in rows.indexed)
           if (row case _EntryRow(:final config)) config.id: index,
       };

  final _HistoryPlace place;
  final List<_HistoryRow> rows;
  final Map<String, int> indices;
  final IndexedWidgetBuilder builder;

  @override
  State<_HistoryViewport> createState() => _HistoryViewportState();
}

class _HistoryViewportState extends State<_HistoryViewport> {
  late final _controller = ScrollController(
    initialScrollOffset: widget.place.pixels,
    keepScrollOffset: false,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomScrollView(
    controller: _controller,
    slivers: [
      _HistorySliver(widget, (
        text: MediaQuery.textScalerOf(context),
        clock24: MediaQuery.alwaysUse24HourFormatOf(context),
        compact: context.appLayout.isCompact,
        target: context.touchTargetMin,
      )),
    ],
  );
}

class _HistorySliver extends SliverList {
  new(this.list, this.metrics)
    : super(
        delegate: SliverChildBuilderDelegate(
          list.builder,
          childCount: list.rows.length,
          findChildIndexCallback: (key) =>
              key is ValueKey<String> ? list.indices[key.value] : null,
        ),
      );
  final _HistoryViewport list;
  final _HistoryMetrics metrics;

  @override
  RenderSliverList createRenderObject(BuildContext context) =>
      _ReadingList(context as SliverMultiBoxAdaptorElement, list, metrics);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _ReadingList renderObject,
  ) {
    super.updateRenderObject(context, renderObject);
    renderObject.update(list, metrics);
  }
}

// A fixed extent would clip long localized failures or a wrapped clock.
// Seed SliverList at a measured row instead. It can then lay out a bounded
// neighbourhood both after a prepend and on reopening a very deep list.
class _ReadingList extends RenderSliverList {
  new(RenderSliverBoxChildManager manager, this._list, this._metrics)
    : super(childManager: manager);

  _HistoryViewport _list;
  _HistoryMetrics _metrics;
  double? _width;
  bool _changed = true;

  void update(_HistoryViewport list, _HistoryMetrics metrics) {
    if (identical(_list, list) && _metrics == metrics) return;
    _list = list;
    _metrics = metrics;
    _changed = true;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final place = _list.place;
    if (_changed || _width != constraints.crossAxisExtent) {
      _changed = false;
      _width = constraints.crossAxisExtent;
      if (constraints.scrollOffset > 0 && place.pixels > 0) {
        final correction = _resume(place);
        if (correction != 0) {
          geometry = SliverGeometry(scrollOffsetCorrection: correction);
          return;
        }
      }
    }
    // A jump back to the top must start at the real first item, independent
    // of any previous estimate for rows outside the cache.
    if (constraints.scrollOffset == 0 &&
        firstChild != null &&
        indexOf(firstChild!) > 0) {
      collectGarbage(childCount, 0);
    }
    super.performLayout();
    if (geometry?.scrollOffsetCorrection == null) _remember(place);
  }

  double _resume(_HistoryPlace place) {
    place.visible.removeWhere((row) => !_list.indices.containsKey(row.id));
    final anchor = place.visible.firstOrNull;
    // All visible entries disappeared, e.g. history was cleared while closed.
    if (anchor == null) return -constraints.scrollOffset;
    final index = _list.indices[anchor.id]!;

    // Keep the matching element and its followers mounted so a focused
    // or pressed action survives. Discard only the preceding cache rows.
    var before = 0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (indexOf(child) >= index) break;
      before++;
    }
    if (before > 0) collectGarbage(before, 0);
    if (firstChild != null && indexOf(firstChild!) != index) {
      collectGarbage(childCount, 0);
    }
    // Only the off-screen prefix length is estimated. Give the viewport
    // and the actual row the exact same shift, keeping their difference
    // (including an in-flight manual scroll) unchanged.
    final shift = (index - anchor.index) * anchor.height;
    final change = math.max(
      shift,
      -math.min(anchor.offset, constraints.scrollOffset),
    );
    final target = anchor.offset + change;
    final leading = firstChild;
    if (leading == null) {
      addInitialChild(index: index, layoutOffset: target);
    } else {
      (leading.parentData! as SliverMultiBoxAdaptorParentData).layoutOffset =
          target;
    }
    place.pixels += change;
    return change;
  }

  void _remember(_HistoryPlace place) {
    if (constraints.remainingPaintExtent <= 0) return;
    final pixels = constraints.scrollOffset;
    // After deletion, keep the surviving neighbour for a possible Undo.
    // After manual scroll prefer the title nearest the top. A sliver of
    // the preceding row can disappear entirely when that row unwraps.
    final visible = place.visible;
    final old = place.pixels == pixels ? visible.firstOrNull?.id : null;
    place.pixels = pixels;
    visible.clear();
    if (pixels <= 0) return;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final offset = childScrollOffset(child)!;
      if (visible.isNotEmpty &&
          offset >= pixels + constraints.remainingPaintExtent) {
        break;
      }
      final height = paintExtentOf(child);
      if (offset + height <= pixels) continue;
      final index = indexOf(child);
      if (_list.rows[index] case _EntryRow(:final config)) {
        final anchor = (
          id: config.id,
          index: index,
          offset: offset,
          height: height,
        );
        final closer =
            old == null &&
            visible.isNotEmpty &&
            (offset - pixels).abs() < (visible.first.offset - pixels).abs();
        if (config.id == old || closer) {
          visible.insert(0, anchor);
        } else {
          visible.add(anchor);
        }
      }
    }
  }
}
