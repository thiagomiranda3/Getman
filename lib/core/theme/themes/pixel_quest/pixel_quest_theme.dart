// Pixel landscape, wandering sprites and a day and night cycle.
import 'dart:math' as math;

import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData pixelQuestTheme(
  Brightness brightness, {
  bool isCompact = false,
  bool reduceEffects = false,
}) => sceneTheme(
  brightness,
  isCompact: isCompact,
  reduceEffects: reduceEffects,
  colors: brightness == Brightness.dark
      ? const SceneColors(
          surface: Color(0xFF191B39),
          ink: Color(0xFFFFF4D8),
          primary: Color(0xFFFFCD64),
          accent: Color(0xFF62FFCE),
        )
      : const SceneColors(
          surface: Color(0xFFFFFAE9),
          ink: Color(0xFF231E43),
          primary: Color(0xFF59219E),
          accent: Color(0xFF005A64),
        ),
  art: const _PixelQuest(),
  button: const BeveledRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(4)),
  ),
  radius: 0,
  // QuestGrid lacks Latin accents. Use the bundled monospace face for
  // these characters so labels keep a steady width on every platform.
  lettering: TextStyle(
    fontFamily: 'QuestGrid',
    fontFamilyFallback: [GoogleFonts.jetBrainsMono().fontFamily!],
  ),
);

class _PixelQuest extends SceneArt {
  const new();
  static const _sprite = [
    '   aaa  ',
    '  aaaaa ',
    ' aaaaaaa',
    '  bbcb  ',
    ' abbbb  ',
    '  ddad  ',
    ' bdaddb ',
    '  aaaa  ',
  ];

  void _hero(SceneCanvas p, double x, double y, double unit, bool step) {
    const inks = [
      Color(0xFFD84B54),
      Color(0xFFFFD683),
      Color(0xFF17162C),
      Color(0xFF373379),
    ];
    for (var row = 0; row < _sprite.length; row++) {
      for (var col = 0; col < 8; col++) {
        final pixel = _sprite[row].codeUnitAt(col) - 97;
        if (pixel >= 0) {
          p.rect(x + col * unit, y + row * unit, unit, unit, inks[pixel]);
        }
      }
    }
    p
      ..rect(x + unit * (step ? 1 : 2), y + 8 * unit, unit * 2, unit, inks.last)
      ..rect(
        x + unit * (step ? 5 : 4),
        y + 8 * unit,
        unit * 2,
        unit,
        inks.last,
      );
  }

  @override
  void landscape(SceneCanvas p) {
    final w = p.width;
    final day = .5 + .5 * p.wave(1, p.dark ? .75 : .25);
    final sky = Color.lerp(
      const Color(0xFF272059),
      const Color(0xFF49C6FF),
      day,
    )!;
    final cloud = Color.lerp(
      const Color(0xFF775DBC),
      const Color(0xFFFFF6CF),
      day,
    )!;
    p.sky(
      sky,
      Color.lerp(const Color(0xFFAC64BE), const Color(0xFFFFE98C), day)!,
    );
    final star = cloud.withValues(alpha: 1 - day);
    for (var i = 0; i < 58; i++) {
      p.rect(w * (i * 31 % 59) / 59, (i * i * 19 % 282).toDouble(), 4, 4, star);
    }
    final sun = w * .66 + p.dx * .1;
    p
      ..rect(sun, 122, 60, 84, const Color(0xFFFFDB60))
      ..rect(sun - 12, 134, 84, 60, const Color(0xFFFFDB60))
      ..rect(sun - 14, 114, 59, 60, sky.withValues(alpha: 1 - day));
    for (var i = 0; i < 9; i++) {
      final x =
          (p.phase(1 + i % 2, i * .38) * (w + 180) / 6).floor() * 6.0 - 150;
      final y = 64.0 + i * 79 % 221;
      p
        ..rect(x, y, 132, 18, cloud)
        ..rect(x + 24, y - 18, 84, 18, cloud)
        ..rect(x + 42, y - 30, 36, 12, cloud);
    }
    for (var layer = 0; layer < 3; layer++) {
      final color = const [
        Color(0xFF8274C7),
        Color(0xFF36748E),
        Color(0xFF165751),
      ][layer];
      for (var i = 0; i < w / 12; i++) {
        final col = i + p.dx * .002 * (layer + 1);
        final y =
            (28 +
                    layer * 5 +
                    math.sin(col * .18 + layer) * 4 +
                    math.sin(col * .45) * 2)
                .floor() *
            12.0;
        p.rect(i * 12, y, 12.1, 600 - y, color);
      }
    }
    p.rect(0, 510, w, 90, const Color(0xFF4A274E));
    for (var i = 0; i < w / 24; i++) {
      p
        ..rect(24.0 * i, 510, 24, 12, const Color(0xFFABEE58))
        ..rect(24.0 * i, 522, 12, i.isEven ? 18 : 8, const Color(0xFF429F50))
        ..rect(24.0 * i, 555 + i % 3 * 12, 10, 7, const Color(0xFF9A5462));
    }
    for (var i = 0; i < 3; i++) {
      final x =
          (p.phase(3 + i, .34 + i * .31) * (w + 60) / 4).floor() * 4.0 - 48;
      _hero(
        p,
        x,
        474 - 36 * math.max(0, p.wave(18, i * .23)),
        4,
        p.phase(240) < .5,
      );
    }
  }

  @override
  void pending(SceneCanvas p) {
    _hero(p, 36, 7 - 6 * p.wave(2).abs(), 3, p.phase(6) < .5);
    for (var i = 0; i < 5; i++) {
      p.rect(90 * p.phase(1, i * .2), 34, 10, 2, p.primary);
    }
  }
}
