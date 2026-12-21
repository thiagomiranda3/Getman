// The opening transform carries hit testing with it, so a moving command
// remains tappable at its visible position. Hover tilt stays within the row.
import 'dart:math' as math;

import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class AxiomHinge extends StatelessWidget {
  const new({
    required this.child,
    this.item = false,
    this.dialog = false,
    super.key,
  });
  final Widget child;
  final bool item;
  final bool dialog;
  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final (pitch, yaw) = switch ((dialog, item)) {
      (true, _) => (.38, 0.0),
      (_, true) => (.86, -.82),
      _ => (1.13, .14),
    };
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1, end: 0),
      duration: Duration(milliseconds: item ? 320 : 420),
      curve: Curves.easeOutQuad,
      child: child,
      builder: (context, angle, body) => Transform(
        alignment: item ? Alignment.centerLeft : Alignment.topCenter,
        transform: Matrix4.identity()
          ..setEntry(3, 2, .0011)
          ..rotateX(angle * pitch)
          ..rotateY(angle * yaw)
          ..scaleByDouble(1 - .08 * angle, 1 - .08 * angle, 1, 1),
        child: body,
      ),
    );
  }
}

/// Mouse-only tilt around each command's local center. The hit target
/// itself never moves, including near the edges of an adjacent command.
class AxiomCommand extends StatefulWidget {
  const new({required this.child, super.key});
  final Widget child;
  @override
  State<AxiomCommand> createState() => _AxiomCommandState();
}

class _AxiomCommandState extends State<AxiomCommand> {
  Offset? _look;
  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return AxiomHinge(
      item: true,
      child: MouseRegion(
        onHover: (event) {
          final size = context.size;
          if (size == null || size.isEmpty) return;
          setState(
            () => _look = Offset(
              event.localPosition.dx / size.width - .5,
              event.localPosition.dy / size.height - .5,
            ),
          );
        },
        onExit: (_) => setState(() => _look = null),
        child: TweenAnimationBuilder<Offset>(
          tween: Tween(end: _look ?? Offset.zero),
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          child: widget.child,
          builder: (context, look, body) => Transform(
            transformHitTests: false,
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, .002)
              ..rotateX(-look.dy * .54)
              ..rotateY(look.dx * .27),
            child: body,
          ),
        ),
      ),
    );
  }
}

AppMotion axiomMotion(AppMotion base) => base.copyWith(
  treeDragFeedback: (context, {required child}) {
    final chip = base.treeDragFeedback(context, child: child);
    if (MediaQuery.disableAnimationsOf(context)) return chip;
    return Transform(
      alignment: Alignment.center,
      transform: Matrix4.identity()
        ..setEntry(3, 2, .0018)
        ..rotateX(-.21)
        ..rotateY(-.23)
        ..rotateZ(-.035),
      child: chip,
    );
  },
  treeExpandFlourish: (context, {required expanded, required child}) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: expanded ? 1 : 0),
      duration: const Duration(milliseconds: 360),
      curve: Curves.easeInOut,
      child: child,
      builder: (context, t, icon) => Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()
          ..setEntry(3, 2, .005)
          ..rotateY(t * 2 * math.pi),
        child: icon,
      ),
    );
  },
);
