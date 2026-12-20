// Striped sunset, wireframe mountain ridges and scrolling perspective grid.
import 'dart:math' as math;

import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData outrunTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) => sceneTheme(
  brightness,
  isCompact: isCompact,
  reduceEffects: reduceEffects,
  colors: brightness == Brightness.dark
      ? const SceneColors(
          surface: Color(0xFF21143B),
          ink: Color(0xFFFFF2FF),
          primary: Color(0xFFFF80CC),
          accent: Color(0xFF55EDFF),
        )
      : const SceneColors(
          surface: Color(0xFFFFF4FA),
          ink: Color(0xFF331644),
          primary: Color(0xFF9C145F),
          accent: Color(0xFF1751A4),
        ),
  art: const _Outrun(),
  button: const BeveledRectangleBorder(
    borderRadius: BorderRadius.only(
      topLeft: Radius.circular(10),
      bottomRight: Radius.circular(10),
    ),
  ),
  radius: 3,
  lettering: GoogleFonts.lexend().copyWith(
    fontStyle: FontStyle.italic,
    letterSpacing: .8,
  ),
  luminous: true,
);

class _Outrun extends SceneArt {
  const new();
  @override
  void landscape(SceneCanvas p) {
    final w = p.width;
    final horizon = 368 + p.dy * .04;
    final x = p.center + p.dx * .09;
    final pink = p.dark ? const Color(0xFFFF3DA8) : const Color(0xFFED5684);
    final cyan = p.dark ? const Color(0xFF44EBFF) : const Color(0xFF405CD2);
    p.sky(
      p.dark ? const Color(0xFF180939) : const Color(0xFF86D1FF),
      p.dark ? const Color(0xFFCE349B) : const Color(0xFFFFD2B3),
    );
    final star = p.ink.withValues(alpha: .64);
    for (var i = 0; i < 105; i++) {
      p.dot(
        (i * i * 173 % 997) / 997 * w,
        (i * 71 % 325).toDouble(),
        1 + .55 * p.wave(8, i * .19),
        star,
      );
    }
    final sunY = horizon - 91;
    p.glow(x, sunY, 210, const Color(0xAAFF9543));
    p.canvas
      ..save()
      ..clipPath(
        p.path
          ..reset()
          ..addOval(Rect.fromCircle(center: Offset(x, sunY), radius: 122)),
      );
    for (var i = 0; i < 16; i++) {
      p.rect(
        x - 123,
        sunY - 122 + i * 16,
        246,
        16 - math.max(0, i - 5) * .95,
        Color.lerp(const Color(0xFFFFEC81), pink, i / 15)!,
      );
    }
    p.canvas.restore();
    p.rect(
      0,
      horizon,
      w,
      600 - horizon,
      p.dark ? const Color(0xFF190D37) : const Color(0xFFBDA5F8),
    );
    for (final side in [-1, 1]) {
      final n = (w / 64).ceil();
      final ridge = p.dark ? const Color(0xFF36165A) : const Color(0xFFCB93DF);
      double peak(int i) =>
          horizon -
          (1 - math.exp(-i * .24)) *
              (93 + math.sin(i * 3.7 + side) * 46 + math.sin(i * 1.4) * 38);
      for (var i = 0; i < n; i++) {
        final a = x + side * 32 * i;
        final b = a + side * 32;
        final y = peak(i);
        final z = peak(i + 1);
        p.canvas.drawPath(
          p.path
            ..reset()
            ..moveTo(a, horizon)
            ..lineTo(a, y)
            ..lineTo(b, z)
            ..lineTo(b, horizon)
            ..close(),
          p.fill(ridge),
        );
        p.line(a, y, b, z, pink, 2);
        for (var j = 1; j < 5; j++) {
          p.line(
            a,
            y + (horizon - y) * j / 5,
            b,
            z + (horizon - z) * j / 5,
            pink,
          );
        }
        p
          ..line(a, y, b, horizon, cyan)
          ..line(a, y, a, horizon, pink);
      }
    }
    for (var i = -20; i <= 20; i++) {
      p.line(x + i * w / 54, horizon, x + i * w / 8, 600, cyan, 1.5);
    }
    for (var i = 0; i < 13; i++) {
      final d = (i + p.phase(30)) / 13;
      final y = horizon + d * d * (600 - horizon);
      p.line(0, y, w, y, pink, 1 + d * 2);
    }
  }

  @override
  void pending(SceneCanvas p) {
    for (var i = 0; i < 13; i++) {
      final h = 4 + 22 * (.5 + .5 * p.wave(3 + i % 3, i * .21));
      p
        ..rect(6 + i * 7, 31 - h, 5, h, i.isEven ? p.primary : p.accent)
        ..rect(6 + i * 7, 27 - h, 5, 2, p.ink);
    }
  }
}
