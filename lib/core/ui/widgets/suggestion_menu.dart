// Viewport and scroll handling shared by text-field and code completions.
// Keep keyboard highlights in view across resizes. Pointer scrolling can
// browse other choices independently until the next key press.
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// A resizing Scaffold can consume the keyboard insets without resizing
/// the field itself. Subscribe to view metrics only while a menu is open.
class SuggestionMenuViewport extends StatelessWidget {
  const new({required this.builder, super.key});
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => MediaQuery.fromView(
    view: View.of(context),
    child: Builder(builder: builder),
  );
}

class SuggestionScrollController extends ScrollController {
  new({required this._itemCount, required this._selected})
    : super(keepScrollOffset: false);
  final int Function() _itemCount;
  final int Function() _selected;

  bool get ready =>
      positions.length == 1 &&
      position.hasContentDimensions &&
      position.viewportDimension > 0 &&
      _itemCount() > 0;

  // Both menus use a single-line prototype with zero list padding.
  // The full range includes choices the lazy list has not built yet.
  double _extent(ScrollMetrics metrics) =>
      (metrics.maxScrollExtent + metrics.viewportDimension) / _itemCount();

  double _offset(ScrollMetrics metrics) {
    if (_itemCount() == 0) return metrics.minScrollExtent;
    final height = metrics.viewportDimension;
    final extent = _extent(metrics);
    final top = _selected() * extent;
    final last = top + extent - height;
    return metrics.pixels
        .clamp(math.min(last, top), top)
        .clamp(metrics.minScrollExtent, metrics.maxScrollExtent)
        .toDouble();
  }

  void revealSelected() {
    if (!ready) return;
    final target = _offset(position);
    if (offset != target) jumpTo(target);
  }

  /// A hidden highlight needs a separate press after it has been revealed.
  /// Pointer taps target the actual row and do not use this keyboard guard.
  bool ensureVisibleForAcceptance() {
    if (!ready) return false;
    final metrics = position;
    final extent = _extent(metrics);
    final top = _selected() * extent;
    if (top + extent <= metrics.pixels ||
        top >= metrics.pixels + metrics.viewportDimension) {
      revealSelected();
      return false;
    }
    return true;
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _SuggestionPosition(
    _offset,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

class _SuggestionPosition extends ScrollPositionWithSingleContext {
  new(
    this.reveal, {
    required super.physics,
    required super.context,
    required super.oldPosition,
  }) : super(keepScrollOffset: false);

  final double Function(ScrollMetrics) reveal;
  (double, double)? _dimensions;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    if (!super.applyContentDimensions(minScrollExtent, maxScrollExtent)) {
      return false;
    }
    // Ordinary pointer scrolling has unchanged dimensions. Never snap it
    // back to the keyboard selection unless the viewport or list changed.
    final dimensions = (maxScrollExtent, viewportDimension);
    if (_dimensions == dimensions) return true;
    _dimensions = dimensions;
    final target = reveal(this);
    if (target == pixels) return true;
    correctPixels(target);
    return false;
  }
}
