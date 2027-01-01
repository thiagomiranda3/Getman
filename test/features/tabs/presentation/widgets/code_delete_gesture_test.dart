// Real re_editor keyboard actions. A held key is one editing gesture, while
// equally fast, independent presses must remain independently undoable.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  const back = LogicalKeyboardKey.backspace;
  const forward = LogicalKeyboardKey.delete;
  const source = 'abcdefgh';
  late CodeLineEditingController editor;
  late FocusNode focus;
  late FocusNode other;
  Future<void> mount(
    WidgetTester tester, {
    String text = source,
    int offset = 4,
    bool readOnly = false,
    VoidCallback? send,
  }) async {
    editor = createJsonCodeController()
      ..text = text
      ..selection = CodeLineSelection.collapsed(index: 0, offset: offset)
      ..clearHistory();
    focus = FocusNode();
    other = FocusNode();
    addTearDown(editor.dispose);
    addTearDown(focus.dispose);
    addTearDown(other.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: Column(
            children: [
              TextField(focusNode: other),
              Expanded(
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(
                      LogicalKeyboardKey.enter,
                      control: true,
                    ): ?send,
                  },
                  child: JsonCodeEditor(
                    controller: editor,
                    focusNode: focus,
                    readOnly: readOnly,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
  }

  Future<void> hold(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(key);
    await tester.pump();
    await tester.sendKeyRepeatEvent(key);
    await tester.sendKeyRepeatEvent(key);
    await tester.sendKeyUpEvent(key);
    await tester.pump();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // re_editor schedules an autocomplete check 50 ms after each key.
    await tester.pump(const Duration(milliseconds: 60));
  }

  testWidgets('Delete between braces removes only the following character', (
    tester,
  ) async {
    // Preserve the existing forward-only action. See the upstream test
    // difference documented in packages/re_editor/GETMAN.md.
    await mount(tester, text: 'abc{}');
    await tester.sendKeyEvent(forward);
    await tester.pump();
    expect(editor.text, 'abc{');
    expect(editor.selection.extentOffset, 4);
    editor.undo();
    expect(editor.text, 'abc{}');
    expect(editor.selection.extentOffset, 4);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  const mobile = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });
  testWidgets('a mobile physical keyboard passes the send chord through', (
    tester,
  ) async {
    var sends = 0;
    await mount(tester, send: () => sends++);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(sends, 1);
    expect(editor.text, source);
    await unmount(tester);
  }, variant: mobile);

  testWidgets('conversion keys leave mobile composition intact', (
    tester,
  ) async {
    var sends = 0;
    await mount(tester, send: () => sends++);
    editor.composing = const TextRange(start: 3, end: 4);
    await tester.pump();
    await tester.sendKeyEvent(back);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(editor.text, source);
    expect(editor.isComposing, isTrue);
    expect(sends, 0);
    await unmount(tester);
  }, variant: mobile);

  for (final key in [back, forward, LogicalKeyboardKey.enter]) {
    testWidgets('read-only mobile editor ignores ${key.keyLabel}', (
      tester,
    ) async {
      await mount(tester, readOnly: true);
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(editor.text, source);
      expect(editor.selection.extentOffset, 4);
      expect(editor.canUndo, isFalse);
      await unmount(tester);
    }, variant: mobile);
  }

  for (final (key, first, second, result) in [
    (back, 'abcefgh', 'abefgh', 'aefgh'),
    (forward, 'abcdfgh', 'abcdgh', 'abcdh'),
  ]) {
    testWidgets(
      'holding ${key.keyLabel} undoes and redoes the complete gesture',
      (tester) async {
        await mount(tester);
        await hold(tester, key);
        expect(editor.text, result);
        final changed = editor.value;
        editor.undo();
        expect(editor.text, source);
        expect(editor.selection.extentOffset, 4);
        expect(editor.canUndo, isFalse);
        editor.redo();
        expect(editor.value, changed);
        expect(editor.canRedo, isFalse);
        await unmount(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
    testWidgets('separate ${key.keyLabel} presses remain separate', (
      tester,
    ) async {
      await mount(tester);
      await tester.sendKeyEvent(key);
      await tester.sendKeyEvent(key);
      await tester.sendKeyEvent(key);
      expect(editor.text, result);
      editor.undo();
      expect(editor.text, second);
      editor.undo();
      expect(editor.text, first);
      editor.undo();
      expect(editor.text, source);
      await unmount(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  testWidgets('selection deletion is separate from later repeats', (
    tester,
  ) async {
    await mount(tester);
    editor.selection = const CodeLineSelection(
      baseIndex: 0,
      baseOffset: 6,
      extentIndex: 0,
      extentOffset: 3,
    );
    await hold(tester, back);
    expect(editor.text, 'agh');
    editor.undo();
    expect(editor.text, 'abcgh');
    editor.undo();
    expect(editor.selectedText, 'def');
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('crossing a newline leaves the join undoable', (tester) async {
    await mount(tester, text: 'first\nabc', offset: 5);
    await hold(tester, forward);
    expect(editor.text, 'firstc');
    editor.undo();
    expect(editor.text, 'firstabc');
    editor.undo();
    expect(editor.text, 'first\nabc');
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('backspacing across lines keeps each side of the join', (
    tester,
  ) async {
    await mount(tester, text: 'ab\ncd', offset: 2);
    editor.selection = const CodeLineSelection.collapsed(index: 1, offset: 2);
    await tester.sendKeyDownEvent(back);
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyRepeatEvent(back);
    }
    await tester.sendKeyUpEvent(back);
    expect(editor.text, isEmpty);
    editor.undo();
    expect(editor.text, 'ab');
    editor.undo();
    expect(editor.text, 'ab\n');
    editor.undo();
    expect(editor.text, 'ab\ncd');
    expect(editor.canUndo, isFalse);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  for (final (reason, interrupt) in <(String, WidgetTesterCallback)>[
    (
      'returning to the editor',
      (tester) async {
        other.requestFocus();
        await tester.pump();
        expect(other.hasPrimaryFocus, isTrue);
        focus.requestFocus();
        await tester.pump();
      },
    ),
    ('a long pause', (tester) => tester.pump(const Duration(seconds: 3))),
    (
      'moving away and back',
      (tester) async {
        editor
          ..moveCursorToLineEnd()
          ..selection = const CodeLineSelection.collapsed(index: 0, offset: 3);
      },
    ),
    (
      'entering and leaving composition',
      (tester) async {
        editor
          ..composing = const TextRange(start: 1, end: 3)
          ..clearComposing();
      },
    ),
  ]) {
    testWidgets('$reason starts another gesture even if the key repeats', (
      tester,
    ) async {
      await mount(tester);
      await tester.sendKeyDownEvent(back);
      await tester.pump();
      await interrupt(tester);
      await tester.sendKeyRepeatEvent(back);
      await tester.sendKeyRepeatEvent(back);
      await tester.sendKeyUpEvent(back);
      expect(editor.text, 'aefgh');
      editor.undo();
      expect(editor.text, 'abcefgh');
      await unmount(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  testWidgets('carets and opposite directions separate delete gestures', (
    tester,
  ) async {
    await mount(tester);
    await tester.sendKeyDownEvent(back);
    await tester.sendKeyEvent(forward);
    editor.moveCursorToLineEnd();
    await tester.sendKeyRepeatEvent(back);
    await tester.sendKeyRepeatEvent(back);
    await tester.sendKeyUpEvent(back);
    expect(editor.text, 'abcf');
    editor.undo();
    expect(editor.text, 'abcfgh');
    editor.undo();
    expect(editor.text, 'abcefgh');
    editor.undo();
    expect(editor.text, source);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a held delete preserves read-only content', (tester) async {
    await mount(tester, readOnly: true);
    await hold(tester, back);
    await hold(tester, forward);
    expect(editor.text, source);
    expect(editor.canUndo, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('Shift+Backspace keeps Unicode clusters and the Undo shortcut', (
    tester,
  ) async {
    const text = 'left👩🏽‍💻á🐦';
    await mount(tester, text: text, offset: text.length);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await hold(tester, back);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(editor.text, 'left');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(editor.text, text);
    expect(editor.canUndo, isFalse);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('word deletion remains owned by the editor', (tester) async {
    const text = 'one two three four';
    await mount(tester, text: text, offset: text.length);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(back);
    final first = editor.text;
    expect(first, isNot(contains('four')));
    await tester.sendKeyRepeatEvent(back);
    await tester.sendKeyUpEvent(back);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(editor.text, isNot(first));
    editor.undo();
    expect(editor.text, first);
    editor.undo();
    expect(editor.text, text);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('an intervening edit stays independent of later repeats', (
    tester,
  ) async {
    await mount(tester);
    await tester.sendKeyDownEvent(back);
    editor.replaceSelection('XY');
    await tester.sendKeyRepeatEvent(back);
    await tester.sendKeyRepeatEvent(back);
    await tester.sendKeyUpEvent(back);
    expect(editor.text, 'abcefgh');
    editor.undo();
    expect(editor.text, 'abcXYefgh');
    editor.undo();
    expect(editor.text, 'abcefgh');
    editor.undo();
    expect(editor.text, source);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a direct delete is separate even while the same key is held', (
    tester,
  ) async {
    await mount(tester);
    await tester.sendKeyDownEvent(back);
    editor.deleteBackward();
    await tester.sendKeyRepeatEvent(back);
    await tester.sendKeyRepeatEvent(back);
    await tester.sendKeyUpEvent(back);
    expect(editor.text, 'efgh');
    editor.undo();
    expect(editor.text, 'abefgh');
    editor.undo();
    expect(editor.text, 'abcefgh');
    editor.undo();
    expect(editor.text, source);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a delete in Find never reaches the document', (tester) async {
    await mount(tester);
    final finder =
        tester.widget<CodeEditor>(find.byType(CodeEditor)).findController!
          ..findMode();
    await tester.pump();
    await tester.pump();
    expect(finder.findInputFocusNode.hasPrimaryFocus, isTrue);
    await hold(tester, back);
    await hold(tester, forward);
    expect(editor.text, source);
    expect(editor.canUndo, isFalse);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('input composition keeps ownership of held keys', (tester) async {
    await mount(tester);
    editor.composing = const TextRange(start: 1, end: 4);
    await hold(tester, back);
    await hold(tester, forward);
    expect(editor.text, source);
    expect(editor.isComposing, isTrue);
    expect(editor.canUndo, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
