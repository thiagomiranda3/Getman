// Render the connection banners and all log directions on each theme's
// actual panel. These slots use different fills from the HTTP status pills.
import 'dart:math';

import 'package:auris/auris_widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/theme/themes/rpg/rpg_components.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/l10n/l10n.dart';

Color _background(Element node, ThemeData theme) {
  final fills = <Color>[];
  final palette = theme.extension<AppPalette>()!;
  node.visitAncestorElements((element) {
    final fill = switch (element.widget) {
      DecoratedBox(decoration: BoxDecoration(:final color)) ||
      DecoratedBox(decoration: ShapeDecoration(:final color)) => color,
      ColoredBox(:final color) => color,
      AurisContainer(:final fill) => fill,
      // Arcane Quest paints the ribbon directly on the canvas.
      HeraldicBanner(:final state) => switch (state) {
        AppBannerState.info => theme.colorScheme.secondary,
        AppBannerState.success => palette.statusSuccess,
        AppBannerState.warning => palette.statusWarning,
        AppBannerState.error => palette.statusError,
      },
      _ => null,
    };
    if (fill != null) fills.add(fill);
    return fill?.a != 1;
  });
  return fills.reversed.fold(
    theme.colorScheme.surface,
    (base, tint) => Color.alphaBlend(tint, base),
  );
}

Widget _panel(BuildContext context, {required bool live}) {
  final components = context.appComponents;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final state in AppBannerState.values)
        components.statusBanner(
          context,
          state: state,
          message: state == AppBannerState.error
              ? context.l10n.disconnected
              : context.l10n.connected,
        ),
      Expanded(
        child: components.surface(
          context,
          child: components.logView(
            context,
            lines: [
              for (final kind in AppLogLineKind.values)
                AppLogLine(
                  kind: kind,
                  text: kind.name,
                  source: live ? kind : null,
                ),
            ],
          ),
        ),
      ),
    ],
  );
}

void main() {
  testWidgets('a narrow connection banner keeps the whole status', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: resolveThemeData(
          kClassicThemeId,
          Brightness.dark,
          isCompact: true,
        ),
        home: Scaffold(
          body: SizedBox(
            width: 180,
            child: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.65)),
              child: Builder(
                builder: (context) => context.appComponents.statusBanner(
                  context,
                  state: AppBannerState.error,
                  message: 'DESCONECTADO',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('DESCONECTADO').hitTestable(), findsOneWidget);
  });

  testWidgets('Spanish log directions stay aligned at fractional text scales', (
    tester,
  ) async {
    for (final id in [kClassicThemeId, kEditorialThemeId]) {
      final theme = resolveThemeData(id, Brightness.light, isCompact: true);
      for (final scale in [1.25, 1.35, 1.45, 1.5]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            themeAnimationDuration: Duration.zero,
            locale: const Locale('es'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(
              body: SizedBox(
                width: 260,
                child: MediaQuery(
                  data: MediaQueryData(
                    textScaler: TextScaler.linear(scale),
                    disableAnimations: true,
                  ),
                  child: Builder(
                    builder: (context) => context.appComponents.logView(
                      context,
                      lines: [
                        for (final kind in AppLogLineKind.values)
                          AppLogLine(kind: kind, text: kind.name),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final height = tester.getSize(find.text('IN')).height;
        for (final word in ['ABIERTA', 'CERRADA']) {
          expect(
            tester.getSize(find.text(word)).height,
            height,
            reason: '$id $word at $scale',
          );
        }
        expect(find.text('close').hitTestable(), findsOneWidget);
      }
    }
  });

  for (final compact in [true, false]) {
    for (final mode in Brightness.values) {
      testWidgets('connection and log ink $mode compact=$compact', (
        tester,
      ) async {
        const screen = Size(320, 1200);
        await tester.binding.setSurfaceSize(screen);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final failures = <String>[];
        // AURIS uses different interiors for the terminal and live log.
        for (final (id, live) in [
          for (final name in appThemes.keys) (name, false),
          (kAurisThemeId, true),
        ]) {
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
              locale: const Locale('pt'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              home: Scaffold(
                body: MediaQuery(
                  data: const MediaQueryData(
                    size: screen,
                    textScaler: TextScaler.linear(1.35),
                    disableAnimations: true,
                  ),
                  child: Builder(
                    builder: (context) => _panel(context, live: live),
                  ),
                ),
              ),
            ),
          );
          if (tester.takeException() case final error?) {
            failures.add('$id $error');
          }
          for (final text in ['ABERTA', 'FECHADA']) {
            final label = find.text(text);
            if (label.evaluate().isEmpty) continue;
            final short = tester.getSize(find.text('IN')).height;
            if (tester.getSize(label).height > short) {
              failures.add('$id wrapped $text');
            }
          }
          // The bundled display faces lack rune and circled cross glyphs.
          if ({kRpgThemeId, kBrutalistThemeId, kDraculaThemeId}.contains(id)) {
            final symbols = find.descendant(
              of: find.byType(ListView),
              matching: find.byWidgetPredicate(
                (w) =>
                    (w is Icon && w.semanticLabel != null) ||
                    (w is Text && w.semanticsLabel != null),
              ),
            );
            if (symbols.evaluate().length < AppLogLineKind.values.length) {
              failures.add('$id missing log symbols');
            }
          }
          for (final element in find.byType(RichText).evaluate()) {
            final span = (element.widget as RichText).text;
            final name = span.toPlainText();
            // The fanfold strip's perforations are decoration.
            if (name == '•') continue;
            final ink = span.style!.color!;
            final bg = _background(element, theme);
            final a = Color.alphaBlend(ink, bg).computeLuminance() + .05;
            final b = bg.computeLuminance() + .05;
            final ratio = max(a, b) / min(a, b);
            final icon = span.style!.fontFamily == 'MaterialIcons';
            if (ratio < (icon ? 3 : 4.5)) {
              failures.add('$id $name ${ratio.toStringAsFixed(2)}');
            }
          }
        }
        expect(failures, isEmpty);
      });
    }
  }
}
