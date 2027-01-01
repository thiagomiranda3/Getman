import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/auris/auris_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  late CodeLineEditingController controller;
  late CodeFindController finder;
  late FocusNode before;
  late FocusNode input;
  late FocusNode after;

  Future<void> host(WidgetTester tester, {bool readOnly = false}) async {
    before = FocusNode();
    input = FocusNode();
    after = FocusNode();
    controller = createJsonCodeController()..text = 'first line';
    finder = CodeFindController(controller);
    addTearDown(() {
      finder.dispose();
      controller.dispose();
      before.dispose();
      input.dispose();
      after.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: aurisTheme(Brightness.light),
        home: Scaffold(
          body: Column(
            children: [
              TextField(focusNode: before),
              Expanded(
                child: JsonCodeEditor(
                  controller: controller,
                  findController: finder,
                  focusNode: input,
                  readOnly: readOnly,
                  autofocus: false,
                ),
              ),
              TextField(focusNode: after),
            ],
          ),
        ),
      ),
    );
    input.requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(input.hasPrimaryFocus, isTrue);
  }

  Future<void> chord(
    WidgetTester tester,
    LogicalKeyboardKey modifier,
    LogicalKeyboardKey key,
  ) async {
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(modifier);
    await tester.pump();
  }

  const f6 = LogicalKeyboardKey.f6;
  const tab = LogicalKeyboardKey.tab;
  const shift = LogicalKeyboardKey.shiftLeft;

  testWidgets('F6 and Shift+F6 leave the edit without changing its selection', (
    tester,
  ) async {
    await host(tester);
    const selection = CodeLineSelection(
      baseIndex: 0,
      baseOffset: 2,
      extentIndex: 0,
      extentOffset: 7,
    );
    controller.selection = selection;
    await tester.pump();
    await tester.sendKeyEvent(f6);
    await tester.pump();
    expect(after.hasPrimaryFocus, isTrue);
    expect(controller.selection, selection);
    await chord(tester, shift, tab);
    expect(input.hasPrimaryFocus, isTrue);
    await chord(tester, shift, f6);
    expect(before.hasPrimaryFocus, isTrue);
    expect(controller.selection, selection);
    expect(controller.text, 'first line');
    await tester.pump(const Duration(milliseconds: 150));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('keep Tab and Shift+Tab for indentation inside editable code', (
    tester,
  ) async {
    await host(tester);
    await tester.sendKeyEvent(tab);
    await tester.pump();
    expect(input.hasPrimaryFocus, isTrue);
    expect(controller.text, isNot('first line'));
    await chord(tester, shift, tab);
    expect(input.hasPrimaryFocus, isTrue);
    expect(controller.text, 'first line');
    await tester.pump(const Duration(milliseconds: 150));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('read-only code keeps plain Tab and Shift+Tab traversal', (
    tester,
  ) async {
    await host(tester, readOnly: true);
    final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
    expect(editor.showCursorWhenReadOnly ?? true, isTrue);
    await tester.sendKeyEvent(tab);
    await tester.pump();
    expect(after.hasPrimaryFocus, isTrue);
    await chord(tester, shift, tab);
    expect(input.hasPrimaryFocus, isTrue);
    await chord(tester, shift, tab);
    expect(before.hasPrimaryFocus, isTrue);
    expect(controller.text, 'first line');
    await tester.pump(const Duration(milliseconds: 150));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('composition, other chords and repeats stay out of traversal', (
    tester,
  ) async {
    await host(tester);
    controller.composing = const TextRange(start: 0, end: 1);
    await tester.pump();
    await tester.sendKeyEvent(f6);
    await tester.pump();
    await chord(tester, shift, f6);
    expect(input.hasPrimaryFocus, isTrue);
    expect(controller.isComposing, isTrue);
    controller.composing = TextRange.empty;
    for (final modifier in [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      await chord(tester, modifier, f6);
      expect(input.hasPrimaryFocus, isTrue);
    }
    await tester.sendKeyDownEvent(f6);
    await tester.pump();
    expect(after.hasPrimaryFocus, isTrue);
    input.requestFocus();
    await tester.pump();
    await tester.sendKeyRepeatEvent(f6);
    await tester.sendKeyUpEvent(f6);
    await tester.pump();
    expect(input.hasPrimaryFocus, isTrue);
    expect(controller.text, 'first line');
    await tester.pump(const Duration(milliseconds: 150));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('F6 leaves focus and the query alone when Find owns the keys', (
    tester,
  ) async {
    await host(tester);
    finder.findMode();
    await tester.pump();
    await tester.pump();
    expect(finder.findInputFocusNode.hasFocus, isTrue);
    final query = find.descendant(
      of: find.byType(JsonCodeEditor),
      matching: find.byType(EditableText),
    );
    await tester.enterText(query, 'line');
    await tester.pump();
    await tester.sendKeyEvent(f6);
    await tester.pump();
    await chord(tester, shift, f6);
    expect(finder.findInputFocusNode.hasFocus, isTrue);
    expect(tester.widget<EditableText>(query).controller.text, 'line');
    expect(controller.text, 'first line');
    finder.close();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 150));
  }, variant: TargetPlatformVariant.desktop());
}
