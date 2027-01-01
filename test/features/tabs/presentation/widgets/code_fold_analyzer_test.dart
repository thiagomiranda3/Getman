// Fold discovery is analysis only. Use the installed editor and compare the
// ranges to the pinned re_editor, including its treatment of partial edits.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/code_fold_analyzer.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

// Each whole-document index lookup walks the page list in re_editor 0.10.
class _MeasuredLines extends CodeLines {
  new(CodeLines lines) : super(lines.segments);

  int walks = 0;

  @override
  int get length {
    walks++;
    return super.length;
  }

  @override
  CodeLine operator [](int index) {
    walks++;
    return super[index];
  }
}

void main() {
  const reference = DefaultCodeChunkAnalyzer();

  Future<void> mount(
    WidgetTester tester,
    CodeLineEditingController editor,
  ) async {
    addTearDown(editor.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: JsonCodeEditor(controller: editor, autofocus: false),
        ),
      ),
    );
  }

  test('fold ranges match re_editor at each incomplete prefix', () {
    const examples = [
      '{\r\n  "items": [{\r\n    "x": "{{id}}"\r\n  }]\r\n}',
      'function f() {\n  if (x) {\n    return " ] } ";\n  }\n}',
      '[{(\n  1\n)\n}\n]', // Only the first multiline pair wins row 0.
      '([{(\n  {\n    🐙 中\n  }\n]\n}\n)',
      r'''
[
  \" ] \" { '}' \" { \"
  '\'' [ ( }
  \'\"] \" \' [
  "unclosed [
  } ]
]''',
      r'''
{
  "p": "\\", "brackets": []
  [ ( ' \' ) ] '
  \" unbalanced " } {
}
''',
    ];
    for (final example in examples) {
      for (var end = 0; end <= example.length; end++) {
        final lines = example.substring(0, end).codeLines;
        expect(
          const CodeFoldAnalyzer().run(lines),
          reference.run(lines),
          reason: 'prefix $end of $example',
        );
      }
    }
  });

  testWidgets('a small edit needs only bounded walks of the page list', (
    tester,
  ) async {
    final editor = createJsonCodeController();
    await mount(tester, editor);
    final installed =
        tester.widget<CodeEditor>(find.byType(CodeEditor)).chunkAnalyzer ??
        reference;
    final source = List.filled(400, '  {\n    "row": 0\n  }').join(',\n');
    editor
      ..text = '[\n$source\n]'
      ..replaceSelection(' ');
    final document = _MeasuredLines(editor.codeLines);
    final actual = installed.run(document);
    expect(actual, reference.run(editor.codeLines));
    expect(actual, hasLength(401));
    expect(document.walks, lessThanOrEqualTo(2));
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('incomplete edits, indentation and Undo keep the right fold', (
    tester,
  ) async {
    const source = '[\n  {\n    "id": 1\n  },\n  {\n    "id": 2\n  }\n]';
    final editor = createJsonCodeController()
      ..text = source
      ..clearHistory();
    await mount(tester, editor);
    final chunks = tester
        .widget<DefaultCodeChunkIndicator>(
          find.byType(DefaultCodeChunkIndicator),
        )
        .controller;
    Future<void> waitForRange(bool available) async {
      for (
        var attempt = 0;
        attempt < 250 && chunks.canCollapse(1) != available;
        attempt++
      ) {
        if (!kIsWeb) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
        }
        await tester.pump();
      }
      expect(chunks.canCollapse(1), available);
    }

    await waitForRange(true);
    editor.replaceSelection(
      '',
      const CodeLineSelection(
        baseIndex: 3,
        baseOffset: 2,
        extentIndex: 3,
        extentOffset: 3,
      ),
    );
    await waitForRange(false);
    editor.undo();
    await waitForRange(true);
    const caret = CodeLineSelection.collapsed(index: 5, offset: 4);
    editor
      ..selection = caret
      ..applyIndent()
      ..undo();
    chunks.toggle(1);
    expect(editor.codeLines[1].chunkParent, isTrue);
    // The adjacent pair tells the editor the hidden row is still valid.
    expect(const CodeFoldAnalyzer().run(editor.codeLines), const [
      CodeChunk(0, 6),
      CodeChunk(1, 2),
      CodeChunk(3, 5),
    ]);
    expect(editor.text, source);
    expect(
      editor.selection,
      const CodeLineSelection.collapsed(index: 4, offset: 4),
    );
    expect(editor.canRedo, isTrue);
    chunks.toggle(1);
    expect(editor.selection, caret);
    editor.redo();
    expect(editor.text, source.replaceFirst('    "id": 2', '      "id": 2'));
    expect(editor.selection.extentOffset, 6);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
