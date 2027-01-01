// Exercise the real painter, workspace and input pipeline together. The
// clock must never rebuild or replace the user's editor while it is quiet.
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/motion/ambient_motion.dart';
import 'package:getman/core/theme/motion/workspace_pulse_controller.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_background.dart';
import 'package:getman/core/ui/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:re_editor/re_editor.dart';

class _Probe extends SceneArt {
  int paints = 0;
  double time = 0;
  Offset look = Offset.zero;

  @override
  void landscape(SceneCanvas pen) {
    paints++;
    time = pen.seconds;
    look = pen.pointer;
  }

  @override
  void pending(SceneCanvas pen) {}
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  late WorkspacePulseController pulse;
  late _Probe art;
  setUp(() {
    pulse = WorkspacePulseController();
    addTearDown(pulse.dispose);
    art = _Probe();
  });

  Future<void> mount(
    WidgetTester tester, {
    bool visible = true,
    Widget child = const SizedBox.expand(),
  }) async {
    await tester.pumpWidget(
      InheritedProvider.value(
        value: pulse,
        child: MaterialApp(
          home: Offstage(
            offstage: !visible,
            child: TickerMode(
              enabled: visible,
              child: SceneBackground(art: art, animate: true, child: child),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('every 50 ms sample advances through the minute boundary', (
    tester,
  ) async {
    await mount(tester);
    await tester.pump(const Duration(milliseconds: 59950));
    expect(art.time, 59.95);
    await tester.pump(const Duration(milliseconds: 50));
    expect(art.time, 0);
    await tester.pump(const Duration(milliseconds: 50));
    expect(art.time, .05);
  });

  testWidgets('an idle wait releases parallax on the next display refresh', (
    tester,
  ) async {
    tester.view.display.refreshRate = 120;
    addTearDown(tester.view.display.resetRefreshRate);
    Future<(Offset, double)> firstMove({required bool paced}) async {
      late AmbientFrame frame;
      await tester.pumpWidget(
        InheritedProvider.value(
          value: pulse,
          child: MaterialApp(
            home: AmbientMotion(
              animate: true,
              paceIdleFrames: paced,
              builder: (clock, child) {
                frame = clock!;
                return child;
              },
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 59950));
      expect(frame.value, 1199);
      expect(frame.idle.value, 1);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(400, 300));
      await tester.pump(const Duration(microseconds: 8333));
      await tester.pump(const Duration(microseconds: 8333));
      expect(tester.binding.hasScheduledFrame, !paced);
      await mouse.moveTo(const Offset(700, 300));
      expect(tester.binding.hasScheduledFrame, isTrue);
      // At 120 Hz the third refresh lasts 8334 µs, even after skipping two.
      await tester.pump(const Duration(microseconds: 8334));
      final first = (frame.signals.pointer.value, frame.idle.value);
      expect(frame.signals.pointer.value.dx, inExclusiveRange(.54, .55));
      expect(frame.idle.value, inExclusiveRange(.95, 1));
      expect(frame.value, 1199);
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pump(const Duration(milliseconds: 25));
      expect(frame.value, 0);
      expect(frame.signals.pointer.value.dx, greaterThan(.58));
      await mouse.removePointer();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 50));
      expect(frame.signals.pointer.value, const Offset(.5, .5));
      expect(tester.binding.hasScheduledFrame, !paced);

      final paused = frame.value;
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pump(const Duration(milliseconds: 1900));
      expect(frame.value, paused);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(milliseconds: 100));
      expect(frame.value, paused);
      await tester.pump(const Duration(milliseconds: 400));
      expect(frame.value, paused + 5, reason: '250 ms at ramped speed');
      await tester.pumpWidget(const SizedBox.shrink());
      return first;
    }

    final unpaced = await firstMove(paced: false);
    expect(await firstMove(paced: true), unpaced);
  });

  testWidgets('typing and repeated sends suspend only the decoration', (
    tester,
  ) async {
    var keys = 0;
    var builds = 0;
    await mount(
      tester,
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent) keys++;
          return KeyEventResult.handled;
        },
        child: Builder(
          builder: (context) {
            builds++;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    final time = art.time;
    final initial = builds;
    final paints = art.paints;
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds: 1200));
    expect(keys, 4);
    expect(art.paints, paints);
    expect(builds, initial);
    expect(pulse.debugHasListeners, isFalse);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(art.time, time, reason: 'no catch-up on the first returning frame');
    await tester.pump(const Duration(milliseconds: 250));
    expect(art.time - time, inExclusiveRange(0, .2));
    await tester.pump(const Duration(seconds: 1));
    expect(art.time, greaterThan(time + .5));
    expect(pulse.debugHasListeners, isTrue);
  });

  testWidgets('IME input and selection changes quiet the focused editor', (
    tester,
  ) async {
    final field = TextEditingController();
    addTearDown(field.dispose);
    await mount(
      tester,
      child: Material(child: TextField(controller: field)),
    );
    await tester.showKeyboard(find.byType(TextField));
    await tester.pump(const Duration(seconds: 3));
    final time = art.time;
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'café',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 3, end: 4),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1200));
    field.selection = const TextSelection(baseOffset: 0, extentOffset: 3);
    await tester.pump(const Duration(milliseconds: 1200));
    expect(field.selection.textInside(field.text), 'caf');
    expect(art.time, time);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 600));
    expect(art.time, greaterThan(time));
  });

  testWidgets('a focused field can move into a newly animated workspace', (
    tester,
  ) async {
    final editor = Material(key: GlobalKey(), child: const TextField());
    await tester.pumpWidget(MaterialApp(home: editor));
    await tester.enterText(find.byType(TextField), 'items');
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: SceneBackground(art: art, animate: true, child: editor),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('items'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'items/42');
    final time = art.time;
    await tester.pump(const Duration(milliseconds: 500));
    expect(art.time, time);
  });

  testWidgets('only the focused code editor quiets composition and selection', (
    tester,
  ) async {
    final editor = CodeLineEditingController();
    final focus = FocusNode();
    addTearDown(editor.dispose);
    addTearDown(focus.dispose);
    await mount(
      tester,
      child: Material(
        child: CodeEditor(controller: editor, focusNode: focus),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 500));
    expect(focus.hasFocus, isTrue);
    final time = art.time;
    // re_editor applies platform input deltas through edit(), including
    // composing text that has never generated a hardware key event.
    editor.edit(
      const TextEditingValue(
        text: 'café',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 3, end: 4),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1100));
    editor.selectAll();
    await tester.pump(const Duration(milliseconds: 1100));
    expect(editor.selectedText, 'café');
    expect(art.time, time);
    focus.unfocus();
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 600));
    final resumed = art.time;
    expect(resumed, greaterThan(time));
    editor.cancelSelection();
    await tester.pump(const Duration(milliseconds: 500));
    expect(art.time, greaterThan(resumed));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('selection, scrolling and clicks do not move the background', (
    tester,
  ) async {
    var taps = 0;
    await mount(
      tester,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => taps++,
        child: const SizedBox.expand(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    final paints = art.paints;
    const position = Offset(320, 100);
    final mouse = await tester.startGesture(
      position,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveTo(const Offset(640, 100));
    await tester.pump(const Duration(seconds: 4));
    expect(art.paints, paints);
    await mouse.cancel();
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.sendEventToBinding(
      const PointerScrollEvent(position: position, scrollDelta: Offset(0, 30)),
    );
    await tester.pump(const Duration(milliseconds: 1200));
    expect(art.paints, paints);
    for (var i = 0; i < 3; i++) {
      final click = await tester.startGesture(
        position,
        kind: PointerDeviceKind.mouse,
      );
      await click.up();
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(taps, 3);
    expect(art.paints, paints);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(art.paints, greaterThan(paints));
  });

  testWidgets('coalesces fast pointer events, eases and recenters on exit', (
    tester,
  ) async {
    await mount(tester);
    final origin = art.look;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: origin);
    final paints = art.paints;
    for (var x = 430; x <= 760; x += 10) {
      await mouse.moveTo(Offset(x.toDouble(), origin.dy));
    }
    expect(art.paints, paints);
    await tester.pump(const Duration(milliseconds: 50));
    expect(art.paints, paints + 1);
    expect(art.look.dx, inExclusiveRange(origin.dx, 750));
    await tester.pump(const Duration(milliseconds: 500));
    expect(art.look.dx, closeTo(760, 1));
    await mouse.removePointer();
    await tester.pump(const Duration(milliseconds: 500));
    expect(art.look.dx, closeTo(origin.dx, 1));
  });

  testWidgets('pointer smoothing cannot raise the landscape frame budget', (
    tester,
  ) async {
    await mount(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: art.look);
    final before = art.paints;
    for (var i = 0; i < 100; i++) {
      await mouse.moveTo(Offset(400 + i.toDouble(), 300));
      await tester.pump(const Duration(milliseconds: 5));
    }
    expect(art.paints - before, 10);
    await mouse.removePointer();
  });

  testWidgets('moving after idle wakes the scene without a brightness step', (
    tester,
  ) async {
    await mount(tester);
    final frame =
        tester.widget<SceneTimeline>(find.byType(SceneTimeline)).frame
            as AmbientFrame;
    await tester.pump(const Duration(seconds: 30));
    expect(frame.idle.value, 1);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: art.look);
    await mouse.moveTo(const Offset(410, 310));
    expect(pulse.idleFactor, 0);
    await tester.pump(const Duration(milliseconds: 50));
    expect(frame.idle.value, inExclusiveRange(.5, 1));
    await tester.pump(const Duration(milliseconds: 750));
    expect(frame.idle.value, lessThan(.05));
    await mouse.removePointer();
  });

  testWidgets('glass contact ends on drag and touch leaves parallax still', (
    tester,
  ) async {
    late AmbientFrame light;
    await tester.pumpWidget(
      InheritedProvider.value(
        value: pulse,
        child: MaterialApp(
          home: AmbientMotion(
            animate: true,
            period: Duration.zero,
            builder: (frame, child) {
              light = frame!;
              return child;
            },
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    final mouse = await tester.startGesture(
      const Offset(590, 340),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(light.contact, greaterThan(0));
    await mouse.moveTo(const Offset(680, 340));
    expect(light.contact, 0);
    await tester.pump(const Duration(seconds: 4));
    expect(tester.binding.hasScheduledFrame, isFalse);
    await mouse.up();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.binding.hasScheduledFrame, isFalse);
    final position = light.signals.pointer.value;
    pulse.tick();
    final finger = await tester.createGesture();
    await finger.down(
      const Offset(50, 40),
      timeStamp: const Duration(seconds: 8),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(light.contact, greaterThan(0));
    expect(light.light, const Offset(50 / 800, 40 / 600));
    expect(light.signals.pointer.value, position);
    await finger.up();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 20));
    expect(light.light, position);
  });

  testWidgets('inactive windows and muted tabs release pulse and freeze time', (
    tester,
  ) async {
    final binding = tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    await mount(tester);
    expect(pulse.debugHasListeners, isFalse);
    expect(binding.hasScheduledFrame, isFalse);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(art.time, greaterThan(0));
    final time = art.time;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 5));
    expect(pulse.debugHasListeners, isFalse);
    expect(art.time, time);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await mount(tester, visible: false);
    expect(pulse.debugHasListeners, isFalse);
    await tester.pump(const Duration(seconds: 7));
    await mount(tester);
    expect(art.time, time);
    expect(pulse.debugHasListeners, isTrue);
    await tester.pump(const Duration(milliseconds: 600));
    expect(art.time, greaterThan(time));
  });

  testWidgets('only the workspace view losing focus suspends motion', (
    tester,
  ) async {
    void focus(int id, ui.ViewFocusState state) {
      tester.binding.handleViewFocusChanged(
        ui.ViewFocusEvent(
          viewId: id,
          state: state,
          direction: ui.ViewFocusDirection.undefined,
        ),
      );
    }

    await mount(tester);
    final id = tester.view.viewId;
    focus(id + 1, ui.ViewFocusState.unfocused);
    await tester.pump(const Duration(milliseconds: 500));
    expect(art.time, .5);
    focus(id, ui.ViewFocusState.unfocused);
    await tester.pump(const Duration(seconds: 2));
    expect(art.time, .5);
    expect(pulse.debugHasListeners, isFalse);
    focus(id, ui.ViewFocusState.focused);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(art.time, greaterThan(.5));
  });

  for (final id in [
    kBrutalistThemeId,
    kAurisThemeId,
    kRpgThemeId,
    kGlassThemeId,
    kMatrixThemeId,
    kOutrunThemeId,
  ]) {
    testWidgets('$id observes window and system motion without losing state', (
      tester,
    ) async {
      Future<void> show({bool system = false, bool reduced = false}) async {
        await tester.pumpWidget(
          InheritedProvider.value(
            value: pulse,
            child: MaterialApp(
              themeAnimationDuration: Duration.zero,
              theme: resolveThemeData(
                id,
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
                        child: const Focus(child: SizedBox.expand()),
                      ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 350));
      }

      final binding = tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(
        () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      await show();
      expect(pulse.debugHasListeners, isFalse);
      expect(binding.hasScheduledFrame, isFalse);
      final workspace = tester.state(find.byType(Focus).last);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(pulse.debugHasListeners, isTrue);
      await show(system: true);
      expect(pulse.debugHasListeners, isFalse);
      expect(binding.hasScheduledFrame, isFalse);
      expect(tester.state(find.byType(Focus).last), same(workspace));
      await show(reduced: true);
      expect(pulse.debugHasListeners, isFalse);
      expect(binding.hasScheduledFrame, isFalse);
      expect(tester.state(find.byType(Focus).last), same(workspace));
      await show();
      expect(pulse.debugHasListeners, isTrue);
      expect(tester.state(find.byType(Focus).last), same(workspace));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(pulse.debugHasListeners, isFalse);
    });
  }
}
