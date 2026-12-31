import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/shared/subtle_press.dart';
import 'package:getman/core/ui/material.dart';

void main() {
  testWidgets('a material action owns its press, release and cancellation', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SubtlePress(
              child: ElevatedButton(
                onPressed: () => taps++,
                child: const Text('Send'),
              ),
            ),
          ),
        ),
      ),
    );
    final button = find.byType(ElevatedButton);
    final position = tester.getCenter(button);
    final gesture = await tester.startGesture(position);
    await tester.pump(const Duration(milliseconds: 140));
    expect(
      find.ancestor(of: button, matching: find.byType(AnimatedScale)),
      findsNothing,
    );
    await gesture.cancel();
    expect(taps, 0);
    for (var i = 0; i < 4; i++) {
      await tester.tapAt(position);
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(taps, 4);
    expect(tester.getCenter(button), position);
  });

  testWidgets('disabling motion during a press leaves one usable action', (
    tester,
  ) async {
    var taps = 0;
    Future<void> mount({required bool disabled}) => tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: disabled),
          child: SubtlePress(
            onTap: () => taps++,
            child: const Center(child: Text('Action')),
          ),
        ),
      ),
    );
    await mount(disabled: false);
    final gesture = await tester.startGesture(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 140));
    await mount(disabled: true);
    expect(find.byType(AnimatedScale), findsNothing);
    await gesture.up();
    expect(taps, 1);
    await tester.tap(find.text('Action'));
    expect(taps, 2);
    await mount(disabled: false);
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
  });

  testWidgets('SubtlePress scales to ~0.99 on press, not a 0.95 bounce', (
    tester,
  ) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SubtlePress(
              onTap: () => tapped = true,
              child: const SizedBox(
                width: 50,
                height: 50,
                key: ValueKey('press_child'),
              ),
            ),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('press_child'))),
    );
    await tester.pump(const Duration(milliseconds: 120));
    final scaleT = tester
        .widget<AnimatedScale>(find.byType(AnimatedScale))
        .scale;
    expect(scaleT, closeTo(0.99, 0.001)); // subtle, NOT 0.95
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tapped, isTrue);
  });

  testWidgets('animate:false is a plain tap target (no AnimatedScale)', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SubtlePress(
          animate: false,
          child: SizedBox(width: 10, height: 10),
        ),
      ),
    );
    expect(find.byType(AnimatedScale), findsNothing);
  });
}
