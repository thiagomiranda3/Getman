// Keep the active request input in view during a resize. Use the old
// viewport before the list recycles a row or the editor lays out a new
// gutter. Never chase a selection the user has already scrolled past.
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

class RequestInputScrollController extends ScrollController {
  new({
    this.caret,
    this.followEnd,
    super.initialScrollOffset,
    super.keepScrollOffset,
    super.onDetach,
  }) : assert(
         caret == null || followEnd == null,
         'A viewport can follow either a caret or the bottom pane.',
       );
  final Rect? Function()? caret;
  // For stacked editors: follow the bottom pane only while editing there
  // and still at the bottom, without reversing a manual scroll offset.
  final bool Function()? followEnd;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _RequestInputPosition(
    caret,
    followEnd,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
  );
}

class _RequestInputPosition extends ScrollPositionWithSingleContext {
  new(
    this._caret,
    this._followEnd, {
    required super.physics,
    required super.context,
    required super.oldPosition,
    required super.initialPixels,
    required super.keepScrollOffset,
  });

  final Rect? Function()? _caret;
  final bool Function()? _followEnd;

  bool _checkField = false;

  Rect? _field() {
    final target = FocusManager.instance.primaryFocus?.context;
    if (target == null || !target.mounted) return null;
    final box = target.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport is! RenderViewport || !identical(viewport.offset, this)) {
      return null;
    }
    final input = target
        .findAncestorStateOfType<EditableTextState>()
        ?.renderEditable;
    if (input == null || !input.attached) return null;
    final point = input.localToGlobal(Offset.zero, ancestor: viewport);
    return Rect.fromLTWH(point.dx, point.dy, 0, input.preferredLineHeight);
  }

  @override
  bool applyViewportDimension(double next) {
    if (_followEnd == null &&
        haveDimensions &&
        next != viewportDimension &&
        !outOfRange &&
        !isScrollingNotifier.value) {
      final rect = (_caret ?? _field)();
      if (rect != null && rect.top >= 0 && rect.bottom <= viewportDimension) {
        _checkField = _caret == null;
        if (rect.bottom > next) {
          correctBy(math.min(rect.top, rect.bottom - next));
        }
      }
    }
    return super.applyViewportDimension(next);
  }

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    if (_followEnd != null &&
        haveDimensions &&
        !isScrollingNotifier.value &&
        pixels == this.maxScrollExtent &&
        maxScrollExtent > pixels &&
        _followEnd()) {
      correctBy(maxScrollExtent - pixels);
    }
    if (!super.applyContentDimensions(minScrollExtent, maxScrollExtent)) {
      return false;
    }
    if (!_checkField) return true;
    _checkField = false;
    // A simultaneous text scale change can move the field again as
    // preceding rows take their new heights. Refine the offset once.
    final rect = _field();
    if (rect == null || rect.bottom <= viewportDimension) return true;
    final shift = math.min(rect.top, rect.bottom - viewportDimension);
    if (shift <= 0 || pixels >= maxScrollExtent) return true;
    correctPixels(math.min(maxScrollExtent, pixels + shift));
    return false;
  }
}
