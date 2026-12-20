// Phosphor scope with CRT sweep, scanlines and a battery readout.
import 'dart:math' as math;

import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData pipBoyTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) => sceneTheme(
  brightness,
  isCompact: isCompact,
  reduceEffects: reduceEffects,
  colors: brightness == Brightness.dark
      ? const SceneColors(
          surface: Color(0xFF0F2015),
          ink: Color(0xFFD9FFD6),
          primary: Color(0xFF8CFF85),
          accent: Color(0xFFEAF38B),
        )
      : const SceneColors(
          surface: Color(0xFFFFF3CE),
          ink: Color(0xFF392608),
          primary: Color(0xFF6C3C00),
          accent: Color(0xFF654E02),
        ),
  art: const _PipBoy(),
  button: const RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(4)),
    side: BorderSide(width: 2, color: Color(0x88667D45)),
  ),
  radius: 4,
  lettering: GoogleFonts.ibmPlexMono(),
);

class _PipBoy extends SceneArt {
  const new();
  @override
  void landscape(SceneCanvas p) {
    final w = p.width;
    final x = p.center + p.dx * .05;
    final y = 315 + p.dy * .05;
    final ink = p.primary;
    p
      ..rect(0, 0, w, 600, p.colors.surface)
      ..glow(x, y, 385, ink.withValues(alpha: .22));
    final center = Offset(x, y);
    for (var i = 1; i <= 5; i++) {
      p.canvas.drawCircle(
        center,
        i * 43.0,
        p.stroke(ink.withValues(alpha: .5), 1.5),
      );
    }
    for (var i = 0; i < 72; i++) {
      final a = i * math.pi / 36;
      final d = i % 6 == 0 ? 198.0 : 211.0;
      p.line(
        x + d * math.cos(a),
        y + d * math.sin(a),
        x + 222 * math.cos(a),
        y + 222 * math.sin(a),
        ink,
        2,
      );
    }
    p
      ..line(0, y, w, y, ink)
      ..line(x, 0, x, 600, ink);
    final beam = 2 * math.pi * p.phase(9);
    for (var i = 0; i < 25; i++) {
      p.canvas.drawArc(
        Rect.fromCircle(center: center, radius: 215),
        beam - i * .033,
        .035,
        true,
        p.fill(ink.withValues(alpha: .65 - i * .026)),
      );
    }
    for (var i = 0; i < 15; i++) {
      final a = i * 2.4;
      final r = 48.0 + (i * 41) % 148;
      p.dot(
        x + r * math.cos(a),
        y + r * math.sin(a),
        4,
        ink.withValues(alpha: 1 - (p.phase(9) - a / (math.pi * 2)) % 1),
      );
    }
    final scan = ink.withValues(alpha: .2);
    for (var i = 0; i < 600; i += 4) {
      p.rect(0, i.toDouble(), w, 1, scan);
    }
    p.rect(0, p.phase(5) * 625 - 25, w, 20, ink.withValues(alpha: .1));
  }

  @override
  void pending(SceneCanvas p) {
    p.canvas.drawRect(
      const Rect.fromLTWH(10, 7, 76, 22),
      p.stroke(p.primary, 2),
    );
    p.rect(86, 14, 5, 8, p.primary);
    for (var i = 0; i < 8; i++) {
      p.rect(
        14 + i * 9,
        11,
        6,
        14,
        i <= p.phase(1) * 8 ? p.primary : p.primary.withValues(alpha: .15),
      );
    }
  }
}
