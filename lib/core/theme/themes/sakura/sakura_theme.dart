// Ink branches on rice paper and petals carried by the pointer.
import 'dart:math' as math;

import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData sakuraTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) => sceneTheme(
  brightness,
  isCompact: isCompact,
  reduceEffects: reduceEffects,
  colors: brightness == Brightness.dark
      ? const SceneColors(
          surface: Color(0xFF2D202D),
          ink: Color(0xFFFFE9E9),
          primary: Color(0xFFFFACCA),
          accent: Color(0xFF8EE4CA),
        )
      : const SceneColors(
          surface: Color(0xFFFFF9F3),
          ink: Color(0xFF482537),
          primary: Color(0xFF92234E),
          accent: Color(0xFF226056),
        ),
  art: const _Sakura(),
  button: const RoundedRectangleBorder(
    borderRadius: BorderRadius.only(
      topLeft: Radius.circular(18),
      bottomRight: Radius.circular(18),
      topRight: Radius.circular(5),
      bottomLeft: Radius.circular(5),
    ),
  ),
  radius: 12,
  lettering: GoogleFonts.spectral(),
);

class _Sakura extends SceneArt {
  const new();
  static final _petal = Path()
    ..moveTo(0, 0)
    ..cubicTo(-13, -8, -7, -19, -2, -20)
    ..lineTo(0, -17)
    ..lineTo(2, -20)
    ..cubicTo(9, -19, 11, -6, 0, 0);
  void _flower(
    SceneCanvas p,
    double x,
    double y,
    double scale,
    double rotation,
  ) {
    p.canvas
      ..save()
      ..translate(x, y)
      ..scale(scale)
      ..rotate(rotation);
    for (var i = 0; i < 5; i++) {
      p.canvas.drawPath(
        _petal,
        p.fill(i.isEven ? const Color(0xFFF881A6) : const Color(0xFFFFBACC)),
      );
      p.line(0, 0, 0, -9, const Color(0xFFC71257));
      p.canvas.rotate(math.pi * .4);
    }
    p.dot(0, 0, 3, const Color(0xFFFFCF68));
    p.canvas.restore();
  }

  @override
  void landscape(SceneCanvas p) {
    p.sky(
      p.colors.surface,
      p.dark ? const Color(0xFF743454) : const Color(0xFFFFD4DC),
    );
    final ink = p.dark ? const Color(0xFF190F22) : const Color(0xFF503039);
    p.dot(p.width * .65, 213, 105, const Color(0x77E2606F));
    final grain = ink.withValues(alpha: .12);
    for (var i = 0; i < 230; i++) {
      final x = (i * 763 % 991) / 991 * p.width;
      final y = (i * i * 37 % 600).toDouble();
      p.line(x, y, x + 6, y - 2, grain);
    }
    for (final side in [false, true]) {
      p.canvas.save();
      if (side) {
        p.canvas
          ..translate(p.width, 600)
          ..rotate(math.pi);
      }
      p.canvas
        ..translate(0, side ? 42 : 0)
        ..scale(math.min(1.2, p.width / 760));
      p.canvas.drawPath(
        p.path
          ..reset()
          ..moveTo(-30, 283)
          ..quadraticBezierTo(55, 153, 157, 155)
          ..quadraticBezierTo(278, 163, 439, 65)
          ..quadraticBezierTo(305, 159, 159, 171)
          ..quadraticBezierTo(39, 195, -10, 340)
          ..close(),
        p.fill(ink),
      );
      for (var i = 0; i < 8; i++) {
        final x = 57 + i * 42.0;
        final y =
            163 +
            math.max(0, 110 - x) * .67 -
            math.pow(math.max(0, x - 172), 2) * .0012;
        final end = y + (i.isEven ? -1 : 1) * (63 + 13 * math.sin(i * 5));
        p
          ..line(x, y, x + 39, end, ink, 5)
          ..line(x + 39, end, x + 94, end - 11, ink, 2);
        for (var k = 0; k < 5; k++) {
          _flower(
            p,
            x + 40 + k * 13,
            end + math.sin(k * 4 + i) * 15,
            .62 + .4 * (k % 2),
            i + k * .2,
          );
        }
      }
      p.canvas.restore();
    }
    for (var i = 0; i < 52; i++) {
      final y = p.phase(3 + i % 4, i * .618) * 660 - 30;
      final x =
          p.width * ((i * 41) % 53) / 53 + 42 * p.wave(5 + i % 3, i * .12);
      final delta = Offset(x, y) - p.pointer;
      final drift = delta * math.exp(-delta.distanceSquared / 13500);
      p.canvas
        ..save()
        ..translate(x + drift.dx, y + drift.dy)
        ..rotate(i + p.wave(7, i * .14) * 2)
        ..scale(.56 + .32 * p.wave(12, i * .34), .45 + i % 3 * .17)
        ..drawPath(
          _petal,
          p.fill(i.isEven ? const Color(0xFFFF98B9) : const Color(0xFFDC4774)),
        )
        ..restore();
    }
  }

  @override
  void pending(SceneCanvas p) {
    for (var i = -1; i <= 1; i++) {
      _flower(
        p,
        50 + i * 25,
        18 + 4 * p.wave(1, i * .22),
        i == 0 ? .72 : .46,
        p.phase(1) * math.pi * 2,
      );
    }
  }
}
