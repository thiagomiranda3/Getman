// Enabled controls must be distinguishable against their painted surfaces,
// even when a theme uses a bright signature color for raised actions.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/cupertino.dart';
import 'package:getman/core/ui/material.dart';

double _contrast(Color foreground, Color background) {
  final f = Color.alphaBlend(foreground, background).computeLuminance() + .05;
  final b = background.computeLuminance() + .05;
  return max(f, b) / min(f, b);
}

// The component slot can use a hand-drawn switch or Cupertino instead of
// Material. Compare the actual thumb against the composited track.
double _toggleContrast(WidgetTester tester, bool value, Color panel) {
  final root = find.byKey(ValueKey('toggle-$value'));
  Finder under(Type type) =>
      find.descendant(of: root, matching: find.byType(type));
  if (under(CupertinoSwitch).evaluate().isNotEmpty) {
    final toggle = tester.widget<CupertinoSwitch>(under(CupertinoSwitch));
    final thumb =
        (value ? toggle.thumbColor : toggle.inactiveThumbColor) ?? Colors.white;
    final track = value ? toggle.activeTrackColor : toggle.inactiveTrackColor;
    expect(track, isNotNull);
    return _contrast(thumb, Color.alphaBlend(track!, panel));
  }
  final fills = <Color>[
    for (final box in tester.widgetList<DecoratedBox>(under(DecoratedBox)))
      ?switch (box.decoration) {
        BoxDecoration(:final color) || ShapeDecoration(:final color) => color,
        _ => null,
      },
    for (final box in tester.widgetList<ColoredBox>(under(ColoredBox)))
      box.color,
  ];
  expect(fills, hasLength(2));
  return _contrast(fills.last, Color.alphaBlend(fills.first, panel));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Pixel Quest covers accents in Portuguese and Spanish labels', () {
    final theme = resolveThemeData(
      kPixelQuestThemeId,
      Brightness.dark,
      isCompact: true,
    );
    final fallback = theme.extension<AppTypography>()!.codeFontFamily;
    for (final style in [
      theme.tabBarTheme.labelStyle,
      theme.elevatedButtonTheme.style?.textStyle?.resolve({}),
    ]) {
      expect(style?.fontFamily, 'QuestGrid');
      expect(style?.fontFamilyFallback, contains(fallback));
    }
  });

  for (final compact in [false, true]) {
    for (final mode in Brightness.values) {
      test('checkbox outlines animate in $mode (compact=$compact)', () {
        const defaults = CheckboxThemeData();
        for (final id in appThemes.keys) {
          final checks = resolveThemeData(
            id,
            mode,
            isCompact: compact,
          ).checkboxTheme;
          expect(
            () => CheckboxThemeData.lerp(defaults, checks, .5),
            returnsNormally,
            reason: id,
          );
          expect(
            () => CheckboxThemeData.lerp(checks, defaults, .5),
            returnsNormally,
            reason: id,
          );
        }
      });

      testWidgets('visible custom switches in $mode (compact=$compact)', (
        tester,
      ) async {
        final failures = <String>[];
        for (final id in appThemes.keys) {
          final theme = resolveThemeData(
            id,
            mode,
            isCompact: compact,
            reduceEffects: true,
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              themeAnimationDuration: Duration.zero,
              home: Scaffold(
                body: Builder(
                  builder: (context) => Column(
                    children: [
                      for (final value in [false, true])
                        KeyedSubtree(
                          key: ValueKey('toggle-$value'),
                          child: context.appComponents.toggle(
                            context,
                            value: value,
                            onChanged: (_) {},
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull, reason: id);
          // Material switch colors are already checked below.
          if (find.byType(Switch).evaluate().isNotEmpty) continue;
          for (final value in [false, true]) {
            final ratio = _toggleContrast(
              tester,
              value,
              theme.colorScheme.surface,
            );
            if (ratio < 3) failures.add('$id $value $ratio');
          }
        }
        expect(failures, isEmpty);
      });

      test('readable enabled controls in $mode (compact=$compact)', () {
        final failures = <String>[];
        for (final id in appThemes.keys) {
          final theme = resolveThemeData(id, mode, isCompact: compact);
          final colors = theme.colorScheme;
          final panel = colors.surface;
          void check(String role, Color ink, Color fill, {double minimum = 3}) {
            final ratio = _contrast(ink, fill);
            if (ratio < minimum) {
              failures.add('$id $role ${ratio.toStringAsFixed(2)}');
            }
          }

          final tile = theme.listTileTheme;
          final selectedFill = Color.alphaBlend(
            tile.selectedTileColor ?? Colors.transparent,
            panel,
          );
          check(
            'selected list text',
            tile.selectedColor ?? colors.primary,
            selectedFill,
            minimum: 4.5,
          );
          final field = theme.inputDecorationTheme;
          final fill = Color.alphaBlend(field.fillColor ?? panel, panel);
          check(
            'cursor',
            theme.textSelectionTheme.cursorColor ?? colors.primary,
            fill,
          );
          if (field.focusedBorder case final border?) {
            check('focus', border.borderSide.color, fill);
          }

          final toggle = theme.switchTheme;
          final box = theme.checkboxTheme;
          for (final selected in [true, false]) {
            final states = <WidgetState>{if (selected) WidgetState.selected};
            final track = Color.alphaBlend(
              toggle.trackColor?.resolve(states) ??
                  (selected ? colors.primary : colors.surfaceContainerHighest),
              panel,
            );
            final thumb =
                toggle.thumbColor?.resolve(states) ??
                (selected ? colors.onPrimary : colors.outline);
            final edge =
                toggle.trackOutlineColor?.resolve(states) ?? colors.outline;
            check('switch thumb ($selected)', thumb, track);
            if (_contrast(track, panel) < 3) {
              check('switch outline ($selected)', edge, panel);
            }
            final side = box.side;
            final line = side is WidgetStateBorderSide
                ? side.resolve(states)
                : side;
            final fill =
                box.fillColor?.resolve(states) ??
                (selected ? colors.primary : Colors.transparent);
            if (selected) {
              check(
                'checkmark',
                box.checkColor?.resolve(states) ?? colors.onPrimary,
                Color.alphaBlend(fill, panel),
              );
            }
            if (_contrast(fill, panel) < 3) {
              check(
                'checkbox outline ($selected)',
                line?.color ??
                    (selected ? Colors.transparent : colors.onSurfaceVariant),
                panel,
              );
            }
          }
        }
        expect(failures, isEmpty);
      });
    }
  }
}
