// The delayed re_editor mobile blink must never paint an insertion caret in
// a document after typing focus has already moved elsewhere.
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/features/scripting/presentation/widgets/scripts_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/body_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  const mobile = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });
  // re_editor 0.10.0 first lights the mobile caret after 100 ms.
  const afterDelay = Duration(milliseconds: 120);
  late CodeLineEditingController editor;
  late FocusNode other;
  late FocusNode focus;
  late ThemeData theme;
  late Widget field;
  final viewport = find.byType(CodeEditor);

  Future<void> show(WidgetTester tester, {bool hidden = false}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Column(
            children: [
              TextField(focusNode: other),
              Expanded(
                child: Offstage(
                  offstage: hidden,
                  child: ExcludeFocus(
                    excluding: hidden,
                    child: FocusScope(
                      child: TickerMode(enabled: !hidden, child: field),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> mount(WidgetTester tester, {bool script = false}) async {
    theme = brutalistTheme(Brightness.light);
    other = FocusNode();
    editor =
        (script ? createScriptCodeController() : createJsonCodeController())
          ..text = script ? 'let n=1' : '{}';
    addTearDown(other.dispose);
    addTearDown(editor.dispose);
    field = script
        ? JsonCodeEditor(controller: editor, autofocus: false)
        : BodyCodeEditor(
            controller: editor,
            variableContext: LayeredVariableContext.empty,
          );
    await show(tester);
    focus = Focus.of(
      tester.element(find.byType(DefaultCodeLineNumber)),
      createDependency: false,
    )..requestFocus();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
  }

  // Inspect the drawing, not just the focus state. The stale cursor's
  // notifier is private to re_editor and can disagree with that state.
  bool paintsCaret(WidgetTester tester) {
    final canvas = TestRecordingCanvas();
    // Exclude Find's own TextField. Its iOS insertion caret legitimately
    // has the same color and shape when the query has focus.
    final document = find.descendant(
      of: viewport,
      matching: find.byType(CodeEditorTapRegion),
    );
    tester
        .renderObject(document)
        .paint(TestRecordingPaintingContext(canvas), Offset.zero);
    return canvas.invocations.any((call) {
      if (call.invocation.memberName != #drawRRect) return false;
      final args = call.invocation.positionalArguments;
      final box = args.first as RRect;
      final ink = args.last as Paint;
      return box.width < box.height &&
          ink.color.toARGB32() == theme.colorScheme.primary.toARGB32();
    });
  }

  for (final script in [false, true]) {
    testWidgets(
      '${script ? 'Script' : 'Body'} shows the caret only in the active editor',
      (tester) async {
        await mount(tester, script: script);
        await tester.pump(afterDelay);
        expect(paintsCaret(tester), isTrue);
        final active = tester.widget<CodeEditor>(viewport);
        await _compose(tester);
        await tester.pump();
        expect(tester.widget<CodeEditor>(viewport), same(active));
        final text = editor.text;
        expect(text, startsWith('あ'));
        expect(editor.composing, const TextRange(start: 0, end: 1));
        expect(editor.selection.extentOffset, 1);
        expect(paintsCaret(tester), isTrue);
        other.requestFocus();
        await tester.pump();
        expect(other.hasPrimaryFocus, isTrue);
        expect(paintsCaret(tester), isFalse);
        await tester.pump(afterDelay);
        expect(paintsCaret(tester), isFalse);
        focus.requestFocus();
        await tester.pump();
        await tester.pump(afterDelay);
        expect(focus.hasPrimaryFocus, isTrue);
        expect(paintsCaret(tester), isTrue);
        expect(editor.text, text);
        editor.selectAll();
        await tester.pump();
        expect(editor.selectedText, text);
        expect(paintsCaret(tester), isFalse);
        await tester.pump(afterDelay);
        expect(paintsCaret(tester), isFalse);
      },
      variant: mobile,
    );
  }

  for (final action in ['Find', 'tab', 'window']) {
    testWidgets('$action takes focus before the first blink', (tester) async {
      await mount(tester);
      final finder = tester.widget<CodeEditor>(viewport).findController!;
      void window(ui.ViewFocusState state) {
        tester.binding.handleViewFocusChanged(
          ui.ViewFocusEvent(
            viewId: tester.view.viewId,
            state: state,
            direction: ui.ViewFocusDirection.undefined,
          ),
        );
      }

      switch (action) {
        case 'Find':
          finder.findMode();
        case 'tab':
          await show(tester, hidden: true);
          other.requestFocus();
        case 'window':
          window(ui.ViewFocusState.unfocused);
      }
      await tester.pump();
      await tester.pump();
      expect(focus.hasPrimaryFocus, isFalse);
      await tester.pump(afterDelay);
      if (action == 'tab') await show(tester);
      expect(focus.hasPrimaryFocus, isFalse);
      expect(paintsCaret(tester), isFalse);
      switch (action) {
        case 'Find':
          expect(finder.findInputFocusNode.hasPrimaryFocus, isTrue);
          finder.close();
        case 'tab':
          expect(other.hasPrimaryFocus, isTrue);
          focus.requestFocus();
        case 'window':
          window(ui.ViewFocusState.focused);
      }
      await tester.pump();
      await tester.pump(afterDelay);
      expect(focus.hasPrimaryFocus, isTrue);
      expect(paintsCaret(tester), isTrue);
    }, variant: mobile);
  }
}

// re_editor requests deltas. Read the actual client's insertion point so
// the test does not have to assume a platform-specific line prefix.
Future<void> _compose(WidgetTester tester) async {
  final old = TextEditingValue.fromJSON(tester.testTextInput.editingState!);
  final start = old.selection.start;
  final delta = {
    'oldText': old.text,
    'deltaText': 'あ',
    'deltaStart': start,
    'deltaEnd': start,
    'selectionBase': start + 1,
    'selectionExtent': start + 1,
    'selectionAffinity': 'TextAffinity.downstream',
    'selectionIsDirectional': false,
    'composingBase': start,
    'composingExtent': start + 1,
  };
  final message = const JSONMethodCodec().encodeMethodCall(
    MethodCall('TextInputClient.updateEditingStateWithDeltas', [
      -1,
      {
        'deltas': [delta],
      },
    ]),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/textinput',
    message,
    (_) {},
  );
}
