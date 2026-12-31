import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/splitter.dart';

void main() {
  Future<void> pumpSplitter(
    WidgetTester tester, {
    required bool isVertical,
    required ValueChanged<double> onUpdate,
    VoidCallback? onEnd,
    VoidCallback? onCancel,
    VoidCallback? onDoubleTap,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              height: 400,
              child: Splitter(
                isVertical: isVertical,
                onUpdate: onUpdate,
                onEnd: onEnd,
                onCancel: onCancel,
                onDoubleTap: onDoubleTap,
              ),
            ),
          ),
        ),
      ),
    );
  }

  for (final vertical in [false, true]) {
    testWidgets('Escape rolls back a drag once (vertical=$vertical)', (
      tester,
    ) async {
      var updates = 0;
      var commits = 0;
      var canceled = 0;
      await pumpSplitter(
        tester,
        isVertical: vertical,
        onUpdate: (_) => updates++,
        onEnd: () => commits++,
        onCancel: () => canceled++,
      );
      final origin = tester.getCenter(find.byType(Splitter));
      final movement = vertical ? const Offset(0, 23) : const Offset(23, 0);
      final drag = await tester.startGesture(
        origin,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(movement);
      await tester.pump();
      expect(updates, greaterThan(0));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(canceled, 1);
      final count = updates;
      await drag.moveBy(movement);
      await drag.up();
      await tester.pump();
      expect(updates, count);
      expect(commits, 0);
      await tester.drag(find.byType(Splitter), movement);
      await tester.pump();
      expect(commits, 1);
    });

    testWidgets('keyboard adjusts only the resize axis (vertical=$vertical)', (
      tester,
    ) async {
      var delta = 0.0;
      var commits = 0;
      await pumpSplitter(
        tester,
        isVertical: vertical,
        onUpdate: (d) => delta += d,
        onEnd: () => commits++,
      );
      final key = vertical
          ? LogicalKeyboardKey.arrowDown
          : LogicalKeyboardKey.arrowRight;
      final other = vertical
          ? LogicalKeyboardKey.arrowRight
          : LogicalKeyboardKey.arrowDown;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(key);
      expect(delta, greaterThan(0));
      expect(commits, 1);
      await tester.sendKeyEvent(other);
      expect(commits, 1);
    });
  }

  testWidgets('Enter invokes the focused divider reset without modifiers', (
    tester,
  ) async {
    var resets = 0;
    await pumpSplitter(
      tester,
      isVertical: false,
      onUpdate: (_) {},
      onDoubleTap: () => resets++,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(resets, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(resets, 1);
  });

  testWidgets('a pointer cancel rolls back an already moving drag', (
    tester,
  ) async {
    var canceled = 0;
    var committed = 0;
    await pumpSplitter(
      tester,
      isVertical: false,
      onUpdate: (_) {},
      onEnd: () => committed++,
      onCancel: () => canceled++,
    );
    final drag = await tester.startGesture(
      tester.getCenter(find.byType(Splitter)),
    );
    await drag.moveBy(const Offset(40, 0));
    await tester.pump();
    await drag.cancel();
    await tester.pump();
    expect(canceled, 1);
    expect(committed, 0);
  });

  testWidgets('horizontal: onUpdate fires with non-zero dx on drag', (
    tester,
  ) async {
    final deltas = <double>[];
    await pumpSplitter(tester, isVertical: false, onUpdate: deltas.add);

    await tester.drag(find.byType(Splitter), const Offset(20, 0));
    await tester.pump();

    expect(deltas, isNotEmpty);
    expect(deltas.any((d) => d != 0), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('vertical: onUpdate fires with non-zero dy on drag', (
    tester,
  ) async {
    final deltas = <double>[];
    await pumpSplitter(tester, isVertical: true, onUpdate: deltas.add);

    await tester.drag(find.byType(Splitter), const Offset(0, 20));
    await tester.pump();

    expect(deltas, isNotEmpty);
    expect(deltas.any((d) => d != 0), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('onEnd fires when drag ends', (tester) async {
    var endCount = 0;
    await pumpSplitter(
      tester,
      isVertical: false,
      onUpdate: (_) {},
      onEnd: () => endCount++,
    );

    await tester.drag(find.byType(Splitter), const Offset(15, 0));
    await tester.pump();

    expect(endCount, 1);
  });

  testWidgets(
    'onPanCancel is wired to commit via onEnd (the sole-member arena would '
    'otherwise sweep a pointer-down straight to onPanEnd, masking a missing '
    'cancel path)',
    (tester) async {
      var endCount = 0;
      await pumpSplitter(
        tester,
        isVertical: false,
        onUpdate: (_) {},
        onEnd: () => endCount++,
      );

      final gestureDetector = tester.widget<GestureDetector>(
        find.descendant(
          of: find.byType(Splitter),
          matching: find.byType(GestureDetector),
        ),
      );

      expect(
        gestureDetector.onPanCancel,
        isNotNull,
        reason: 'a mid-drag PointerCancelEvent must still commit the override',
      );
      gestureDetector.onPanCancel!();
      expect(endCount, 1);
    },
  );

  testWidgets(
    'a real gesture cancel while contested by a competing drag recognizer '
    'still commits (onPanCancel → onEnd)',
    (tester) async {
      var endCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: Scaffold(
            // The outer horizontal-drag recognizer keeps the gesture arena
            // contested, so the Splitter's pan stays "possible"; a cancel then
            // resolves to onPanCancel rather than being swept to onPanEnd.
            body: GestureDetector(
              onHorizontalDragUpdate: (_) {},
              child: Center(
                child: SizedBox(
                  width: 400,
                  height: 400,
                  child: Splitter(
                    isVertical: false,
                    onUpdate: (_) {},
                    onEnd: () => endCount++,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(Splitter)),
      );
      await tester.pump();
      await gesture.cancel();
      await tester.pump();

      expect(endCount, 1);
    },
  );

  testWidgets('lays out without overflow in horizontal configuration', (
    tester,
  ) async {
    await pumpSplitter(tester, isVertical: false, onUpdate: (_) {});

    expect(tester.takeException(), isNull);
    expect(find.byType(Splitter), findsOneWidget);
  });

  testWidgets('lays out without overflow in vertical configuration', (
    tester,
  ) async {
    await pumpSplitter(tester, isVertical: true, onUpdate: (_) {});

    expect(tester.takeException(), isNull);
    expect(find.byType(Splitter), findsOneWidget);
  });
}
