// Verify text against the surfaces and translucent fills the UI uses.
import 'dart:math';

import 'package:auris/auris_widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/network/http_methods.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/theme/themes/glass/glass_palette.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/branded_tab_bar.dart';
import 'package:google_fonts/google_fonts.dart';

void _check(String name, Color ink, Color fill) {
  final text = Color.alphaBlend(ink, fill).computeLuminance() + .05;
  final background = fill.computeLuminance() + .05;
  expect(
    max(text, background) / min(text, background),
    greaterThanOrEqualTo(4.5),
    reason: '$name: $ink on $fill',
  );
}

Iterable<Color> _fills(Decoration decoration) {
  if (decoration is ShapeDecoration) return [decoration.color!];
  final box = decoration as BoxDecoration;
  return box.gradient?.colors ?? [box.color!];
}

Iterable<Color> _badgeFills(WidgetTester tester, Finder text) {
  final ancestors = find.ancestor(
    of: text,
    matching: find.byType(AurisContainer),
  );
  if (ancestors.evaluate().isNotEmpty) {
    return [tester.widget<AurisContainer>(ancestors.first).fill!];
  }
  final boxes = find.ancestor(of: text, matching: find.byType(DecoratedBox));
  return _fills(tester.widget<DecoratedBox>(boxes.first).decoration);
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  for (final brightness in Brightness.values) {
    group(brightness.name, () => _checkThemes(brightness));
  }
}

void _checkThemes(Brightness brightness) {
  for (final id in appThemes.keys) {
    for (final compact in [false, true]) {
      testWidgets('$id compact=$compact uses contrasting text', (tester) async {
        final theme = resolveThemeData(id, brightness, isCompact: compact);
        final scheme = theme.colorScheme;
        final wallpaper = brightness == Brightness.dark
            ? GlassPalette.wallpaperBaseDark
            : GlassPalette.wallpaperBaseLight;
        final surface = Color.alphaBlend(
          scheme.surface,
          id == 'glass' ? wallpaper : theme.scaffoldBackgroundColor,
        );
        final field = theme.inputDecorationTheme;
        final input = Color.alphaBlend(field.fillColor ?? surface, surface);
        final palette = theme.extension<AppPalette>()!;
        final code = Color.alphaBlend(palette.codeBackground, surface);
        _check('body', scheme.onSurface, surface);
        _check('secondary text', scheme.onSurfaceVariant, surface);
        if (field.labelStyle?.color case final color?) {
          _check('field label', color, input);
        }
        final dialog = theme.dialogTheme.backgroundColor ?? surface;
        _check('dialog', scheme.onSurface, dialog);
        _check(
          'secondary label',
          theme.listTileTheme.subtitleTextStyle?.color ??
              scheme.onSurfaceVariant,
          dialog,
        );
        _check(
          'text button',
          theme.textButtonTheme.style?.foregroundColor?.resolve({}) ??
              scheme.primary,
          dialog,
        );
        _check(
          'selected segment',
          palette.onColor(palette.selectorActive),
          palette.selectorActive,
        );
        _check('primary', scheme.onPrimary, scheme.primary);
        _check('error button', scheme.onError, scheme.error);
        _check('menu delete', scheme.error, surface);
        _check('hint', field.hintStyle!.color!, input);
        for (final fill in [input, code]) {
          _check('resolved', palette.variableResolved, fill);
          _check('unresolved', palette.variableUnresolved, fill);
        }
        _check(
          'added',
          palette.diffAddedForeground,
          Color.alphaBlend(palette.diffAddedBackground, code),
        );
        _check(
          'removed',
          palette.diffRemovedForeground,
          Color.alphaBlend(palette.diffRemovedBackground, code),
        );
        const codes = [200, 301, 404];
        for (final code in codes) {
          _check('history code $code', palette.statusText(code), surface);
        }
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: DefaultTabController(
              length: 2,
              child: Scaffold(
                body: Builder(
                  builder: (context) => Column(
                    children: [
                      const BrandedTabBar(labels: ['Active', 'Inactive']),
                      for (final method in HttpMethods.all)
                        context.appComponents.methodBadge(
                          context,
                          method: method,
                        ),
                      for (final code in codes)
                        context.appComponents.statusBadge(
                          context,
                          statusCode: code,
                        ),
                      FilledButton(
                        onPressed: () => showAppSnackBar(context, 'Saved'),
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final tab = tester.widget<TabBar>(find.byType(TabBar));
        _check('unselected tab', tab.unselectedLabelColor!, surface);
        for (final fill in _fills(tab.indicator!)) {
          _check(
            'selected tab',
            tab.labelColor!,
            Color.alphaBlend(fill, surface),
          );
        }
        for (final label in [
          ...HttpMethods.all,
          ...codes.map((code) => '$code'),
        ]) {
          final finder = find.text(label);
          final ink = tester.widget<Text>(finder).style!.color!;
          for (final tint in _badgeFills(tester, finder)) {
            _check(label, ink, Color.alphaBlend(tint, surface));
          }
        }
        final button = find.byType(FilledButton);
        final material = tester.widget<Material>(
          find.descendant(of: button, matching: find.byType(Material)).first,
        );
        _check('button', material.textStyle!.color!, material.color!);
        await tester.tap(button);
        await tester.pump();
        final bar = tester.widget<SnackBar>(find.byType(SnackBar));
        _check(
          'snackbar',
          (bar.content as Text).style!.color!,
          bar.backgroundColor!,
        );
        await tester.pumpAndSettle();
      });
    }
  }
}
