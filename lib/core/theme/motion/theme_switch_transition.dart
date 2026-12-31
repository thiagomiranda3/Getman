// ThemeSwitchTransition plays a brief one-shot accent sweep/dissolve overlay
// over `child` whenever `themeId` changes, so switching themes feels
// intentional rather than an instant cut. Instant (no overlay) when
// reduceEffects, matching main.dart's `themeAnimationDuration:
// Duration.zero` decision. The sweep accent is `colorScheme.primary`
// (resolved via `themeSwitchSweepAccent`), never `ThemeData.primaryColor` —
// AURIS's kit leaves primaryColor at the framework default (near-black in
// dark mode, stock blue in light), the documented AURIS primaryColor gotcha.

import 'package:getman/core/theme/motion/motion_state.dart';
import 'package:getman/core/ui/material.dart';

/// Resolves the sweep's accent color for the current theme.
///
/// `colorScheme.primary`, never `ThemeData.primaryColor`: themes that compose
/// an external kit (AURIS) leave `primaryColor` at the framework default —
/// near-black in dark mode, stock blue in light — so a primaryColor sweep
/// reads as an off-brand flash there (the documented AURIS primaryColor
/// gotcha).
@visibleForTesting
Color themeSwitchSweepAccent(BuildContext context) =>
    Theme.of(context).colorScheme.primary;

/// Plays a brief one-shot sweep/dissolve overlay whenever [themeId] changes, so
/// switching themes feels intentional rather than an instant cut. Instant (no
/// overlay) when [reduceEffects] — matching main.dart's themeAnimationDuration:
/// Duration.zero decision.
class ThemeSwitchTransition extends StatefulWidget {
  const new({
    required this.themeId,
    required this.reduceEffects,
    required this.child,
    super.key,
  });

  final String themeId;
  final bool reduceEffects;
  final Widget child;

  @override
  State<ThemeSwitchTransition> createState() => _ThemeSwitchTransitionState();
}

class _ThemeSwitchTransitionState extends MotionState<ThemeSwitchTransition> {
  AnimationController? _sweep;

  @override
  bool get animate => !widget.reduceEffects;

  @override
  void syncMotion() {
    if (!motionActive && (_sweep?.isAnimating ?? false)) _sweep!.reset();
  }

  @override
  void didUpdateWidget(ThemeSwitchTransition old) {
    super.didUpdateWidget(old);
    if (old.themeId == widget.themeId || !motionActive) return;
    final sweep = _sweep ??=
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 300),
        )..addStatusListener((status) {
          // Only mount and remove the overlay. Its painter handles every frame.
          if (!status.isAnimating) setState(() {});
        });
    if (sweep.isAnimating) {
      // Browsing the picker quickly should not chain flashes over the editor.
      sweep.reset();
    } else {
      sweep.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _sweep?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        if (_sweep case final sweep? when sweep.isAnimating)
          Positioned.fill(
            key: const ValueKey('theme_switch_overlay'),
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _SweepPainter(
                    t: sweep,
                    color: themeSwitchSweepAccent(context),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// A horizontal accent sweep that wipes left→right (0..0.5) then reveals
/// (0.5..1). Built once; [t] drives repaint via `super(repaint:)`.
class _SweepPainter extends CustomPainter {
  new({required this.t, required this.color}) : super(repaint: t);
  final Animation<double> t;
  final Color color;

  // Reused across frames — only `.shader` mutates per draw (allocating a
  // Paint per frame was the hot spot).
  final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    // Cover then uncover: a wide band travels left->right; opacity peaks mid.
    final v = t.value;
    final x =
        Curves.easeInOut.transform(v) * (size.width * 1.6) - size.width * 0.3;
    final alpha = 4 * v * (1 - v) * .14;
    // Zero-alpha edges keep the ACCENT's RGB — not Color(0x00000000)
    // (transparent BLACK), whose fade drags the band through a muddy dark
    // mid-stop (the documented transparent-lerp gotcha).
    final edge = color.withValues(alpha: 0);
    _paint.shader =
        LinearGradient(
          colors: [
            edge,
            color.withValues(alpha: alpha),
            edge,
          ],
        ).createShader(
          Rect.fromLTWH(x - size.width * 0.4, 0, size.width * 0.8, size.height),
        );
    canvas.drawRect(Offset.zero & size, _paint);
  }

  @override
  bool shouldRepaint(covariant _SweepPainter old) =>
      old.t != t || old.color != color;
}
