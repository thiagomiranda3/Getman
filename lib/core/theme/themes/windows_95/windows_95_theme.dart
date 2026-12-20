// Desktop teal, raised controls, blue title bars and a pixel hourglass.
import 'dart:math' as math;

import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData windows95Theme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) => sceneTheme(
  brightness,
  isCompact: isCompact,
  reduceEffects: reduceEffects,
  colors: brightness == Brightness.dark
      ? const SceneColors(
          surface: Color(0xFF303338),
          ink: Color(0xFFF8FAFF),
          primary: Color(0xFFB5CBFF),
          accent: Color(0xFF97F5EC),
        )
      : const SceneColors(
          surface: Color(0xFFDADADA),
          ink: Color(0xFF121212),
          primary: Color(0xFF000080),
          accent: Color(0xFF004949),
        ),
  art: const _Windows95(),
  button: const _RaisedEdge(),
  radius: 0,
  lettering: GoogleFonts.inter(),
  raised: true,
);

class _Windows95 extends SceneArt {
  const new();
  @override
  bool get animated => false;
  @override
  void landscape(SceneCanvas p) {
    final teal = p.dark ? const Color(0xFF003C41) : const Color(0xFF008582);
    p.rect(0, 0, p.width, 600, teal);
    // Offset rows of tiny desktop windows in a two-tone dither.
    final high = p.ink.withValues(alpha: .26);
    final low = p.colors.surface.withValues(alpha: .35);
    for (var row = 0; row < 8; row++) {
      for (var col = -1; col < p.width / 112; col++) {
        final x = 112.0 * col + row % 2 * 56;
        final y = 80.0 * row + 24;
        p
          ..rect(x, y, 28, 22, low)
          ..rect(x + 2, y + 2, 24, 6, high)
          ..rect(x + 21, y + 3, 4, 4, low)
          ..rect(x + 3, y + 22, 27, 2, high)
          ..rect(x + 28, y + 2, 2, 22, high);
      }
    }
  }

  @override
  void pending(SceneCanvas p) {
    final t = p.phase(1);
    p.canvas
      ..save()
      ..translate(50, 18)
      ..rotate(math.pi * ((t - .78) / .22).clamp(0, 1));
    final glass = p.path
      ..reset()
      ..moveTo(-10, -14)
      ..lineTo(10, -14)
      ..lineTo(10, -8)
      ..lineTo(-10, 8)
      ..lineTo(-10, 14)
      ..lineTo(10, 14)
      ..lineTo(10, 8)
      ..lineTo(-10, -8)
      ..close();
    p.canvas
      ..save()
      ..clipPath(glass);
    final sand = (t / .78).clamp(0.0, 1.0);
    p
      ..rect(-10, -11 + 11 * sand, 20, 11 * (1 - sand), p.primary)
      ..rect(-1, 0, 2, 14, p.primary)
      ..rect(-10, 14 - 11 * sand, 20, 11 * sand, p.primary);
    p.canvas
      ..restore()
      ..drawPath(glass, p.stroke(p.ink, 2));
    p
      ..rect(-13, -17, 26, 3, p.ink)
      ..rect(-13, 14, 26, 3, p.ink);
    p.canvas.restore();
  }
}

// Paired highlights and shadows give Material actions the same relief
// as the panels. Material supplies the foreground side via copyWith.
class _RaisedEdge extends RoundedRectangleBorder {
  const new({super.side});
  @override
  _RaisedEdge copyWith({
    BorderSide? side,
    BorderRadiusGeometry? borderRadius,
  }) => _RaisedEdge(side: side ?? this.side);
  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    const high = BorderSide(color: Color(0xCCFFFFFF), width: 2);
    const low = BorderSide(color: Color(0xAF000000), width: 2);
    const Border(
      top: high,
      left: high,
      bottom: low,
      right: low,
    ).paint(canvas, rect);
    super.paint(canvas, rect.deflate(2), textDirection: textDirection);
  }
}
