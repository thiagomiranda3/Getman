// re_editor caches the platform on first access. Register these checks in
// separate test suites so each map runs in its own VM isolate or browser page.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/main.dart';
import 'package:re_editor/re_editor.dart';

typedef _Chord = (LogicalKeyboardKey, bool, bool, bool, bool);

// Compare physical chords, regardless of each action's repeat policy.
_Chord _chord(SingleActivator a) =>
    (a.trigger, a.control, a.meta, a.shift, a.alt);

void checkEditorShortcuts(TargetPlatform platform) {
  const builder = AppCodeShortcutsActivatorsBuilder();
  const defaults = DefaultCodeShortcutsActivatorsBuilder();
  final mac = platform == TargetPlatform.macOS;
  final modifier = mac ? LogicalKeyboardKey.meta : LogicalKeyboardKey.control;
  final primary = mac ? 'Cmd' : 'Ctrl';

  group('$primary shortcuts', () {
    setUp(() => debugDefaultTargetPlatformOverride = platform);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('save reaches the app', () {
      expect(builder.build(CodeShortcutType.save), isNull);
    });

    for (final type in [
      CodeShortcutType.copy,
      CodeShortcutType.multiLineComment,
    ]) {
      test('keeps ${type.name} intact', () {
        final original = defaults.build(type);
        expect(original, isNotEmpty);
        expect(builder.build(type), equals(original));
      });
    }

    for (final (type, key) in [
      (CodeShortcutType.singleLineComment, LogicalKeyboardKey.slash),
      (CodeShortcutType.lineSelect, LogicalKeyboardKey.keyL),
    ]) {
      test('leaves ${key.keyLabel} to the app instead of ${type.name}', () {
        // Verify the active platform, including the package default that
        // would consume the app command if the override were removed.
        expect(
          defaults.build(type)!.whereType<SingleActivator>().map(_chord),
          contains((key, !mac, mac, false, false)),
        );
        expect(builder.build(type), isNull);
      });
    }

    for (final enter in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
    ]) {
      test('preserves newline variants of ${enter.debugName}', () {
        const type = CodeShortcutType.newLine;
        final original = defaults
            .build(type)!
            .whereType<SingleActivator>()
            .map(_chord);
        final send = (enter, !mac, mac, false, false);
        expect(original, contains(send));
        final current = builder
            .build(type)!
            .whereType<SingleActivator>()
            .map(_chord);
        expect(current, isNot(contains(send)));
        expect(current, contains((enter, false, false, false, false)));
        expect(current, contains((enter, false, false, true, false)));
        expect(current, contains((enter, !mac, mac, true, false)));
      });
    }

    test('editor chords do not collide with either application map', () {
      final app = {
        for (final useMeta in [true, false])
          for (final key in buildAppShortcuts(
            useMeta: useMeta,
          ).keys.whereType<SingleActivator>())
            _chord(key),
      };
      final editor = {
        for (final type in CodeShortcutType.values)
          for (final key in builder.build(type) ?? const <ShortcutActivator>[])
            if (key is SingleActivator) _chord(key),
      };
      expect(editor, isNotEmpty);
      expect(editor.intersection(app), isEmpty);
    });
  });

  testWidgets('$primary+C, X and V exchange one selected range', (
    tester,
  ) async {
    final controller = createJsonCodeController()..text = 'sample';
    addTearDown(controller.dispose);
    final messages = tester.binding.defaultBinaryMessenger;
    final writes = <String>[];
    messages.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        writes.add((call.arguments as Map)['text'] as String);
      }
      return call.method == 'Clipboard.getData' ? {'text': writes.last} : null;
    });
    addTearDown(
      () => messages.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: resolveTheme('classic')(Brightness.light, isCompact: false),
        home: Scaffold(body: JsonCodeEditor(controller: controller)),
      ),
    );
    await tester.tap(find.byType(JsonCodeEditor));
    await tester.pump(Duration.zero);
    controller.selectAll();
    Future<void> invoke(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
    }

    await invoke(LogicalKeyboardKey.keyC);
    expect(writes, ['sample']);
    expect(controller.selectedText, 'sample');
    await invoke(LogicalKeyboardKey.keyX);
    expect(writes, ['sample', 'sample']);
    expect(controller.text, isEmpty);
    await invoke(LogicalKeyboardKey.keyV);
    expect(controller.text, 'sample');
    expect(find.byType(SnackBar), findsNothing);
  }, variant: TargetPlatformVariant.only(platform));

  for (final enter in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  ]) {
    // Flutter's Windows test driver cannot encode a distinct numpad
    // Enter. Linux exercises the same Control bindings with a real key
    // sequence. The Windows map is checked above for both Enter keys.
    final target = !mac && enter == LogicalKeyboardKey.numpadEnter
        ? TargetPlatform.linux
        : platform;
    testWidgets(
      '$primary+${enter.debugName} sends once, plain press inserts a line',
      (tester) async {
        final controller = createJsonCodeController();
        addTearDown(controller.dispose);
        var sends = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: resolveTheme('classic')(Brightness.light, isCompact: false),
            home: Shortcuts(
              shortcuts: buildAppShortcuts(useMeta: mac),
              child: Actions(
                actions: {
                  SendRequestIntent: CallbackAction<SendRequestIntent>(
                    onInvoke: (_) {
                      sends++;
                      return null;
                    },
                  ),
                },
                child: Scaffold(body: JsonCodeEditor(controller: controller)),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byType(JsonCodeEditor));
        await tester.pumpAndSettle();

        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyDownEvent(enter);
        await tester.sendKeyRepeatEvent(enter);
        await tester.sendKeyUpEvent(enter);
        await tester.sendKeyUpEvent(modifier);
        await tester.pump();
        expect(sends, 1);
        expect(controller.text, isEmpty);

        await tester.sendKeyEvent(enter);
        await tester.pump();
        expect(sends, 1);
        expect(controller.text, '\n');
        // The editor synchronizes composing state shortly after a line break.
        await tester.pumpAndSettle();
        expect(sends, 1);
        expect(controller.text, '\n');
      },
      variant: TargetPlatformVariant.only(target),
    );
  }
}
