// Pane divider. Drag deltas update the owner's local preview. Release commits
// once, while Escape or a canceled pointer restores the saved geometry.
// Keyboard arrows adjust the same axis using the current theme's spacing.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class Splitter extends StatefulWidget {
  const new({
    required this.isVertical,
    required this.onUpdate,
    super.key,
    this.onEnd,
    this.onCancel,
    this.onDoubleTap,
    this.semanticLabel,
  });
  final bool isVertical;
  final ValueChanged<double> onUpdate;
  final VoidCallback? onEnd;
  final VoidCallback? onCancel;
  final VoidCallback? onDoubleTap;
  final String? semanticLabel;

  @override
  State<Splitter> createState() => _SplitterState();
}

class _SplitterState extends State<Splitter> {
  bool _hovered = false;
  bool _focused = false;
  bool _dragging = false;
  bool _aborted = false;

  void _start(DragStartDetails _) {
    _aborted = false;
    setState(() => _dragging = true);
    // Keep focus in the editor. Register only for this pointer gesture.
    FocusManager.instance.addEarlyKeyEventHandler(_escape);
  }

  KeyEventResult _escape(KeyEvent event) {
    if (!_dragging ||
        event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    _abort();
    return KeyEventResult.handled;
  }

  void _abort() {
    if (!_dragging) return;
    _aborted = true;
    _finish(cancel: true);
  }

  void _finish({bool cancel = false}) {
    FocusManager.instance.removeEarlyKeyEventHandler(_escape);
    if (_dragging) setState(() => _dragging = false);
    // Owners without a rollback callback must still release any override.
    if (cancel && widget.onCancel != null) {
      widget.onCancel!();
    } else {
      widget.onEnd?.call();
    }
  }

  void _step(double direction) {
    if (_dragging) return;
    widget.onUpdate(context.appLayout.controlSpacing * direction);
    widget.onEnd?.call();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event is KeyUpEvent ||
        keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final increase = widget.isVertical
        ? LogicalKeyboardKey.arrowDown
        : LogicalKeyboardKey.arrowRight;
    final decrease = widget.isVertical
        ? LogicalKeyboardKey.arrowUp
        : LogicalKeyboardKey.arrowLeft;
    final key = event.logicalKey;
    if (event is KeyDownEvent &&
        key == LogicalKeyboardKey.enter &&
        !_dragging &&
        widget.onDoubleTap != null) {
      widget.onDoubleTap!();
      return KeyEventResult.handled;
    }
    if (key != increase && key != decrease) return KeyEventResult.ignored;
    _step(key == increase ? 1 : -1);
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_escape);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final vertical = widget.isVertical;
    final active = _dragging || _hovered || _focused;
    final handle = TextFieldTapRegion(
      child: Focus(
        onFocusChange: (focus) => setState(() => _focused = focus),
        onKeyEvent: _onKey,
        child: GestureDetector(
          dragStartBehavior: DragStartBehavior.down,
          onDoubleTap: widget.onDoubleTap,
          onPanStart: _start,
          onPanUpdate: (details) {
            final delta = vertical ? details.delta.dy : details.delta.dx;
            if (!_aborted && delta != 0) widget.onUpdate(delta);
          },
          onPanEnd: (_) {
            if (!_aborted) _finish();
          },
          onPanCancel: () {
            if (!_aborted) _finish(cancel: true);
          },
          // Once the gesture arena has been won, Flutter reports a canceled
          // pointer through onPanEnd. Observe the raw cancellation first.
          child: Listener(
            onPointerCancel: (_) => _abort(),
            child: MouseRegion(
              cursor: vertical
                  ? SystemMouseCursors.resizeUpDown
                  : SystemMouseCursors.resizeLeftRight,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: Container(
                width: vertical ? double.infinity : layout.splitterThickness,
                height: vertical ? layout.splitterThickness : double.infinity,
                color: Colors.transparent,
                child: Center(
                  child: Container(
                    width: vertical
                        ? layout.splitterGrabSize
                        : layout.splitterLineSize,
                    height: vertical
                        ? layout.splitterLineSize
                        : layout.splitterGrabSize,
                    decoration: BoxDecoration(
                      color: active
                          ? theme.colorScheme.primary
                          : theme.dividerColor.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(
                        context.appShape.panelRadius / 2,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // Split view supplies its own percentage-aware semantics around this.
    if (widget.semanticLabel == null) return handle;
    return Semantics(
      label: widget.semanticLabel,
      onIncrease: () => _step(1),
      onDecrease: () => _step(-1),
      child: handle,
    );
  }
}
