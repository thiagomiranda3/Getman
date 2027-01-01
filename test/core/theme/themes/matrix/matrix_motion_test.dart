// Exercise the decoration through motion toggles, pause and disposal.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/motion/workspace_pulse_controller.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/theme/themes/matrix/matrix_ambient.dart';
import 'package:getman/core/ui/material.dart';
import 'package:provider/provider.dart';

class _RainCanvas extends TestRecordingCanvas {
  int glyphs = 0;
  int invisible = 0;
  int unusedSteps = 0;
  int identityScales = 0;
  var _steps = 0;

  @override
  void scale(double sx, [double? sy]) {
    if (sx == 1 && (sy ?? sx) == 1) identityScales++;
  }

  @override
  void translate(double dx, double dy) {
    if (dy < 0) _steps++;
  }

  @override
  void drawPath(Path path, Paint paint) {
    glyphs++;
    if (paint.color.a == 0) invisible++;
    _steps = 0;
  }

  @override
  void restore() {
    unusedSteps += _steps;
    _steps = 0;
    super.restore();
  }
}

void main() {
  for (final hz in [59.94, 60, 75, 90, 120, 144, 240]) {
    // A tab switch or resume rarely lands on a multiple of 50 ms. These
    // offsets also cover the two phases observed in an idle macOS release.
    for (final phase in [0, 8100 * 60 ~/ hz, 14800 * 60 ~/ hz]) {
      testWidgets(
        'idle rain schedules only paints at $hz Hz, phase $phase µs',
        (tester) async {
          tester.view.display.refreshRate = hz.toDouble();
          addTearDown(tester.view.display.resetRefreshRate);
          await tester.pumpWidget(
            const MaterialApp(
              home: Center(
                child: SizedBox.square(
                  dimension: 100,
                  child: MatrixRain(animate: true, child: SizedBox.expand()),
                ),
              ),
            ),
          );
          // Include the minute seam. Advance the test clock one display refresh
          // at a time; pump only draws if Flutter actually scheduled a frame.
          await tester.pump(Duration(seconds: 59, microseconds: phase));
          final paint = find.descendant(
            of: find.byType(MatrixRain),
            matching: find.byType(CustomPaint),
          );
          final painter = tester.widget<CustomPaint>(paint.first).painter!;
          var redraws = 0;
          void redraw() => redraws++;
          painter.addListener(redraw);
          var frames = 0;
          var elapsed = 0;
          for (var i = 1; i <= 2 * hz; i++) {
            final before = tester.binding.currentSystemFrameTimeStamp;
            final now = i * Duration.microsecondsPerSecond ~/ hz;
            await tester.pump(Duration(microseconds: now - elapsed));
            elapsed = now;
            if (tester.binding.currentSystemFrameTimeStamp != before) frames++;
            expect(
              redraws,
              (elapsed + phase) ~/ 50000,
              reason: 'at $elapsed µs',
            );
          }
          painter.removeListener(redraw);
          expect(frames, redraws);
        },
      );
    }
  }

  testWidgets('rain stops drawing at the last visible glyph of each stream', (
    tester,
  ) async {
    final pulse = WorkspacePulseController();
    addTearDown(pulse.dispose);
    await tester.pumpWidget(
      InheritedProvider.value(
        value: pulse,
        child: const MaterialApp(
          home: MatrixRain(animate: true, child: SizedBox.expand()),
        ),
      ),
    );
    final painter = tester
        .widget<CustomPaint>(
          find
              .descendant(
                of: find.byType(MatrixRain),
                matching: find.byType(CustomPaint),
              )
              .first,
        )
        .painter!;
    for (final delay in [Duration.zero, const Duration(seconds: 31)]) {
      await tester.pump(delay);
      for (final size in [const Size(380, 117), const Size(1260, 780)]) {
        final canvas = _RainCanvas();
        painter.paint(canvas, size);
        expect(canvas.glyphs, isPositive);
        expect(canvas.invisible, 0);
        expect(canvas.unusedSteps, 0);
        expect(canvas.identityScales, 0);
      }
    }
    expect(pulse.idleFactor, 1);
  });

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
