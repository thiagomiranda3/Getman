// Rainy window, desk, coffee and a cat in a room lit by local time.
import 'dart:math' as math;

import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData lofiTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) => sceneTheme(
  brightness,
  isCompact: isCompact,
  reduceEffects: reduceEffects,
  colors: brightness == Brightness.dark
      ? const SceneColors(
          surface: Color(0xFF2A202F),
          ink: Color(0xFFFFECDD),
          primary: Color(0xFFFFB37D),
          accent: Color(0xFFCCB4FF),
        )
      : const SceneColors(
          surface: Color(0xFFFFF6E4),
          ink: Color(0xFF43273A),
          primary: Color(0xFF8B3823),
          accent: Color(0xFF613E80),
        ),
  art: const _Lofi(),
  button: const RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(12)),
  ),
  radius: 10,
  lettering: GoogleFonts.fraunces(),
);

class _Lofi extends SceneArt {
  const new();
  static const _wood = Color(0xFF713E3B);
  static const _fur = Color(0xFFDD8054);
  static const _shade = Color(0xFF45263D);

  void _cat(SceneCanvas p, double x, double y) {
    final stretch = math.pow(math.max(0, p.wave(2, .8)), 14).toDouble();
    final breath = 2 * p.wave(15);
    p.canvas
      ..save()
      ..translate(x, y);
    p.oval(0, -22 - stretch * 15, 131, 60 + breath + stretch * 32, _fur);
    for (var i = 0; i < 3; i++) {
      p.oval(i * 19 - 10, -39 - stretch * 26, 8, 19, _wood);
    }
    p.oval(-57 - stretch * 24, 1, 59, 14, _fur);
    p.canvas.translate(-47 - 10 * stretch, -20 - 11 * stretch);
    p.canvas.drawPath(
      p.path
        ..reset()
        ..moveTo(-30, -7)
        ..lineTo(-29, -39)
        ..lineTo(-5, -20)
        ..lineTo(9, -20)
        ..lineTo(28, -40)
        ..lineTo(31, 1)
        ..close(),
      p.fill(_fur),
    );
    p.oval(0, 0, 66, 52, _fur);
    for (final side in [-1, 1]) {
      p
        ..oval(side * 14, -2, 10, 3 + stretch * 9, _shade)
        ..line(side * 16, 10, side * 42, 14, _shade, 1.6)
        ..line(side * 16, 6, side * 41, 3, _shade, 1.6);
    }
    p.dot(0, 5, 3, _shade);
    p.canvas.restore();
  }

  @override
  void landscape(SceneCanvas p) {
    final hour = DateTime.now().hour;
    final night = hour < 6 || hour >= 19;
    final sunset = hour >= 16 && hour < 19;
    final w = p.width;
    final mug = w * .26;
    final tint = night
        ? const Color(0xFF38376E)
        : sunset
        ? const Color(0xFFDD7772)
        : const Color(0xFF88C5E1);
    p
      ..sky(tint, night ? const Color(0xFF976D9D) : const Color(0xFFFFCF89))
      ..dot(w * .64, 162, 52, const Color(0xFFFFE6AA));
    if (p.dark) p.rect(0, 0, w, 600, const Color(0x66352353));
    for (var i = 0; i < w / 66 + 1; i++) {
      final x = i * 66 + p.dx * .025;
      final y = 250.0 + i * i * 41 % 128;
      p.rect(x, y, 64, 510 - y, const Color(0x88583F65));
      for (var k = 0; k < 12; k++) {
        if ((i * 37 + k * 7) % 5 < 2) {
          p.rect(
            x + 8 + k % 3 * 18,
            y + 12 + k ~/ 3 * 25,
            10,
            15,
            const Color(0xCCFFCA83),
          );
        }
      }
    }
    for (var i = 0; i < 130; i++) {
      final y =
          p.phase(13 + i % 10, (i * i * 337 + 53 * i) % 997 / 997) * 562 - 50;
      final x = (w * (i * 53 % 131) / 131 - y * .07) % w;
      p.line(x, y, x - 2, y + 16 + i % 17, const Color(0x77E6E3FF), 1.8);
    }
    for (var i = 0; i < 5; i++) {
      p.rect(w * i / 4 - 8, 0, 16, 520, _wood);
    }
    p
      ..rect(0, 195, w, 13, _wood)
      ..rect(0, 501, w, 99, _wood)
      ..rect(0, 504, w, 49, const Color(0xFFAB6260));
    final lamp = w * .86;
    p
      ..line(lamp, 506, lamp, 350, _shade, 10)
      ..oval(lamp, 505, 103, 15, _shade);
    if (night || sunset) p.glow(lamp, 378, 181, const Color(0xFFFFCE70));
    p.canvas.drawPath(
      p.path
        ..reset()
        ..moveTo(lamp - 37, 286)
        ..lineTo(lamp + 37, 286)
        ..lineTo(lamp + 75, 370)
        ..lineTo(lamp - 75, 370)
        ..close(),
      p.fill(night ? const Color(0xFFFFBD68) : const Color(0xFFB55258)),
    );
    _cat(p, w * .58, 513);
    p.canvas.drawCircle(
      Offset(mug + 25, 485),
      15,
      p.stroke(const Color(0xFFFFDFA5), 6),
    );
    p
      ..rect(mug - 24, 462, 48, 50, const Color(0xFFFFDFA5))
      ..oval(mug, 462, 48, 11, _shade);
    for (var i = 0; i < 3; i++) {
      final t = p.phase(20, i / 3);
      p.oval(
        mug + 7 * p.wave(20, i / 3),
        450 - 62 * t,
        7 + 11 * t,
        24,
        const Color(0xFFFFF8E7).withValues(alpha: .67 * (1 - t)),
      );
    }
  }

  @override
  void pending(SceneCanvas p) {
    p.canvas.drawCircle(const Offset(63, 23), 7, p.stroke(p.primary, 3));
    p
      ..rect(37, 15, 25, 17, p.primary)
      ..rect(31, 33, 41, 2, p.ink);
    for (var i = 0; i < 3; i++) {
      final x = 43 + i * 6.0;
      p.line(
        x,
        12,
        x + 3 * p.wave(2, i * .2),
        5 + 3 * p.wave(1, i * .2),
        p.accent,
        2,
      );
    }
  }
}
