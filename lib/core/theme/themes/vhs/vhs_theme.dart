// Tape transport, timecode, analog noise and tracking bands.
import 'dart:math' as math;

import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData vhsTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) => sceneTheme(
  brightness,
  isCompact: isCompact,
  reduceEffects: reduceEffects,
  colors: brightness == Brightness.dark
      ? const SceneColors(
          surface: Color(0xFF1E1B28),
          ink: Color(0xFFFFF9EB),
          primary: Color(0xFFFF9694),
          accent: Color(0xFF65ECF1),
        )
      : const SceneColors(
          surface: Color(0xFFFAF6EF),
          ink: Color(0xFF231E30),
          primary: Color(0xFF9D182F),
          accent: Color(0xFF005B69),
        ),
  art: const _Vhs(),
  button: const RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(2)),
  ),
  radius: 2,
  lettering: GoogleFonts.firaCode().copyWith(letterSpacing: .6),
);

class _Vhs extends SceneArt {
  const new();
  // Seven-segment timecode avoids laying out text on every frame.
  static const _digits = [63, 6, 91, 79, 102, 109, 125, 7, 127, 111];
  void _counter(SceneCanvas p, double start, double y, Color color) {
    var x = start;
    final frame = (p.seconds * 20).floor();
    final digits = [
      frame ~/ 200,
      frame ~/ 20 % 10,
      frame % 20 ~/ 10,
      frame % 10,
    ];
    for (var i = 0; i < 4; i++) {
      final mask = _digits[digits[i]];
      if (mask & 1 != 0) p.rect(x, y, 12, 2, color);
      if (mask & 2 != 0) p.rect(x + 10, y, 2, 10, color);
      if (mask & 4 != 0) p.rect(x + 10, y + 10, 2, 10, color);
      if (mask & 8 != 0) p.rect(x, y + 18, 12, 2, color);
      if (mask & 16 != 0) p.rect(x, y + 10, 2, 10, color);
      if (mask & 32 != 0) p.rect(x, y, 2, 10, color);
      if (mask & 64 != 0) p.rect(x, y + 9, 12, 2, color);
      if (i == 1) {
        p
          ..rect(x + 16, y + 5, 2, 2, color)
          ..rect(x + 16, y + 13, 2, 2, color);
        x += 6;
      }
      x += 16;
    }
  }

  @override
  void landscape(SceneCanvas p) {
    final w = p.width;
    p.sky(
      p.colors.surface,
      p.dark ? const Color(0xFF49344B) : const Color(0xFFEECBBB),
    );
    final offset = 3 + p.dx * .006;
    for (var i = 0; i < 3; i++) {
      final c = [p.accent, p.primary, p.ink][i];
      _counter(p, w - 110 + offset.clamp(.8, 1.4) * (i - 1), 530, c);
      final x = 40 + offset * (i - 1);
      p.canvas.drawPath(
        p.path
          ..reset()
          ..moveTo(x, 72)
          ..lineTo(x + 29, 90)
          ..lineTo(x, 108)
          ..close(),
        p.fill(c),
      );
    }
    final scan = p.ink.withValues(alpha: .12);
    for (var i = 0; i < 600; i += 4) {
      p.rect(0, i.toDouble(), w, 1, scan);
    }
    final shift = (p.seconds * 8).floor();
    for (var i = 0; i < 460; i++) {
      final seed = (i * i * 157 + i * 31 + shift * 797) % 7919;
      p.rect(
        w * seed / 7919,
        ((seed * 97 + i) % 600).toDouble(),
        2 + i % 7,
        1,
        scan,
      );
    }
    final y = 640 * p.phase(4) - 40;
    p.rect(0, y, w, 22, scan);
    for (var i = 0; i < 50; i++) {
      final x = (i * 73 + shift * 47) % 101 * w / 101;
      p.rect(x, y + i * i % 29, w * .08, 1, i.isEven ? p.accent : p.primary);
    }
  }

  @override
  void pending(SceneCanvas p) {
    p
      ..rect(22, 6, 56, 2, p.ink)
      ..rect(22, 28, 56, 2, p.ink);
    for (final x in [22.0, 78.0]) {
      p.canvas.drawCircle(Offset(x, 18), 12, p.stroke(p.primary, 2));
      for (var i = 0; i < 3; i++) {
        final a = 2 * math.pi * p.phase(1, i / 3);
        p.dot(x + 6 * math.cos(a), 18 + 6 * math.sin(a), 2.5, p.accent);
      }
    }
    p.canvas.drawPath(
      p.path
        ..reset()
        ..moveTo(46, 11)
        ..lineTo(57, 18)
        ..lineTo(46, 25)
        ..close(),
      p.fill(p.primary),
    );
  }
}
