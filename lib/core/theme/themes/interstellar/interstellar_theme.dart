// Lensed star field and rotating accretion disk.
import 'dart:math' as math;

import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData interstellarTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) => sceneTheme(
  brightness,
  isCompact: isCompact,
  reduceEffects: reduceEffects,
  colors: brightness == Brightness.dark
      ? const SceneColors(
          surface: Color(0xFF0B1425),
          ink: Color(0xFFEBF6FF),
          primary: Color(0xFFFFC68F),
          accent: Color(0xFF9DD4FF),
        )
      : const SceneColors(
          surface: Color(0xFFF6FAFF),
          ink: Color(0xFF172135),
          primary: Color(0xFF864005),
          accent: Color(0xFF284E87),
        ),
  art: const _Interstellar(),
  button: const StadiumBorder(),
  radius: 8,
  lettering: GoogleFonts.inter().copyWith(letterSpacing: 1.1),
);

class _Interstellar extends SceneArt {
  const new();
  @override
  String get shaderAsset => 'assets/interstellar.frag';

  @override
  void landscape(SceneCanvas p) {
    final x = p.center + p.dx * .08;
    final y = 304 + p.dy * .05;
    final shader = p.shader;
    if (shader != null) {
      shader
        ..setFloat(0, x)
        ..setFloat(1, y)
        ..setFloat(2, p.pointer.dx)
        ..setFloat(3, p.pointer.dy)
        ..setFloat(4, p.phase(10) * 2 * math.pi)
        ..setFloat(5, p.dark ? 1 : 0);
      p.canvas.drawRect(
        Rect.fromLTWH(0, 0, p.width, 600),
        p.fill(p.ink)..shader = shader,
      );
    } else {
      p.sky(
        p.colors.surface,
        p.dark ? const Color(0xFF152747) : const Color(0xFF99B5E5),
      );
      for (var i = 0; i < 320; i++) {
        final delta = Offset(
          i * 613 % 997 / 997 * p.width - x,
          i * i * 37 % 601 - y,
        );
        final lens =
            1 + 16000 / (delta.distanceSquared + 5000 + p.pointer.distance * 6);
        p.dot(
          x + delta.dx * lens,
          y + delta.dy * lens,
          1 + .5 * p.wave(7, i * .13),
          p.ink,
        );
      }
    }
    final fire = p.dark ? const Color(0xFFFFAC5C) : const Color(0xFFC55A19);
    const hot = Color(0xFFFFEDBE);
    p.glow(x, y, 238, fire.withValues(alpha: .76));
    p.canvas
      ..save()
      ..translate(x, y)
      ..rotate(-.19);
    p.dot(0, 0, 97, const Color(0xFF03040B));
    for (var i = 0; i < 12; i++) {
      p.canvas.drawCircle(
        Offset.zero,
        98 + i * 1.7,
        p.stroke(
          Color.lerp(hot, fire, i / 12)!.withValues(alpha: 1 - i / 13),
          1.8,
        ),
      );
    }
    for (var i = 0; i < 52; i++) {
      final r = 116 + i * 5.8;
      final track = Rect.fromCenter(
        center: Offset.zero,
        width: r * 2,
        height: 26 + i * .95,
      );
      final color = i % 4 == 0 ? hot : fire;
      p.canvas
        ..drawOval(track, p.stroke(color.withValues(alpha: .28), 2))
        ..drawArc(
          track,
          2 * math.pi * p.phase(8 - i ~/ 8, i * .618),
          1.4,
          false,
          p.stroke(color, 2.2),
        );
    }
    p.line(-400, 0, 400, 0, hot, 3);
    p.canvas.restore();
  }

  @override
  void pending(SceneCanvas p) {
    const orbit = Rect.fromLTWH(12, 9, 76, 18);
    final a = p.phase(1) * 2 * math.pi;
    p.canvas
      ..drawOval(orbit, p.stroke(p.accent, 1.5))
      ..drawCircle(const Offset(50, 18), 13, p.stroke(p.primary, 2));
    p.dot(50 + 38 * math.cos(a), 18 + 9 * math.sin(a), 4, p.primary);
  }
}
