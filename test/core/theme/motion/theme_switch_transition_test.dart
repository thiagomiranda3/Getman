// test/core/theme/motion/theme_switch_transition_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/motion/theme_switch_transition.dart';
import 'package:getman/core/ui/material.dart';

void main() {
  testWidgets('rapid theme changes cut the sweep and keep actions live', (
    tester,
  ) async {
    var taps = 0;
    Future<void> mount(String id) => tester.pumpWidget(
      MaterialApp(
        home: ThemeSwitchTransition(
          themeId: id,
          reduceEffects: false,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await mount('a');
    await mount('b');
    await tester.pump(const Duration(milliseconds: 100));
    final sweep = find.byKey(const ValueKey('theme_switch_overlay'));
    expect(sweep, findsOneWidget);
    await tester.tapAt(const Offset(400, 300));
    await mount('c');
    await tester.pump(const Duration(milliseconds: 100));
    expect(sweep, findsNothing);
    await tester.tapAt(const Offset(400, 300));
    expect(taps, 2);
  });

  for (final interruption in ['system', 'settings', 'inactive', 'muted']) {
    testWidgets('a $interruption change cancels the in-flight sweep', (
      tester,
    ) async {
      Future<void> mount(String id, {bool stop = false}) => tester.pumpWidget(
        MaterialApp(
          home: TickerMode(
            enabled: !stop || interruption != 'muted',
            child: MediaQuery(
              data: MediaQueryData(
                disableAnimations: stop && interruption == 'system',
              ),
              child: ThemeSwitchTransition(
                themeId: id,
                reduceEffects: stop && interruption == 'settings',
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );
      final sweep = find.byKey(const ValueKey('theme_switch_overlay'));
      await mount('a');
      await mount('b');
      await tester.pump(const Duration(milliseconds: 100));
      expect(sweep, findsOneWidget);
      final binding = tester.binding;
      if (interruption == 'inactive') {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        addTearDown(
          () =>
              binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
        );
      }
      await mount('b', stop: true);
      expect(sweep, findsNothing);
      await mount('c', stop: true);
      await tester.pump(const Duration(milliseconds: 100));
      expect(sweep, findsNothing);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await mount('c');
      await tester.pump(const Duration(milliseconds: 100));
      expect(sweep, findsNothing, reason: 'never replay an interrupted change');
    });
  }

  testWidgets('plays an overlay on themeId change, then settles', (
    tester,
  ) async {
    var id = 'a';
    late StateSetter setOuter;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            setOuter = setState;
            return ThemeSwitchTransition(
              themeId: id,
              reduceEffects: false,
              child: const Text('content', textDirection: TextDirection.ltr),
            );
          },
        ),
      ),
    );
    expect(find.text('content'), findsOneWidget);

    setOuter(() => id = 'b');
    await tester.pump(); // start transition
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('theme_switch_overlay')), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 600)); // finish
    expect(find.byKey(const ValueKey('theme_switch_overlay')), findsNothing);
    expect(find.text('content'), findsOneWidget);
  });

  testWidgets(
    'sweep accent resolves colorScheme.primary, never ThemeData.primaryColor',
    (tester) async {
      // Mimics AURIS dark: the composed kit leaves ThemeData.primaryColor at
      // the framework default (near-black) while colorScheme.primary carries
      // the real accent — a primaryColor sweep reads as an off-brand flash.
      const kitPrimary = Color(0xFF12E0B0);
      final theme = ThemeData(
        colorScheme: const ColorScheme.dark(primary: kitPrimary),
        primaryColor: const Color(0xFF101010),
      );
      late Color accent;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (context) {
              accent = themeSwitchSweepAccent(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(accent, kitPrimary);
      expect(accent, isNot(theme.primaryColor));
    },
  );

  testWidgets('overlay painter is built once, not re-allocated per frame', (
    tester,
  ) async {
    var id = 'a';
    late StateSetter setOuter;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            setOuter = setState;
            return ThemeSwitchTransition(
              themeId: id,
              reduceEffects: false,
              child: const Text('content', textDirection: TextDirection.ltr),
            );
          },
        ),
      ),
    );
    setOuter(() => id = 'b');
    await tester.pump(); // start transition

    CustomPainter? overlayPainter() => tester
        .widget<CustomPaint>(
          find.descendant(
            of: find.byKey(const ValueKey('theme_switch_overlay')),
            matching: find.byType(CustomPaint),
          ),
        )
        .painter;

    await tester.pump(const Duration(milliseconds: 100));
    final first = overlayPainter();
    await tester.pump(const Duration(milliseconds: 100));
    final second = overlayPainter();
    expect(first, isNotNull);
    expect(
      identical(first, second),
      isTrue,
      reason:
          'the sweep painter (and its Paint) must be reused across '
          'frames — repaint is driven by the controller, not per-frame '
          'painter allocation',
    );

    await tester.pump(const Duration(milliseconds: 600)); // finish
    expect(find.byKey(const ValueKey('theme_switch_overlay')), findsNothing);
  });

  testWidgets('reduced effects: no overlay on change', (tester) async {
    var id = 'a';
    late StateSetter setOuter;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            setOuter = setState;
            return ThemeSwitchTransition(
              themeId: id,
              reduceEffects: true,
              child: const Text('content', textDirection: TextDirection.ltr),
            );
          },
        ),
      ),
    );
    setOuter(() => id = 'b');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('theme_switch_overlay')), findsNothing);
  });
}
