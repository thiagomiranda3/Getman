// A view through an observatory. The floor and lights move at different
// depths. A second isolated canvas fits the instrument to the response pane.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:getman/core/theme/themes/axiom/axiom_rotor.dart';
import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_background.dart';
import 'package:getman/core/ui/material.dart';

const double _tau = 2 * math.pi;

class AxiomScene extends SceneArt {
  const new();
  @override
  void landscape(SceneCanvas pen) {
    final x = pen.width * .76 - pen.dx * .055;
    final horizon = 389 - pen.dy * .05;
    pen.sky(
      pen.dark ? const Color(0xFF04091A) : const Color(0xFFDCEFFF),
      pen.dark ? const Color(0xFF0B2148) : const Color(0xFFF9FDFF),
    );
    pen.glow(x, horizon - 88, 350, pen.primary.withValues(alpha: .16));
    pen.glow(x + 191, horizon, 272, pen.accent.withValues(alpha: .12));
    // A deterministic three-plane dust field, with no random state on paint.
    for (var i = 0; i < 170; i++) {
      final depth = (i % 5 + 1) * .016;
      final u = (i * 197.137 - pen.dx * depth) % (pen.width + 32) - 16;
      final v =
          (i * 79.91 - pen.dy * depth + pen.wave(2, i * .31) * 3) % horizon;
      final light = i % 7 == 0 ? pen.accent : pen.primary;
      pen.dot(
        u,
        v,
        depth * 11,
        light.withValues(alpha: .32 + .22 * pen.wave(4, i * .27)),
      );
    }
    _ridge(pen, x, horizon, far: true);
    _ridge(pen, x, horizon, far: false);
    final line = pen.primary.withValues(alpha: pen.dark ? .16 : .11);
    for (var i = -28; i <= 28; i++) {
      pen.line(x, horizon, x + i * 85 - pen.dx * .28, 600, line, .65);
    }
    for (var i = 1; i < 28; i++) {
      final y = horizon + 325 / (i + .5);
      pen.line(0, y, pen.width, y, line, .65);
    }
    pen.canvas.drawRect(
      Rect.fromLTWH(0, horizon - 54, pen.width, 112),
      pen.brush
        ..style = PaintingStyle.fill
        ..shader = ui.Gradient.linear(
          Offset(0, horizon - 54),
          Offset(0, horizon + 58),
          [
            pen.colors.surface.withValues(alpha: 0),
            pen.colors.surface.withValues(alpha: .94),
            pen.colors.surface.withValues(alpha: 0),
          ],
          const [0, .5, 1],
        ),
    );
  }

  // Staggered triangles converge on a valley behind the floating shelf.
  void _ridge(SceneCanvas pen, double x, double horizon, {required bool far}) {
    final drift = pen.dx * (far ? .04 : .13);
    final width = far ? 92.0 : 70.0;
    final count = (pen.width / width).ceil() + 3;
    final ink = pen.dark ? const Color(0xFF131A53) : const Color(0xFF98B7F6);
    final light = pen.dark ? const Color(0xFF52D9FF) : const Color(0xFFE3F9FF);
    final blue = pen.dark ? const Color(0xFF395AD9) : const Color(0xFF497FE3);
    final base = horizon + (far ? 0 : 14) - pen.dy * (far ? .03 : .09);
    void face(Offset a, Offset b, Offset c, Color color) {
      pen.path
        ..reset()
        ..addPolygon([a, b, c], true);
      pen.canvas.drawPath(pen.path, pen.fill(color));
    }

    Offset peak(int i) {
      final k = i + (far ? .29 : -.23);
      final height =
          (far ? 182 : 134) *
          (.46 + .54 * math.cos(i * 7.9).abs()) *
          (k.abs() / 2.2).clamp(.24, 1.0);
      return Offset(x + width * k - drift, base - height);
    }

    for (var i = -count; i < count; i++) {
      final a = peak(i);
      final b = peak(i + 1);
      final u = Offset(a.dx - width * .12, base);
      final v = Offset(b.dx - width * .12, base);
      final joint = Offset(
        a.dx + width * (i.isEven ? .37 : .66),
        base - (base - math.max(a.dy, b.dy)) * .62,
      );
      face(a, b, joint, Color.lerp(blue, light, far ? .54 : .27)!);
      face(a, joint, u, i < 0 ? blue : ink);
      face(b, joint, v, i < 0 ? ink : blue);
      face(u, joint, v, Color.lerp(ink, blue, .39)!);
    }
  }

  @override
  void pending(SceneCanvas pen) {
    for (var i = 0; i < 3; i++) {
      pen.canvas
        ..save()
        ..translate(50, 18)
        ..rotate(_tau * pen.phase(i + 1, i * .32));
      final color = i == 1 ? pen.accent : pen.primary;
      pen.canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 33, height: 12),
        pen.stroke(color, 1.4),
      );
      pen.dot(16, 0, 2.4, color);
      pen.canvas.restore();
    }
    pen.dot(50, 18, 3.4, pen.primary);
  }
}

class AxiomInstrument extends StatelessWidget {
  const new({required this.available, required this.reduced, super.key});
  final Size available;
  final bool reduced;

  @override
  Widget build(BuildContext context) {
    final extent = math.max<double>(
      0,
      math.min<double>(462, available.shortestSide),
    );
    if (extent < 72) return const SizedBox.shrink();
    final timeline =
        reduced ||
            MediaQuery.disableAnimationsOf(context) ||
            !TickerMode.valuesOf(context).enabled
        ? null
        : context.dependOnInheritedWidgetOfExactType<SceneTimeline>();
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(extent),
        painter: AxiomPainter(Theme.of(context).colorScheme, timeline),
      ),
    );
  }
}

class AxiomPainter extends CustomPainter {
  new(this.scheme, this.timeline)
    : super(repaint: timeline?.signals == null ? null : timeline?.frame);
  final ColorScheme scheme;
  final SceneTimeline? timeline;
  final _model = AxiomRotor();
  final _brush = Paint();
  bool get _dark => scheme.brightness == Brightness.dark;

  @override
  void paint(Canvas canvas, Size size) {
    final signals = timeline?.signals;
    final phase = signals == null ? 0.0 : timeline!.frame.value / 1200;
    final look = signals == null
        ? Offset.zero
        : (signals.pointer.value - const Offset(.5, .5)) * 2;
    final unit = size.shortestSide / 3.46;
    final center = size.center(Offset.zero);
    canvas
      ..save()
      ..translate(center.dx, center.dy)
      ..scale(unit)
      ..save()
      ..translate(-look.dx * .21, .96 - look.dy * .06);
    _model.shelf(canvas, phase, look, dark: _dark);
    canvas
      ..restore()
      ..translate(
        look.dx * .27,
        -.425 + look.dy * .125 + math.sin(phase * _tau * 5) * .064,
      )
      ..drawCircle(
        Offset.zero,
        1.50,
        _brush
          ..shader = ui.Gradient.radial(Offset.zero, 1.50, [
            scheme.primary.withValues(alpha: .42),
            scheme.primary.withValues(alpha: 0),
          ]),
      );
    _model.paint(canvas, phase, look, dark: _dark);
    canvas.restore();
  }

  @override
  bool shouldRepaint(AxiomPainter oldDelegate) =>
      oldDelegate.scheme != scheme || oldDelegate.timeline != timeline;
}
