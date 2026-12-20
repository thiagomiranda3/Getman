// Exercise the decoration through motion toggles, pause and disposal.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/motion/workspace_pulse_controller.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/theme/themes/matrix/matrix_ambient.dart';
import 'package:getman/core/ui/material.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets(
    'rain repaints independently and respects pause and motion changes',
    (tester) async {
      final pulse = WorkspacePulseController();
      addTearDown(pulse.dispose);
      var taps = 0;
      var builds = 0;
      Future<void> pump({bool reduced = false, bool system = false}) =>
          tester.pumpWidget(
            InheritedProvider.value(
              value: pulse,
              child: MaterialApp(
                themeAnimationDuration: Duration.zero,
                theme: resolveThemeData(
                  kMatrixThemeId,
                  Brightness.dark,
                  isCompact: false,
                  reduceEffects: reduced,
                ),
                home: MediaQuery(
                  data: MediaQueryData(disableAnimations: system),
                  child: Builder(
                    builder: (context) =>
                        context.appDecoration.scaffoldBackground(
                          context,
                          child: Builder(
                            builder: (_) {
                              builds++;
                              return GestureDetector(
                                onTap: () => taps++,
                                child: const Center(child: Text('target')),
                              );
                            },
                          ),
                        ),
                  ),
                ),
              ),
            ),
          );

      await pump(reduced: true);
      expect(pulse.debugHasListeners, isFalse);
      final state = tester.state(find.byType(MatrixRain));
      await pump();
      expect(pulse.debugHasListeners, isTrue);
      final paint = find
          .descendant(
            of: find.byType(MatrixRain),
            matching: find.byType(CustomPaint),
          )
          .first;
      final painter = tester.widget<CustomPaint>(paint).painter!;
      var repaints = 0;
      void count() => repaints++;
      painter.addListener(count);
      await tester.pump();
      final before = builds;
      await tester.pump(const Duration(milliseconds: 150));
      expect(repaints, greaterThan(0));
      expect(builds, before);
      await tester.tap(find.text('target'));
      expect(taps, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final paused = repaints;
      await tester.pump(const Duration(milliseconds: 200));
      expect(repaints, paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(repaints, greaterThan(paused));
      painter.removeListener(count);

      await pump(system: true);
      expect(pulse.debugHasListeners, isFalse);
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);
      await pump();
      expect(tester.state(find.byType(MatrixRain)), same(state));
      expect(pulse.debugHasListeners, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(pulse.debugHasListeners, isFalse);
    },
  );

  testWidgets('tree hooks preserve hit targets and reduce to identity', (
    tester,
  ) async {
    const child = SizedBox.square(dimension: 24);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: resolveThemeData(
          kMatrixThemeId,
          Brightness.light,
          isCompact: true,
        ),
        home: Builder(
          builder: (context) {
            final motion = context.appMotion;
            final reduced = resolveThemeData(
              kMatrixThemeId,
              Brightness.light,
              isCompact: true,
              reduceEffects: true,
            ).extension<AppMotion>()!;
            expect(
              reduced.treeDragFeedback(context, child: child),
              same(child),
            );
            expect(
              reduced.treeDropHighlight(context, active: true, child: child),
              same(child),
            );
            expect(
              reduced.treeExpandFlourish(context, expanded: true, child: child),
              same(child),
            );
            return Center(
              child: motion.treeDragFeedback(
                context,
                child: motion.treeDropHighlight(
                  context,
                  active: true,
                  child: motion.treeExpandFlourish(
                    context,
                    expanded: true,
                    child: GestureDetector(
                      onTap: () => taps++,
                      child: const Text('folder'),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    expect(find.byType(AnimatedSlide), findsOneWidget);
    await tester.tap(find.text('folder'));
    expect(taps, 1);
  });
}
