// Copper PCB traces with traveling pulses, solder pads and chips.
import 'dart:math' as math;

import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData circuitBoardTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) => sceneTheme(
  brightness,
  isCompact: isCompact,
  reduceEffects: reduceEffects,
  colors: brightness == Brightness.dark
      ? const SceneColors(
          surface: Color(0xFF062929),
          ink: Color(0xFFE2FFF1),
          primary: Color(0xFFFFBD82),
          accent: Color(0xFF6CFFCC),
        )
      : const SceneColors(
          surface: Color(0xFFEEFBF3),
          ink: Color(0xFF092D2A),
          primary: Color(0xFF873900),
          accent: Color(0xFF005D4A),
        ),
  art: const _CircuitBoard(),
  button: const BeveledRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(7)),
  ),
  radius: 1,
  lettering: GoogleFonts.jetBrainsMono(),
);

class _CircuitBoard extends SceneArt {
  const new();
  @override
  void landscape(SceneCanvas p) {
    final copper = p.dark ? const Color(0xFFCA8550) : const Color(0xFF9F511A);
    p.rect(
      0,
      0,
      p.width,
      600,
      p.dark ? const Color(0xFF00372E) : const Color(0xFF9ADCC4),
    );
    for (var i = 0; i < 4; i++) {
      final x = p.width * (i + .5) / 4;
      final y = i.isEven ? 196.0 : 397.0;
      p.canvas
        ..save()
        ..translate(x, y);
      for (var k = 0; k < 4; k++) {
        p.canvas.rotate(math.pi / 2);
        for (var j = -3; j <= 3; j++) {
          final lane = j * 12.0;
          final bend = 65 + 7 * (j + 3.0);
          final end = bend + 63 + 8 * ((j + 4 * i + k) % 5);
          final pad = lane + 47;
          p
            ..line(lane, 43, lane, bend, copper, 2)
            ..line(lane, bend, pad, bend + 47, copper, 2)
            ..line(pad, bend + 47, pad, end, copper, 2)
            ..dot(pad, end, 5, copper)
            ..dot(pad, end, 2, p.colors.surface)
            ..rect(lane - 3, 39, 6, 16, p.ink);
          if ((j + k) % 3 == 0) {
            final t = 45 + (end - 45) * p.phase(12 + i, j * .137 + k * .37);
            p.dot(lane + (t - bend).clamp(0, 47), t, 4, p.accent);
          }
        }
      }
      p
        ..rect(-45, -45, 90, 90, const Color(0xFF142626))
        ..rect(-36, -36, 72, 72, const Color(0xFF244040))
        ..dot(-28, -28, 4, copper);
      for (var j = 0; j < 4; j++) {
        p.rect(-18, -12 + j * 8, 36.0 - j * 5, 3, copper);
      }
      p.canvas.restore();
    }
    p.glow(p.pointer.dx, p.pointer.dy, 130, p.accent.withValues(alpha: .24));
  }

  @override
  void pending(SceneCanvas p) {
    for (var i = 0; i < 3; i++) {
      final y = 8.0 + i * 6;
      p
        ..line(4, y, 40, y, p.primary, 2)
        ..line(40, y, 50, y + 10, p.primary, 2)
        ..line(50, y + 10, 96, y + 10, p.primary, 2);
      final x = 4 + 92 * p.phase(1, i / 3);
      p.dot(x, y + (x - 40).clamp(0, 10), 3, p.accent);
    }
  }
}
