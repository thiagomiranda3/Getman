// Cancel a native Draggable or ReorderableListView through its pointer route.
// Escape applies only to the pressed pointer in this region. The enclosing
// menu, editor or sheet keeps focus and handles subsequent keys normally.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class EscapeDragRegion extends StatefulWidget {
  const new({required this.child, this.enabled = true, super.key});
  final bool enabled;
  final Widget child;

  @override
  State<EscapeDragRegion> createState() => _EscapeDragRegionState();
}

class _EscapeDragRegionState extends State<EscapeDragRegion> {
  int? _pointer;

  void _start(PointerDownEvent event) {
    if (event.buttons != kPrimaryButton || _pointer != null) return;
    _pointer = event.pointer;
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
  }

  void _finish(PointerEvent event) {
    if (_pointer == event.pointer) _clear();
  }

  void _clear() {
    _pointer = null;
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
  }

  KeyEventResult _onKey(KeyEvent event) {
    final pointer = _pointer;
    if (pointer == null ||
        event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    _clear();
    GestureBinding.instance.cancelPointer(pointer);
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: widget.enabled ? _start : null,
    onPointerUp: _finish,
    onPointerCancel: _finish,
    child: widget.child,
  );
}
