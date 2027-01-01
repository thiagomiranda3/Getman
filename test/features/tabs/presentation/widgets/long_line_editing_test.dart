// A real text-input delta must update the whole line. Only layout may
// reuse a clipped prefix, even when the caret lives beyond the ellipsis.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/auris/auris_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/code_text_loader.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/response/large_body_find_view.dart';
import 'package:re_editor/re_editor.dart';

Future<void> _type(
  WidgetTester tester,
  CodeLineEditingController editor,
  String input, {
  bool composing = false,
}) async {
  final expected = editor.selection.extentOffset + input.length;
  final remote = TextEditingValue.fromJSON(tester.testTextInput.editingState!);
  final start = remote.selection.extentOffset;
  final caret = start + input.length;
  final message = const JSONMethodCodec().encodeMethodCall(
    MethodCall('TextInputClient.updateEditingStateWithDeltas', [
      -1,
      {
        'deltas': [
          {
            'oldText': remote.text,
            'deltaText': input,
            'deltaStart': start,
            'deltaEnd': start,
            'selectionBase': caret,
            'selectionExtent': caret,
            'selectionAffinity': 'TextAffinity.downstream',
            'selectionIsDirectional': false,
            'composingBase': composing ? start : -1,
            'composingExtent': composing ? caret : -1,
          },
        ],
      },
    ]),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/textinput',
    message,
    (_) {},
  );
  await tester.pump();
  expect(editor.selection.extentOffset, expected);
}

void main() {
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  const limit = maxRenderedLineChars;
  late CodeLineEditingController editor;
  late CodeIndicatorValueNotifier visible;
  late CodeScrollController scroll;

  Future<void> mount(
    WidgetTester tester,
    String source, {
    bool wrap = true,
  }) async {
    editor = createJsonCodeController()
      ..text = source
      ..clearHistory();
    addTearDown(editor.dispose);
    scroll = CodeScrollController();
    addTearDown(scroll.dispose);
    addTearDown(scroll.verticalScroller.dispose);
    addTearDown(scroll.horizontalScroller.dispose);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: aurisTheme(Brightness.light),
        home: Scaffold(
          body: JsonCodeEditor(
            controller: editor,
            wordWrap: wrap,
            scrollController: scroll,
            autofocus: false,
            focusNode: focus,
            indicatorBuilder: (_, _, _, viewport) {
              visible = viewport;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'tail input reuses the painted prefix and survives Find and Undo',
    (tester) async {
      final source = '{"value":"${'a' * limit}🐦tail"}';
      final caret = source.length - 2;
      await mount(tester, source);
      final edits = <String>[];
      final loader = CodeTextLoader(editor, () {});
      addTearDown(loader.dispose);
      editor.addListener(() {
        final text = loader.takeEdit();
        if (text != null) {
          edits.add(text);
          loader.load(text);
        }
      });
      final before = visible.value!.paragraphs.single;
      expect(before.chunkLongText, isTrue);
      editor.selection = CodeLineSelection.collapsed(index: 0, offset: caret);
      await _type(tester, editor, '🍕');
      final result = source.replaceRange(caret, caret, '🍕');
      expect(edits, [result]);
      expect(
        visible.value!.paragraphs.single.paragraph,
        same(before.paragraph),
      );

      final finder =
          tester.widget<CodeEditor>(find.byType(CodeEditor)).findController!
            ..findMode();
      await tester.pump();
      expect(
        tester.widget<LargeBodyFindView>(find.byType(LargeBodyFindView)).body,
        result,
      );
      finder.close();
      await tester.pump();
      expect(editor.selection.extentOffset, result.length - 2);
      editor.undo();
      expect(editor.selection.extentOffset, caret);
      editor.redo();
      expect(edits, [result, source, result]);
      expect(editor.text, result);
      await close(tester);
    },
    variant: linux,
  );

  testWidgets(
    'visible edits and crossing the limit invalidate only the affected preview',
    (tester) async {
      final first = 'a' * limit;
      final second = 'b' * (limit + 1);
      await mount(tester, '${first}z\n$second', wrap: false);
      final original = visible.value!.paragraphs;
      await _type(tester, editor, '🎯');
      final updated = visible.value!.paragraphs;
      expect(updated.first.paragraph, isNot(same(original.first.paragraph)));
      expect(updated.last.paragraph, same(original.last.paragraph));
      expect(editor.text, '🎯${first}z\n$second');
      editor
        ..undo()
        ..selection = const CodeLineSelection(
          baseIndex: 0,
          baseOffset: limit + 1,
          extentIndex: 0,
          extentOffset: limit,
        )
        ..replaceSelection('');
      await tester.pump();
      expect(editor.text, '$first\n$second');
      expect(visible.value!.paragraphs.first.chunkLongText, isFalse);
      expect(visible.value!.paragraphs.last.chunkLongText, isTrue);
      editor.undo();
      await tester.pump();
      expect(visible.value!.paragraphs.first.chunkLongText, isTrue);
      expect(editor.selectedText, 'z');
      await close(tester);
    },
    variant: linux,
  );

  testWidgets('a hidden caret respects manual scrolling and explicit return', (
    tester,
  ) async {
    final head = 'a' * (limit + 1);
    final body = List.filled(80, 'abc').join('\n');
    await mount(tester, '$head\n$body\n$head', wrap: false);
    final first = visible.value!.paragraphs.first;
    expect(first.chunkLongText, isTrue);
    editor.selection = CodeLineSelection.collapsed(
      index: 0,
      offset: head.length,
    );
    await _type(tester, editor, 'x');
    final vertical = scroll.verticalScroller;
    final bottom = vertical.position.maxScrollExtent;
    vertical.jumpTo(bottom);
    await tester.pump();
    expect(vertical.offset, bottom);
    expect(visible.value!.paragraphs.first.index, greaterThan(0));
    expect(visible.value!.paragraphs.last.chunkLongText, isTrue);

    // An explicit return still reveals the row, without retaining its
    // old paragraph or fighting the user's next scroll.
    editor.makeCursorVisible();
    await tester.pump();
    final fresh = visible.value!.paragraphs.first;
    expect(fresh.index, 0);
    expect(fresh.chunkLongText, isTrue);
    expect(fresh.paragraph, isNot(same(first.paragraph)));
    vertical.jumpTo(bottom);
    await tester.pump();
    expect(vertical.offset, bottom);
    await close(tester);
  }, variant: linux);

  testWidgets(
    'a paired quote accepts composition beyond the painted line',
    (tester) async {
      final source = '{"id":"🐦"},' * 1800;
      await mount(tester, source);
      editor.selection = CodeLineSelection.collapsed(
        index: 0,
        offset: source.length,
      );
      await _type(tester, editor, '"');
      expect(editor.text, '$source""');
      await _type(tester, editor, 'あ', composing: true);
      expect(editor.text, '$source"あ"');
      expect(
        editor.composing,
        TextRange(start: source.length + 1, end: source.length + 2),
      );
      editor.undo();
      expect(editor.text, source);
      expect(editor.selection.extentOffset, source.length);
      editor.redo();
      expect(editor.text, '$source"あ"');
      expect(editor.selection.extentOffset, source.length + 2);
      expect(editor.isComposing, isFalse);
      await close(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('symbol pairing respects complete graphemes and quote parity', (
    tester,
  ) async {
    await mount(tester, '');
    for (final (before, after, key, insertion) in [
      ('', 'x}', '{', '{'),
      ('', 'x{', '{', '{}'),
      ('a}', 'x{}', '{', '{}'),
      ('א', 'xy}', '{', '{'),
      ('🐦', 'x\u0600}', '{', '{}'),
      ('', 'x}\u0301', '{', '{}'),
      ('', '{"x":"ok"}', '"', '""'),
      ('🐦', 'x"', '"', '"'),
      ('"\u0301', '🍕', '"', '""'),
      ('', '\u0600"', '"', '""'),
      ('[', ']', ']', ''),
    ]) {
      editor
        ..text = before + after
        ..selection = CodeLineSelection.collapsed(
          index: 0,
          offset: before.length,
        );
      await _type(tester, editor, key);
      expect(editor.text, before + insertion + after);
    }
    await close(tester);
  }, variant: linux);
}
