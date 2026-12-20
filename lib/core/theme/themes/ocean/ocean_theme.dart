// Sunlight shafts, ripples and drifting bubbles above the ocean floor.
import 'dart:math' as math;

import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData oceanTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) => sceneTheme(
  brightness,
  isCompact: isCompact,
  reduceEffects: reduceEffects,
  colors: brightness == Brightness.dark
      ? const SceneColors(
          surface: Color(0xFF052840),
          ink: Color(0xFFE0FDFF),
          primary: Color(0xFF62F9D7),
          accent: Color(0xFF89DFFF),
        )
      : const SceneColors(
          surface: Color(0xFFEBFCFF),
          ink: Color(0xFF033452),
          primary: Color(0xFF005C69),
          accent: Color(0xFF104E95),
        ),
  art: const _Ocean(),
  button: const StadiumBorder(),
  radius: 18,
  lettering: GoogleFonts.lexend(),
);

class _Ocean extends SceneArt {
  const new();
  @override
  void landscape(SceneCanvas p) {
    final w = p.width;
    p.sky(
      p.dark ? const Color(0xFF18C0BE) : const Color(0xFFBBFFF6),
      p.dark ? const Color(0xFF00123B) : const Color(0xFF007CBA),
    );
    final sun = p.center + p.dx * .2;
    p.glow(sun, 40, 300, const Color(0xB4E7FFF2));
    for (var i = -6; i <= 6; i++) {
      final x = sun + i * w * .09 + 20 * p.wave(4, i * .26);
      p.canvas.drawPath(
        p.path
          ..reset()
          ..moveTo(x, 0)
          ..lineTo(x + 32, 0)
          ..lineTo(x - 145, 600)
          ..lineTo(x - 260, 600)
          ..close(),
        p.fill(const Color(0x29ECFFFF)),
      );
    }
    for (var i = 0; i < 12; i++) {
      final y = 30 + i * 9.0;
      final path = p.path
        ..reset()
        ..moveTo(-80, y);
      for (var x = -80.0; x < w; x += 80) {
        final amplitude = 18 * p.wave(5, x * .001 + i * .1);
        path.cubicTo(x + 20, y + amplitude, x + 60, y - amplitude, x + 80, y);
      }
      p.canvas.drawPath(path, p.stroke(const Color(0x85C1FFFF), 1.7));
    }
    for (var layer = 0; layer < 3; layer++) {
      final path = p.path
        ..reset()
        ..moveTo(0, 600);
      for (var x = 0.0; x < w + 10; x += 10) {
        path.lineTo(
          x,
          453 +
              layer * 41 +
              35 * math.sin(x * .012 + layer) +
              10 * p.wave(3, x * .003),
        );
      }
      path
        ..lineTo(w, 600)
        ..close();
      p.canvas.drawPath(path, p.fill(const Color(0x66002E65)));
    }
    for (var i = 0; i < 55; i++) {
      final x = w * (i * 41 % 57) / 57 + 14 * p.wave(7, i * .07);
      final y = 630 - 660 * p.phase(3 + i % 5, i * .618);
      final r = 2.0 + i * i % 13;
      p.canvas.drawCircle(
        Offset(x, y),
        r,
        p.stroke(const Color(0x99C8FFFF), 1.4),
      );
      p.dot(x - r * .4, y - r * .4, r * .18, const Color(0xEEEBFFFF));
    }
  }

  @override
  void pending(SceneCanvas p) {
    for (var i = 0; i < 7; i++) {
      final r = 4 + 2 * p.wave(1, i * .15);
      p.canvas.drawCircle(
        Offset(14 + i * 12, 18 + 7 * p.wave(1, i * .15)),
        r,
        p.stroke(i.isEven ? p.primary : p.accent, 2),
      );
    }
  }
}
