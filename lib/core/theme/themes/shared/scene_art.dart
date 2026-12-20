// Canvas primitives for the illustrated themes. Each painter owns its brush.
// Background coordinates are 600 units high, activity icons use a 100×36 box.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:getman/core/ui/material.dart';

abstract class SceneArt {
  const new();
  bool get animated => true;
  String? get shaderAsset => null;
  void landscape(SceneCanvas pen);
  void pending(SceneCanvas pen);
}

class SceneCanvas {
  new(this.colors);

  final ColorScheme colors;
  final brush = Paint();
  final path = Path();
  late Canvas canvas;
  late double width;
  late double seconds;
  Offset pointer = Offset.zero;
  ui.FragmentShader? shader;
  bool get dark => colors.brightness == Brightness.dark;
  Color get primary => colors.primary;
  Color get accent => colors.secondary;
  Color get ink => colors.onSurface;
  double get center => width / 2;
  double get dx => pointer.dx - center;
  double get dy => pointer.dy - 300;

  // Whole cycles per minute keep every layer continuous at the clock wrap.
  double phase(int cycles, [double offset = 0]) =>
      (seconds * cycles / 60 + offset) % 1;
  double wave(int cycles, [double offset = 0]) =>
      math.sin(phase(cycles, offset) * 2 * math.pi);

  Paint fill(Color color) => brush
    ..shader = null
    ..style = PaintingStyle.fill
    ..color = color;
  Paint stroke(Color color, double weight) => fill(color)
    ..style = PaintingStyle.stroke
    ..strokeWidth = weight;
  void rect(double x, double y, double w, double h, Color color) =>
      canvas.drawRect(Rect.fromLTWH(x, y, w, h), fill(color));
  void line(
    double x,
    double y,
    double u,
    double v,
    Color color, [
    double weight = 1,
  ]) => canvas.drawLine(Offset(x, y), Offset(u, v), stroke(color, weight));
  void dot(double x, double y, double radius, Color color) =>
      canvas.drawCircle(Offset(x, y), radius, fill(color));
  void oval(double x, double y, double w, double h, Color color) =>
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, y), width: w, height: h),
        fill(color),
      );
  void sky(Color top, Color bottom) => canvas.drawRect(
    Rect.fromLTWH(0, 0, width, 600),
    fill(top)
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(0, 600), [
        top,
        bottom,
      ]),
  );
  void glow(double x, double y, double radius, Color color) {
    final origin = Offset(x, y);
    canvas.drawCircle(
      origin,
      radius,
      fill(color)
        ..shader = ui.Gradient.radial(origin, radius, [
          color,
          color.withValues(alpha: 0),
        ]),
    );
  }
}
