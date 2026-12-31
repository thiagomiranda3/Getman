// The single AppDecoration.wrapInteractive implementation shared by every
// theme (see the class doc below) — a uniform tap-press feel across themes.

import 'package:getman/core/ui/material.dart';

/// Give custom tap targets a quick opacity dim and tiny scale. Controls that
/// own their gesture already provide pressed, disabled and focus feedback.
class SubtlePress extends StatefulWidget {
  const new({
    required this.child,
    super.key,
    this.onTap,
    this.scaleDown,
    this.animate = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double? scaleDown;
  final bool animate;

  @override
  State<SubtlePress> createState() => _SubtlePressState();
}

class _SubtlePressState extends State<SubtlePress> {
  bool _pressed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.onTap != null && MediaQuery.disableAnimationsOf(context)) {
      _pressed = false;
    }
  }

  @override
  void didUpdateWidget(SubtlePress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.animate || widget.onTap == null) _pressed = false;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null) return widget.child;
    if (!widget.animate || MediaQuery.disableAnimationsOf(context)) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: widget.child,
      );
    }
    final scale = _pressed ? (widget.scaleDown ?? 0.99) : 1.0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: scale,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          opacity: _pressed ? 0.85 : 1.0,
          child: widget.child,
        ),
      ),
    );
  }
}
