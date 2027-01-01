// Count scheduled frames separately from updates of each actual wallpaper.
// A visible LCD can only present a new painting at a display refresh.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/motion/ambient_motion.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  for (final (id, fps) in [
    (kSakuraThemeId, 20),
    (kAurisThemeId, 30),
    (kBrutalistThemeId, 30),
    (kRpgThemeId, 30),
  ]) {
    for (final (hz, phase) in [
      (59.94, 0),
      (60.0, 0),
      (60.0, 8100),
      // A pause can land a microsecond either side of the refresh grid.
      (60.0, 16666),
      (60.0, 16667),
      (75.0, 13287),
      (90.0, 0),
      (90.0, 11111),
      (120.0, 0),
      (120.0, 7400),
      (120.0, 8334),
      (144.0, 2900),
      (240.0, 0),
    ]) {
      testWidgets('$id at $hz Hz, phase $phase µs schedules $fps Hz steps', (
        tester,
      ) async {
        tester.view.display.refreshRate = hz;
        addTearDown(tester.view.display.resetRefreshRate);
        await tester.pumpWidget(
          MaterialApp(
            theme: resolveThemeData(id, Brightness.dark, isCompact: false),
            home: Center(
              child: SizedBox.square(
                dimension: 100,
                child: Builder(
                  builder: (context) =>
                      context.appDecoration.scaffoldBackground(
                        context,
                        child: const SizedBox.expand(),
                      ),
                ),
              ),
            ),
          ),
        );
        final wallpaper = find.byType(AmbientMotion);
        final clock = tester.widget<AmbientMotion>(wallpaper);
        expect(clock.fps, fps);
        // Let idle settle. Exercise each animation's own period boundary.
        await tester.pump(
          clock.period * 2 -
              const Duration(seconds: 1) +
              Duration(microseconds: phase),
        );
        final paint = find
            .descendant(of: wallpaper, matching: find.byType(CustomPaint))
            .first;
        final painter = tester.widget<CustomPaint>(paint).painter!;
        var redraws = 0;
        void redraw() => redraws++;
        painter.addListener(redraw);
        var frames = 0;
        var elapsed = 0;
        for (var i = 1; i <= hz * 2; i++) {
          final before = tester.binding.currentSystemFrameTimeStamp;
          final now = i * Duration.microsecondsPerSecond ~/ hz;
          await tester.pump(Duration(microseconds: now - elapsed));
          elapsed = now;
          if (tester.binding.currentSystemFrameTimeStamp != before) frames++;
          expect(
            redraws,
            (elapsed + phase) * fps ~/ Duration.microsecondsPerSecond,
            reason: 'at $elapsed µs',
          );
        }
        painter.removeListener(redraw);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(frames, redraws);
      });
    }
  }
}
