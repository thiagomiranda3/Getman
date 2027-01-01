import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/auris/auris_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/scripting/presentation/widgets/scripts_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/response/large_body_find_view.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  for (final editor in ['Response', 'Variables', 'Script', 'Adjacent emoji']) {
    testWidgets('$editor first paint survives an emoji at the line budget', (
      tester,
    ) async {
      final theme = aurisTheme(Brightness.light);
      final controller = switch (editor) {
        'Variables' => createJsonCodeController(
          variablesProvider: () => const {'host': 'example.invalid'},
          resolvedColor: () => theme.colorScheme.primary,
          unresolvedColor: () => theme.colorScheme.error,
        ),
        'Script' => createScriptCodeController(),
        _ => createJsonCodeController(),
      };
      addTearDown(controller.dispose);
      const edge = maxRenderedLineChars - 1;
      final text = switch (editor) {
        'Response' => 'begin ${'🐦a' * 10000} concealed',
        'Variables' => '${'"{{host}}'.padRight(edge, 'a')}🐦 concealed"',
        'Script' => '${'// '.padRight(edge, 'a')}🐦 concealed',
        _ => 'a${'🐦' * 10000} concealed',
      };
      controller.text = text;
      final focus = FocusNode();
      addTearDown(focus.dispose);
      late CodeIndicatorValueNotifier viewport;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: JsonCodeEditor(
              controller: controller,
              focusNode: focus,
              readOnly: editor == 'Response',
              wordWrap: editor != 'Script',
              autofocus: false,
              indicatorBuilder: (_, _, _, notifier) {
                viewport = notifier;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      focus.requestFocus();
      await tester.pump();
      expect(focus.hasPrimaryFocus, isTrue);
      final line = viewport.value!.paragraphs.single;
      expect(line.length, maxRenderedLineChars);
      expect(line.chunkLongText, isTrue);
      final end = line.getOffset(TextPosition(offset: line.length));
      expect(end, isNotNull);
      final hit = line.getPosition(
        end! + Offset(1, line.preferredLineHeight / 2),
      );
      // re_editor writes the hit directly into value on a tap.
      controller.value = controller.value.copyWith(
        selection: CodeLineSelection.fromPosition(position: hit),
      );
      expect(controller.selection.extentOffset, edge);
      expect(controller.text, text);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(controller.selection.extentOffset, edge + 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(controller.selection.extentOffset, edge);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(controller.selectedText, '🐦');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(controller.selection.isCollapsed, isTrue);
      expect(controller.selection.extentOffset, edge);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(controller.selectedText, '🐦');
      if (editor != 'Response') {
        controller.replaceSelection('x');
        await tester.pump();
        expect(controller.text, text.replaceRange(edge, edge + 2, 'x'));
        controller.undo();
        await tester.pump();
        expect(controller.text, text);
      }
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  testWidgets('indexed lines keep complete emoji on either side of the cut', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    for (final start in [
      maxRenderedLineChars - 2,
      maxRenderedLineChars - 1,
      maxRenderedLineChars,
    ]) {
      final text = '${'a' * start}🐦 tail';
      final original = TextSpan(text: text);
      final line = IndexedCodeLine(text, const []);
      final span = jsonHighlightSpanBuilder(
        context: tester.element(find.byType(Scaffold)),
        index: 0,
        codeLine: line,
        textSpan: original,
        style: const TextStyle(),
      );
      if (start == maxRenderedLineChars - 1) {
        final preview = span.toPlainText();
        expect(preview.length, maxRenderedLineChars + 1);
        expect(preview.substring(0, start), text.substring(0, start));
        expect(TextPainter.isHighSurrogate(preview.codeUnitAt(start)), isFalse);
      } else {
        expect(span, same(original));
      }
      expect(line.text, text);
    }
  });

  test('only a split endpoint moves, including vertical navigation', () {
    const limit = maxRenderedLineChars;
    final first = 'a' * limit;
    final next = '${'b' * (limit - 1)}🐦tail';
    final controller = createJsonCodeController()..text = '$first\n$next';
    addTearDown(controller.dispose);
    controller.selection = const CodeLineSelection.collapsed(
      index: 0,
      offset: limit,
    );
    expect(controller.selection.extentOffset, limit);
    controller.moveCursor(AxisDirection.down);
    expect(controller.selection.extentIndex, 1);
    expect(controller.selection.extentOffset, limit - 1);
    controller.selection = const CodeLineSelection(
      baseIndex: 1,
      baseOffset: limit,
      extentIndex: 0,
      extentOffset: limit,
    );
    expect(controller.selection.baseOffset, limit - 1);
    expect(controller.selection.extentOffset, limit);
    controller.replaceSelection('!');
    expect(controller.text, '$first!🐦tail');
    controller.undo();
    expect(controller.text, '$first\n$next');
  });

  test('a live composition keeps its selection until the IME releases it', () {
    const limit = maxRenderedLineChars;
    final controller = createJsonCodeController()
      ..text = '${'x' * (limit - 1)}🐦 tail';
    addTearDown(controller.dispose);
    final lines = controller.codeLines;
    const composing = TextRange(start: limit - 1, end: limit + 1);
    controller.value = controller.value.copyWith(
      composing: composing,
      selection: const CodeLineSelection.collapsed(index: 0, offset: limit),
    );
    expect(controller.composing, composing);
    expect(controller.selection.extentOffset, limit);
    controller.clearComposing();
    expect(controller.selection.extentOffset, limit - 1);
    expect(controller.codeLines, same(lines));
  });

  for (final readOnly in [false, true]) {
    testWidgets(
      'Escape closes only Find and restores its editor, readOnly $readOnly',
      (tester) async {
        final document = createJsonCodeController()..text = 'abc';
        final focus = FocusNode();
        addTearDown(document.dispose);
        addTearDown(focus.dispose);
        var exits = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: aurisTheme(Brightness.light),
            home: Scaffold(
              body: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape): () =>
                      exits++,
                },
                child: JsonCodeEditor(
                  controller: document,
                  focusNode: focus,
                  readOnly: readOnly,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(focus.hasPrimaryFocus, isTrue);
        final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
        final finder = editor.findController!..findMode();
        await tester.pump();
        await tester.pump();
        expect(finder.findInputFocusNode.hasPrimaryFocus, isTrue);
        await tester.showKeyboard(find.byType(TextField));
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: '文字',
            selection: TextSelection.collapsed(offset: 2),
            composing: TextRange(start: 0, end: 2),
          ),
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(
          (
            finder.value != null,
            finder.findInputFocusNode.hasPrimaryFocus,
            exits,
          ),
          (true, true, 0),
        );
        await tester.enterText(find.byType(TextField), 'a');
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          (finder.value == null, focus.hasPrimaryFocus, exits),
          (true, true, 0),
        );
        expect(document.text, 'abc');
        expect(find.byType(TextField), findsNothing);
      },
    );
  }

  testWidgets(
    'find searches beyond the preview and restores complete editing',
    (tester) async {
      final text = 'begin ${'🐦a' * 10000} needle';
      final controller = createJsonCodeController()..text = text;
      final finder = CodeFindController(controller);
      addTearDown(finder.dispose);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: aurisTheme(Brightness.light),
          home: Scaffold(
            body: JsonCodeEditor(
              controller: controller,
              findController: finder,
              autofocus: false,
            ),
          ),
        ),
      );
      finder.findMode();
      await tester.pump();
      expect(find.byType(LargeBodyFindView), findsOneWidget);
      expect(
        find.byKey(const ValueKey('large_find_field')).hitTestable(),
        findsOneWidget,
      );
      // No re_editor viewport may remain to lay out the unbounded line.
      expect(find.byType(CodeEditor), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('large_find_field')),
        'needle',
      );
      await tester.pump(const Duration(milliseconds: 200));
      for (var i = 0; i < 500 && find.text('1/1').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(find.text('1/1'), findsOneWidget);
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey('large_find_window_text')),
            )
            .textSpan!
            .toPlainText(),
        contains('needle'),
      );
      expect(controller.text, text);
      await tester.tap(find.byKey(const ValueKey('large_find_close')));
      await tester.pump();
      expect(find.byType(CodeEditor), findsOneWidget);
      controller.selectAll();
      expect(controller.selectedText, text);
      final messages = tester.binding.defaultBinaryMessenger;
      String? copied;
      messages.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messages.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await controller.copy();
      expect(copied, text);
      // An enormous selection must not become a huge find TextField.
      finder.findMode();
      await tester.pump();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('large_find_field')))
            .controller!
            .text,
        isEmpty,
      );
      // Model replacement while find is open must show the new document.
      controller.text = 'replacement';
      await tester.pump();
      expect(find.byType(CodeEditor), findsOneWidget);
      expect(controller.text, 'replacement');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('render budget preserves the complete editable document', (
    tester,
  ) async {
    // docs/PERFORMANCE.md records the unbounded-line layout stall. The
    // rendering budget must never become a request-content limit.
    final text = 'a' * (maxRenderedLineChars + 1000);
    final controller = createJsonCodeController()..text = text;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: aurisTheme(Brightness.light),
        home: Scaffold(
          body: JsonCodeEditor(controller: controller, autofocus: false),
        ),
      ),
    );
    final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
    expect(editor.maxLengthSingleLineRendering, maxRenderedLineChars);
    expect(controller.text, text);
    controller.selectAll();
    expect(controller.selectedText, text);
  });

  testWidgets('cursor color uses colorScheme.primary, visible in AURIS dark', (
    tester,
  ) async {
    final controller = createJsonCodeController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);

    final theme = aurisTheme(Brightness.dark);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: JsonCodeEditor(
            controller: controller,
            autofocus: false,
            focusNode: focus,
          ),
        ),
      ),
    );

    focus.requestFocus();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
    final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
    // Regression: previously used theme.primaryColor, which in AURIS dark is
    // the near-black surface default (the kit never sets primaryColor), so
    // the caret vanished against the dark code background.
    // colorScheme.primary is the real (bright) brand accent.
    expect(editor.style!.cursorColor, theme.colorScheme.primary);
    expect(editor.style!.cursorColor, isNot(theme.primaryColor));
    // The mobile cursor starts painting 100 ms after focus.
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      find.byType(CodeEditorTapRegion),
      paints..rrect(color: theme.colorScheme.primary),
    );
  });
}
