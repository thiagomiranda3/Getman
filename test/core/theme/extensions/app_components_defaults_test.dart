// Layout and contrast of the standard component slots.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/theme/extensions/app_components_defaults.dart';
import 'package:getman/core/theme/extensions/app_palette.dart';
import 'package:getman/core/theme/extensions/app_theme_access.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';

void main() {
  testWidgets('focus outlines contrast with every theme surface', (
    tester,
  ) async {
    for (final id in appThemes.keys) {
      for (final brightness in Brightness.values) {
        final scheme = resolveThemeData(
          id,
          brightness,
          isCompact: false,
        ).colorScheme;
        final ink = AppPalette.focusInk(scheme).computeLuminance() + .05;
        final bg = scheme.surface.computeLuminance() + .05;
        expect(
          ink > bg ? ink / bg : bg / ink,
          greaterThanOrEqualTo(3),
          reason: '$id $brightness',
        );
      }
    }
  });

  testWidgets('reduced motion leaves a static preview in a narrow pane', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: resolveThemeData(
          'classic',
          Brightness.light,
          isCompact: false,
          reduceEffects: true,
        ),
        home: Scaffold(
          body: SizedBox(
            width: 150,
            height: 50,
            child: Builder(
              builder: (context) =>
                  context.appComponents.pendingIndicator(context),
            ),
          ),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey('response_pending_indicator')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 2),
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets('metadata stays readable throughout the fade in $brightness', (
      tester,
    ) async {
      final theme = resolveThemeData('classic', brightness, isCompact: false);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Builder(
              builder: (context) => Row(
                children: [
                  context.appComponents.statusBadge(context, statusCode: 200),
                  context.appComponents.metric(
                    context,
                    label: 'Time',
                    value: '24 ms',
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      for (final time in [0, 300, 600]) {
        await tester.pump(Duration(milliseconds: time));
        for (final label in ['200', '24 ms']) {
          final text = find.text(label);
          final ink = tester.widget<Text>(text).style!.color!;
          final chip = tester.widget<Container>(
            find.ancestor(of: text, matching: find.byType(Container)).first,
          );
          final tint = (chip.decoration! as BoxDecoration).color!;
          final background = Color.alphaBlend(
            tint,
            theme.scaffoldBackgroundColor,
          );
          final values = [ink.computeLuminance(), background.computeLuminance()]
            ..sort();
          expect(
            (values.last + .05) / (values.first + .05),
            greaterThanOrEqualTo(4.5),
          );
        }
      }
    });
  }

  testWidgets('every default slot renders without throwing', (tester) async {
    final components = defaultAppComponents();
    final theme = resolveThemeData(null, Brightness.light, isCompact: false)
        .copyWith(
          extensions: [
            ...resolveThemeData(
              null,
              Brightness.light,
              isCompact: false,
            ).extensions.values,
            components,
          ],
        );
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Builder(
          builder: (context) {
            final c = context.appComponents;
            return Scaffold(
              body: ListView(
                children: [
                  c.surface(context, child: const Text('panel')),
                  c.methodBadge(context, method: 'GET'),
                  c.statusBadge(context, statusCode: 200),
                  c.metric(context, label: 'TIME', value: '142', unit: 'ms'),
                  c.toggle(context, value: true, onChanged: (_) {}, label: 'X'),
                  SizedBox(
                    height: 120,
                    child: c.logView(
                      context,
                      lines: const [
                        AppLogLine(text: 'hi', kind: AppLogLineKind.open),
                      ],
                    ),
                  ),
                  c.dataRow(
                    context,
                    label: 'Content-Type',
                    value: 'application/json',
                  ),
                  c.select(
                    context,
                    AppSelectSpec(
                      items: const [AppSelectItem(label: 'GET')],
                      selectedIndex: 0,
                      onSelected: (_) {},
                    ),
                  ),
                  SizedBox(
                    height: 300,
                    child: Column(
                      children: [Expanded(child: c.pendingIndicator(context))],
                    ),
                  ),
                  c.statusBanner(
                    context,
                    state: AppBannerState.success,
                    message: 'CONNECTED',
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
