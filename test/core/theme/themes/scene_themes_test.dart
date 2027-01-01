// Illustrated themes share a clock but own their canvas and loading art.
// Exercise both layers, including reusing the state across live changes.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/motion/workspace_pulse_controller.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/theme/themes/shared/scene_background.dart';
import 'package:getman/core/ui/material.dart';
import 'package:provider/provider.dart';

const Map<String, String> _scenes = {
  kOutrunThemeId: 'OUTRUN',
  kSakuraThemeId: 'SAKURA',
  kPixelQuestThemeId: 'PIXEL QUEST',
  kInterstellarThemeId: 'INTERSTELLAR',
  kPipBoyThemeId: 'PIP-BOY',
  kWindows95ThemeId: 'WINDOWS 95',
  kVhsThemeId: 'VHS',
  kOceanThemeId: 'OCEAN',
  kLofiThemeId: 'LOFI',
  kCircuitBoardThemeId: 'CIRCUIT BOARD',
  kAxiomThemeId: 'AXIOM 3D',
};

void main() {
  for (final entry in _scenes.entries) {
    testWidgets('${entry.value} adapts motion, controls and panel density', (
      tester,
    ) async {
      final pulse = WorkspacePulseController();
      addTearDown(pulse.dispose);
      expect(resolveThemeDescriptor(entry.key).displayName, entry.value);
      var taps = 0;
      Future<void> show({bool reduced = false, bool system = false}) async {
        final theme = resolveThemeData(
          entry.key,
          reduced ? Brightness.light : Brightness.dark,
          isCompact: reduced,
          reduceEffects: reduced,
        );
        final scheme = theme.colorScheme;
        final ratio =
            (scheme.primary.computeLuminance() + .05) /
            (scheme.surface.computeLuminance() + .05);
        expect(reduced ? 1 / ratio : ratio, greaterThan(4.5));
        expect(theme.extension<AppPalette>()!.codeBackground.a, 1);
        await tester.pumpWidget(
          InheritedProvider.value(
            value: pulse,
            child: MaterialApp(
              theme: theme,
              themeAnimationDuration: Duration.zero,
              home: MediaQuery(
                data: MediaQueryData(disableAnimations: system),
                child: Builder(
                  builder: (context) {
                    final slots = context.appComponents;
                    final motion = context.appMotion;
                    if (reduced) expect(motion, same(const AppMotion()));
                    return context.appDecoration.scaffoldBackground(
                      context,
                      child: Scaffold(
                        body: Center(
                          child: SizedBox(
                            width: 320,
                            height: 205,
                            child: slots.surface(
                              context,
                              title: 'GET',
                              code: '200',
                              child: Column(
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      slots.methodBadge(
                                        context,
                                        method: 'PATCH',
                                        small: true,
                                      ),
                                      slots.statusBadge(
                                        context,
                                        statusCode: 404,
                                      ),
                                      motion.treeDragFeedback(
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
                                    ],
                                  ),
                                  Expanded(
                                    child: slots.pendingIndicator(
                                      context,
                                      label: 'waiting',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        expect(find.text('waiting'), findsOneWidget);
        expect(find.text('folder').hitTestable(), findsOneWidget);
        expect(
          pulse.debugHasListeners,
          !reduced && !system && entry.key != kWindows95ThemeId,
        );
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.binding.hasScheduledFrame, !reduced && !system);
        expect(tester.takeException(), isNull);
      }

      await show(reduced: true);
      await show();
      await tester.tap(find.text('folder'));
      expect(taps, 1);
      await show(system: true);
      await show();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(pulse.debugHasListeners, isFalse);
    });
  }

  testWidgets(
    'changing scenes keeps the same workspace and pauses in background',
    (tester) async {
      final pulse = WorkspacePulseController();
      addTearDown(pulse.dispose);
      final workspace = GlobalKey();
      State<SceneBackground>? first;
      for (final id in [
        ..._scenes.keys,
        kInterstellarThemeId,
        kSakuraThemeId,
      ]) {
        await tester.pumpWidget(
          InheritedProvider.value(
            value: pulse,
            child: MaterialApp(
              themeAnimationDuration: Duration.zero,
              theme: resolveThemeData(id, Brightness.light, isCompact: true),
              home: Builder(
                builder: (context) => context.appDecoration.scaffoldBackground(
                  context,
                  child: SizedBox(key: workspace),
                ),
              ),
            ),
          ),
        );
        final state = tester.state<State<SceneBackground>>(
          find.byType(SceneBackground),
        );
        first ??= state;
        expect(state, same(first));
        expect(workspace.currentContext, isNotNull);
        expect(pulse.debugHasListeners, id != kWindows95ThemeId);
        await tester.pump(const Duration(milliseconds: 125));
        expect(tester.takeException(), isNull);
      }
      final timeline = tester.widget<SceneTimeline>(find.byType(SceneTimeline));
      final frozen = timeline.frame.value;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(timeline.frame.value, frozen);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pump();
      expect(timeline.frame.value, frozen);
      // The clock sleeps between updates. Check the first visible
      // advance during its initial speed ramp.
      await tester.pump(const Duration(milliseconds: 200));
      expect(timeline.frame.value, greaterThan(frozen));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(pulse.debugHasListeners, isFalse);
    },
  );
}
