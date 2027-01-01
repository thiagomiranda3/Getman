// All themes must show the original values and let users select them even
// when a long HTTP field name or cookie attributes occupy several lines.
import 'dart:math';

import 'package:auris/auris_widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/hover_copy_row.dart';

const Key _metricKey = ValueKey('metric');

// Read the colors of the actual label, including nested spans in Matrix and
// tinted fills on metadata chips. A palette-only assertion misses both.
void _checkInk(WidgetTester tester, Finder finder, Color surface, String id) {
  final ancestors = find.ancestor(
    of: finder,
    matching: find.byWidgetPredicate(
      (w) => w is DecoratedBox || w is ColoredBox || w is AurisContainer,
    ),
  );
  var background = surface;
  for (final widget in tester.widgetList<Widget>(ancestors).toList().reversed) {
    final color = switch (widget) {
      DecoratedBox(decoration: BoxDecoration(:final color)) ||
      DecoratedBox(decoration: ShapeDecoration(:final color)) => color,
      ColoredBox(:final color) => color,
      AurisContainer(:final fill) => fill,
      _ => null,
    };
    if (color != null) background = Color.alphaBlend(color, background);
  }
  final text = tester.widget(finder);
  void check(Color ink) {
    final a = Color.alphaBlend(ink, background).computeLuminance() + .05;
    final b = background.computeLuminance() + .05;
    expect(
      max(a, b) / min(a, b),
      greaterThanOrEqualTo(4.5),
      reason: '$id $text',
    );
  }

  if (text is SelectableText) {
    check(text.style!.color!);
  } else if (text is EditableText) {
    check(text.style.color!);
  } else {
    final span = (text as RichText).text as TextSpan;
    check(span.style!.color!);
    for (final child in span.children ?? const <InlineSpan>[]) {
      if (child.style?.color case final ink?) check(ink);
    }
  }
}

void main() {
  testWidgets('RPG timings wrap as a unit only when needed', (tester) async {
    const label = 'TEMPO';
    const value = '1234 ms';
    final theme = resolveThemeData(
      'rpg',
      Brightness.dark,
      isCompact: false,
      reduceEffects: true,
    );
    Future<void> resize(double width) => tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.65)),
            child: SizedBox(
              width: width,
              child: Builder(
                builder: (context) => context.appComponents.metric(
                  context,
                  label: label,
                  value: value,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final name = find.text('$label: ');
    final timing = find.text(value);
    await resize(180);
    expect(tester.takeException(), isNull);
    expect(
      tester.getBottomLeft(name).dy,
      lessThanOrEqualTo(tester.getTopLeft(timing).dy),
    );
    expect(timing.hitTestable(), findsOneWidget);
    expect(tester.getTopRight(timing).dx, lessThanOrEqualTo(180));

    await resize(660);
    expect(tester.takeException(), isNull);
    expect(tester.getCenter(name).dy, closeTo(tester.getCenter(timing).dy, .1));
    expect(
      tester.getTopRight(name).dx,
      lessThanOrEqualTo(tester.getTopLeft(timing).dx),
    );
  });

  const name = 'ACCESS-CONTROL-ALLOW-PRIVATE-NETWORK';
  const value =
      'https://api.example.org/very-long-identifier-1234567890\n'
      'Path=/; HttpOnly; SameSite=Strict';
  for (final mode in Brightness.values) {
    for (final compact in [false, true]) {
      testWidgets('readable response values in $mode (compact=$compact)', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(900, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        for (final id in appThemes.keys) {
          final theme = resolveThemeData(
            id,
            mode,
            isCompact: compact,
            reduceEffects: true,
          );
          Future<void> resize(double width, double scale) => tester.pumpWidget(
            MaterialApp(
              theme: theme,
              themeAnimationDuration: Duration.zero,
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: SizedBox(
                    width: width,
                    child: Builder(
                      builder: (context) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          context.appComponents.dataRow(
                            context,
                            label: name,
                            value: value,
                            highlight: true,
                          ),
                          context.appComponents.dataRow(
                            context,
                            label: 'ETAG',
                            value: 'abc',
                          ),
                          KeyedSubtree(
                            key: _metricKey,
                            child: context.appComponents.metric(
                              context,
                              label: 'TIME',
                              value: '42 ms',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          final label = find.byWidgetPredicate(
            (w) => w is SelectableText && (w.data?.contains(name) ?? false),
          );
          final payload = find.text(value);
          await resize(240, 1.65);
          expect(tester.takeException(), isNull, reason: id);
          expect(label.hitTestable(), findsOneWidget, reason: id);
          expect(payload.hitTestable(), findsOneWidget, reason: id);
          expect(
            tester.getBottomLeft(label).dy,
            lessThanOrEqualTo(tester.getTopLeft(payload).dy),
            reason: id,
          );
          expect(
            tester.getBottomRight(payload).dy,
            lessThanOrEqualTo(
              tester.getBottomRight(find.byType(HoverCopyRow).first).dy,
            ),
            reason: id,
          );

          final editable = find.byWidgetPredicate(
            (w) => w is EditableText && w.controller.text == value,
          );
          final editing = tester.state<EditableTextState>(editable);
          // Keep selections intact when the panel changes shape.
          await resize(480, 1);
          expect(tester.state<EditableTextState>(editable), same(editing));
          final mediumStart = tester.getTopLeft(payload).dx;
          await resize(820, 1);
          expect(tester.state<EditableTextState>(editable), same(editing));
          expect(tester.takeException(), isNull, reason: id);
          expect(payload.hitTestable(), findsOneWidget, reason: id);
          for (final text in [label, payload, find.text('abc')]) {
            _checkInk(tester, text, theme.colorScheme.surface, id);
          }
          final spans = find.descendant(
            of: find.byKey(_metricKey),
            matching: find.byType(RichText),
          );
          expect(spans, findsWidgets, reason: id);
          for (final i in Iterable<int>.generate(spans.evaluate().length)) {
            _checkInk(tester, spans.at(i), theme.colorScheme.surface, id);
          }
          final start = tester.getTopLeft(payload).dx;
          // Extra desktop space should also reduce wrapping in long names.
          expect(mediumStart, greaterThan(tester.getTopLeft(label).dx));
          expect(start, greaterThan(mediumStart), reason: id);
          expect(
            start,
            closeTo(tester.getTopLeft(find.text('abc')).dx, 0.1),
            reason: id,
          );
        }
      });
    }
  }
}
