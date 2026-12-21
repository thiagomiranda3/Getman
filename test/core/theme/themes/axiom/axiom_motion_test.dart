// Verify that the real rotor reacts to the pointer without rebuilding the
// workspace and that a command is accessible throughout its 3D entrance.
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/theme/themes/axiom/axiom_block.dart';
import 'package:getman/core/theme/themes/axiom/axiom_motion.dart';
import 'package:getman/core/theme/themes/axiom/axiom_scene.dart';
import 'package:getman/core/ui/material.dart';

void main() {
  testWidgets('parallax shares one clock and stops on reduced motion', (
    tester,
  ) async {
    var builds = 0;
    Future<void> mount({bool system = false, bool reduced = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          themeAnimationDuration: Duration.zero,
          theme: resolveThemeData(
            kAxiomThemeId,
            Brightness.dark,
            isCompact: false,
            reduceEffects: reduced,
          ),
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: system),
            child: Builder(
              builder: (context) {
                final frame = context.appDecoration;
                return frame.scaffoldBackground(
                  context,
                  child: Center(
                    child: Builder(
                      builder: (context) {
                        builds++;
                        return frame.responseArt!(
                          context,
                          const Size(400, 400),
                        );
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
    }

    AxiomPainter painter() =>
        tester
                .widget<CustomPaint>(
                  find.byWidgetPredicate(
                    (widget) =>
                        widget is CustomPaint && widget.painter is AxiomPainter,
                  ),
                )
                .painter!
            as AxiomPainter;

    await mount();
    final clock = painter().timeline!;
    final first = clock.frame.value;
    final initialBuilds = builds;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(60, 80));
    await mouse.moveTo(const Offset(625, 415));
    await tester.pump(const Duration(milliseconds: 120));
    expect(clock.frame.value, greaterThan(first));
    expect(clock.signals!.pointer.value.dx, greaterThan(.7));
    expect(builds, initialBuilds);
    expect(tester.takeException(), isNull);
    await mouse.removePointer();
    await mount(system: true);
    expect(painter().timeline, isNull);
    await mount(reduced: true);
    expect(painter().timeline, isNull);
    await tester.pump(const Duration(milliseconds: 800));
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('projected editor stays interactive without rebuilding fields', (
    tester,
  ) async {
    var builds = 0;
    var taps = 0;
    Future<void> mount({bool reduced = false}) => tester.pumpWidget(
      MaterialApp(
        themeAnimationDuration: Duration.zero,
        theme: resolveThemeData(
          kAxiomThemeId,
          Brightness.dark,
          isCompact: false,
          reduceEffects: reduced,
        ),
        home: Builder(
          builder: (context) => context.appDecoration.scaffoldBackground(
            context,
            child: Center(
              child: SizedBox(
                width: 430,
                height: 350,
                child: context.appComponents.surface(
                  context,
                  child: Builder(
                    builder: (_) {
                      builds++;
                      return Align(
                        alignment: Alignment.bottomRight,
                        child: GestureDetector(
                          onTap: () => taps++,
                          child: const SizedBox.square(
                            dimension: 72,
                            child: Text('Copy'),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await mount();
    final projected = find.descendant(
      of: find.byType(AxiomBlock),
      matching: find.byType(Transform),
    );
    final initial = builds;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    Future<double> tilt(double x) async {
      await mouse.moveTo(Offset(x, 300));
      await tester.pump();
      return tester.widget<Transform>(projected.first).transform.entry(2, 0);
    }

    final left = await tilt(50);
    final right = await tilt(750);
    expect(left * right, lessThan(0));
    expect(builds, initial);
    await tester.tap(find.text('Copy'));
    expect(taps, 1);
    await mouse.removePointer();
    await mount(reduced: true);
    expect(projected, findsNothing);
    expect(find.text('Copy').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('menu hinge preserves the hit target and settles flat', (
    tester,
  ) async {
    var taps = 0;
    Future<void> mount({bool reduced = false}) => tester.pumpWidget(
      MaterialApp(
        theme: resolveThemeData(
          kAxiomThemeId,
          Brightness.light,
          isCompact: true,
          reduceEffects: reduced,
        ),
        themeAnimationDuration: Duration.zero,
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => context.appDecoration.menu(
                TextButton(
                  onPressed: () => taps++,
                  child: const Text('Action'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await mount();
    final transform = find
        .descendant(
          of: find.byType(AxiomHinge),
          matching: find.byType(Transform),
        )
        .first;
    expect(tester.widget<Transform>(transform).transform.entry(2, 1), isNot(0));
    await tester.tap(find.text('Action'));
    expect(taps, 1);
    await tester.pumpAndSettle();
    expect(tester.widget<Transform>(transform).transform.entry(2, 1), 0);
    await mount(reduced: true);
    expect(find.byType(AxiomHinge), findsNothing);
    expect(find.text('Action').hitTestable(), findsOneWidget);
  });
}
