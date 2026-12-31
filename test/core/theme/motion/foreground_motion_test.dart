// Pending feedback stays legible without a running clock when the workspace
// is out of view. Foreground art must not subscribe from muted tabs either.
import 'package:auris/auris_widgets.dart' show AurisProgressBar;
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/theme/themes/axiom/axiom_scene.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';

Future<void> _pending(
  WidgetTester tester,
  String id, {
  bool system = false,
  bool reduced = false,
  bool muted = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      themeAnimationDuration: Duration.zero,
      theme: resolveThemeData(
        id,
        Brightness.dark,
        isCompact: false,
        reduceEffects: reduced,
      ),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: system),
        child: TickerMode(
          enabled: !muted,
          child: Builder(
            builder: (context) => context.appComponents.pendingIndicator(
              context,
              label: 'Waiting',
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final id in [
    kClassicThemeId,
    kBrutalistThemeId,
    kAurisThemeId,
    kGlassThemeId,
    kRpgThemeId,
    kDraculaThemeId,
    kMatrixThemeId,
    kOutrunThemeId,
  ]) {
    testWidgets('$id pending art stops out of view or with motion disabled', (
      tester,
    ) async {
      final binding = tester.binding;
      addTearDown(
        () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      await _pending(tester, id);
      await tester.pump(const Duration(milliseconds: 300));
      expect(binding.hasScheduledFrame, isTrue);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(binding.hasScheduledFrame, isFalse, reason: 'inactive');
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(binding.hasScheduledFrame, isTrue, reason: 'resumed');
      await _pending(tester, id, muted: true);
      expect(binding.hasScheduledFrame, isFalse, reason: 'muted');
      await _pending(tester, id, system: true);
      expect(binding.hasScheduledFrame, isFalse, reason: 'system preference');
      await _pending(tester, id, reduced: true);
      expect(binding.hasScheduledFrame, isFalse, reason: 'theme preference');
      await _pending(tester, id);
      expect(binding.hasScheduledFrame, isTrue, reason: 'restored');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('AURIS sweeps back without snapping from full to empty', (
    tester,
  ) async {
    await _pending(tester, kAurisThemeId);
    double fill() =>
        tester.widget<AurisProgressBar>(find.byType(AurisProgressBar)).value;
    var previous = fill();
    var rising = false;
    var falling = false;
    for (var step = 0; step < 30; step++) {
      await tester.pump(const Duration(milliseconds: 100));
      final value = fill();
      expect((value - previous).abs(), lessThan(.2));
      rising |= value > previous;
      falling |= value < previous;
      previous = value;
    }
    expect(rising && falling, isTrue);
    expect(find.text('WAITING'), findsOneWidget);
  });

  testWidgets('a muted response tab releases the shared scene clock', (
    tester,
  ) async {
    Future<void> mount({required bool visible}) => tester.pumpWidget(
      MaterialApp(
        theme: resolveThemeData(
          kAxiomThemeId,
          Brightness.dark,
          isCompact: false,
        ),
        home: Builder(
          builder: (context) => context.appDecoration.scaffoldBackground(
            context,
            child: TickerMode(
              enabled: visible,
              child: const AxiomInstrument(
                available: Size(320, 240),
                reduced: false,
              ),
            ),
          ),
        ),
      ),
    );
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
    await mount(visible: true);
    final timeline = painter().timeline!;
    await mount(visible: false);
    expect(painter().timeline, isNull);
    final first = timeline.frame.value;
    await tester.pump(const Duration(milliseconds: 300));
    expect(timeline.frame.value, greaterThan(first));
    await mount(visible: true);
    expect(painter().timeline!.frame, same(timeline.frame));
  });

  testWidgets('Axiom changing projection preserves editor, focus and caret', (
    tester,
  ) async {
    Future<void> mount({double width = 800, bool reduced = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: resolveThemeData(
            kAxiomThemeId,
            Brightness.dark,
            isCompact: false,
          ),
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 600),
              disableAnimations: reduced,
            ),
            child: Builder(
              builder: (context) => context.appDecoration.scaffoldBackground(
                context,
                child: context.appComponents.surface(
                  context,
                  child: const Material(child: TextField()),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await mount();
    await tester.enterText(find.byType(TextField), 'items/42');
    final editor = tester.state<EditableTextState>(find.byType(EditableText));
    const selection = TextSelection(baseOffset: 2, extentOffset: 5);
    editor.widget.controller.selection = selection;
    await tester.pump();
    void expectSelection() {
      final current = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      expect(current, same(editor));
      expect(current.widget.focusNode.hasFocus, isTrue);
      expect(current.widget.controller.text, 'items/42');
      expect(current.widget.controller.selection, selection);
    }

    await mount(width: 680);
    expectSelection();
    await mount();
    expectSelection();
    await mount(reduced: true);
    expectSelection();
    await mount();
    expectSelection();
  });
}
