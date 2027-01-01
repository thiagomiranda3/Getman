// The request snapshot follows re_editor's copy-on-write pages through
// typing, folding and Undo. Pasted text has no native document index.
import 'dart:collection';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/features/tabs/presentation/widgets/code_text_loader.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

class _CountedLines extends ListBase<CodeLine> {
  final _lines = List<CodeLine>.generate(256, (i) => CodeLine('row $i'));
  int reads = 0;

  @override
  int get length => _lines.length;
  @override
  set length(int value) => throw UnsupportedError('Read only');
  @override
  CodeLine operator [](int index) {
    reads++;
    return _lines[index];
  }

  @override
  void operator []=(int index, CodeLine value) =>
      throw UnsupportedError('Read only');
}

void main() {
  test('a body edit does not read every unchanged row of a paste', () {
    final editor = createJsonCodeController();
    addTearDown(editor.dispose);
    final before = _CountedLines();
    final after = _CountedLines();
    editor.codeLines = CodeLines([
      CodeLineSegment.of(codeLines: before),
      CodeLineSegment.of(codeLines: List.filled(256, const CodeLine('x'))),
      CodeLineSegment.of(codeLines: after),
    ]);
    final loader = CodeTextLoader(editor, () {});
    addTearDown(loader.dispose);
    final original = currentDocumentText(editor);
    editor
      ..selection = const CodeLineSelection.collapsed(index: 256, offset: 1)
      ..edit(
        const TextEditingValue(
          text: 'x🚀',
          selection: TextSelection.collapsed(offset: 3),
        ),
      );
    // re_editor copies segment descriptors as part of the edit. Count
    // only the extra work of publishing the request from that point.
    before.reads = 0;
    after.reads = 0;
    final published = loader.takeEdit();
    expect(published, original.replaceFirst('x', 'x🚀'));
    expect(before.reads + after.reads, 0);
    expect(currentDocumentText(editor), same(published));
    expect(editor.selection.extentOffset, 3);
    editor.selectAll();
    expect(loader.takeEdit(), isNull);
    expect(currentDocumentText(editor), same(published));
  });

  for (final separator in TextLineBreak.values) {
    test(
      'snapshot preserves $separator through split, fold and page removal',
      () {
        final editor = CodeLineEditingController(
          options: CodeLineOptions(lineBreak: separator),
        );
        addTearDown(editor.dispose);
        final original = List.generate(
          1536,
          (i) => i.isEven ? 'id:$i 🚀' : '',
        ).join('\n');
        editor.replaceSelection(original);
        void check() {
          final expected = editor.text;
          expect(currentDocumentText(editor), expected);
        }

        check();
        editor.replaceSelection(
          'first\nnext\n',
          const CodeLineSelection.collapsed(index: 0, offset: 0),
        );
        check();
        editor.collapseChunk(250, 600);
        check();
        editor.replaceSelection(
          'replace',
          const CodeLineSelection.collapsed(index: 250, offset: 0),
        );
        check();
        editor.expandChunk(250);
        check();
        editor.replaceSelection(
          'last\n',
          const CodeLineSelection(
            baseIndex: 1200,
            baseOffset: 0,
            extentIndex: 256,
            extentOffset: 0,
          ),
        );
        check();
        editor.undo();
        check();
        editor.redo();
        check();
        editor.text = 'new\r\nvalue\n';
        check();
      },
    );
  }
}
