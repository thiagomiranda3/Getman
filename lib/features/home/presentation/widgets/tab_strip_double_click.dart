// Double-click on the tab strip's EMPTY area opens a new tab (Postman
// parity): TabStripDoubleClickDetector wraps the strip's scrollable and
// observes completed primary clicks through a raw Listener, and each
// chip is wrapped in TabChipHitTarget so clicks that land on a chip never
// count as "empty area".
//
// Gotchas: this deliberately does NOT use GestureDetector.onDoubleTap — an
// ancestor double-tap recognizer holds the gesture arena for ~300ms on every
// click, which would delay every chip's onTap (tab switching would lag).
// A Listener only observes, so chip taps stay instant; chip discrimination
// is a subtree hit test for the TabChipHitMarker MetaData instead.
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Hit-test marker carried by [TabChipHitTarget]'s [MetaData] so
/// [TabStripDoubleClickDetector] can tell "on a chip" from "empty strip".
class TabChipHitMarker {
  const new();
}

/// Wraps one tab chip so pointer downs on it are excluded from the strip's
/// double-click-to-new-tab detection.
class TabChipHitTarget extends StatelessWidget {
  const new({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      MetaData(metaData: const TabChipHitMarker(), child: child);
}

/// Detects a double primary-click on the tab strip's empty area (anywhere in
/// [child] that is not covered by a [TabChipHitTarget]) and calls [onNewTab] —
/// the same action as the "+" button.
class TabStripDoubleClickDetector extends StatefulWidget {
  const new({required this.onNewTab, required this.child, super.key});
  final VoidCallback onNewTab;
  final Widget child;

  @override
  State<TabStripDoubleClickDetector> createState() =>
      _TabStripDoubleClickDetectorState();
}

class _TabStripDoubleClickDetectorState
    extends State<TabStripDoubleClickDetector> {
  PointerDownEvent? _down;
  PointerDownEvent? _previous;

  void _reset() {
    _down = null;
    _previous = null;
  }

  /// Whether [globalPosition] lands on a tab chip: hit-tests only this
  /// detector's subtree and looks for the [TabChipHitMarker] MetaData.
  bool _hitsTabChip(Offset globalPosition) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached) return false;
    final result = BoxHitTestResult();
    box.hitTest(result, position: box.globalToLocal(globalPosition));
    return result.path.any(
      (entry) =>
          entry.target is RenderMetaData &&
          (entry.target as RenderMetaData).metaData is TabChipHitMarker,
    );
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_down != null ||
        event.buttons != kPrimaryButton ||
        _hitsTabChip(event.position)) {
      _reset();
      return;
    }
    _down = event;
  }

  void _onPointerMove(PointerMoveEvent event) {
    final down = _down;
    if (down != null &&
        (down.pointer != event.pointer ||
            (event.position - down.position).distance > kTouchSlop)) {
      _reset();
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    final down = _down;
    if (down == null ||
        down.pointer != event.pointer ||
        event.timeStamp - down.timeStamp > kDoubleTapTimeout ||
        _hitsTabChip(event.position)) {
      _reset();
      return;
    }
    final previous = _previous;
    _down = null;
    _previous = down;
    if (previous == null || previous.kind != down.kind) return;
    final interval = down.timeStamp - previous.timeStamp;
    if (!interval.isNegative &&
        interval <= kDoubleTapTimeout &&
        (down.position - previous.position).distance <= kDoubleTapSlop) {
      _reset();
      widget.onNewTab();
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onPointerDown,
    onPointerMove: _onPointerMove,
    onPointerUp: _onPointerUp,
    onPointerCancel: (_) => _reset(),
    onPointerSignal: (_) => _reset(),
    onPointerPanZoomStart: (_) => _reset(),
    child: widget.child,
  );
}
