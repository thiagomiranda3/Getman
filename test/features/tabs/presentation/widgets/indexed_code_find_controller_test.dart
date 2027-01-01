// Code find must keep every match reachable while the document is edited.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_find_controller.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

Future<void> _finish(CodeFindController finder) async {
  if (finder.value?.searching != true) return;
  final done = Completer<void>();
  void check() {
    if (!done.isCompleted && finder.value?.searching != true) done.complete();
  }

  finder.addListener(check);
  try {
    await done.future.timeout(const Duration(seconds: 10));
  } finally {
    finder.removeListener(check);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CodeLineEditingController editor;
  late IndexedCodeFindController finder;
  setUp(() {
    editor = createJsonCodeController();
    finder = IndexedCodeFindController(editor);
  });
  tearDown(() {
    finder.dispose();
    editor.dispose();
  });

  test(
    'a dense document has bounded painting and unbounded navigation',
    () async {
      const rows = 4096;
      final source = List.filled(rows, '{"id":0}').join('\n');
      editor.value = CodeLineEditingValue(
        codeLines: await indexCodeLines(source),
      );
      final lines = editor.codeLines;
      finder.findMode();
      finder.findInputController.text = 'id';
      await _finish(finder);
      expect(finder.value!.result!.matches.length, rows);
      expect(finder.allMatchSelections!.length, lessThan(rows));
      finder.visibleLines(25, 50);
      final highlights = finder.allMatchSelections!;
      expect(highlights.length, 26);
      expect(highlights.first.startIndex, 25);
      finder.visibleLines(305, 320);
      expect(highlights.first.startIndex, 305);
      expect(highlights.last.startIndex, 320);
      expect(finder.currentMatchSelection!.startIndex, 0);
      finder.previousMatch();
      expect(finder.currentMatchSelection!.startIndex, rows - 1);
      finder.nextMatch();
      expect(finder.currentMatchSelection!.startIndex, 0);
      expect(editor.codeLines, same(lines));
      expect(editor.text, source);
    },
  );

  test('dense highlights return when scrolling to fewer matches', () async {
    editor.text = '${'x' * 513}\nx x\nx';
    finder.findMode();
    finder.findInputController.text = 'x';
    await _finish(finder);
    final highlights = finder.allMatchSelections!;
    finder.visibleLines(0, 0);
    expect(highlights, [finder.currentMatchSelection]);
    expect(finder.value!.result!.matches.length, 516);
    finder.nextMatch();
    expect(highlights.single.startOffset, 1);
    finder.visibleLines(1, 2);
    expect(highlights.map((s) => s.startIndex), [1, 1, 2]);
    finder.visibleLines(0, 2);
    expect(highlights, [finder.currentMatchSelection]);
    expect(finder.value!.result!.matches.length, 516);
  });

  test(
    'edits invalidate active and pending matches and keep the latest text',
    () async {
      editor.text = List.filled(4096, 'key').join('\n');
      finder.findMode();
      finder.findInputController.text = 'key';
      editor
        ..text = 'x\nkey'
        ..text = 'keep\nthis\nkey';
      await _finish(finder);
      expect(finder.value!.result!.matches.length, 1);
      expect(finder.currentMatchSelection!.startIndex, 2);
      editor.text = 'moved';
      expect(finder.currentMatchSelection, isNull);
      await _finish(finder);
      expect(finder.value!.result, isNull);
      finder.findInputController.text = 'moved';
      finder.close();
      await Future<void>.delayed(Duration.zero);
      expect(finder.value, isNull);
      expect(editor.text, 'moved');
    },
  );

  test(
    'literal, regex and case keep source UTF-16 positions and replacement',
    () async {
      editor.text = 'İ 😀 ID\nid\nother';
      finder.findMode();
      finder.findInputController.text = 'id';
      await _finish(finder);
      expect(finder.value!.result!.matches.length, 2);
      expect(finder.currentMatchSelection!.startOffset, 'İ 😀 '.length);
      finder.toggleCaseSensitive();
      await _finish(finder);
      expect(finder.currentMatchSelection!.startIndex, 1);
      finder.toggleRegex();
      finder.findInputController.text = r'id\noth';
      await _finish(finder);
      expect(finder.currentMatchSelection!.endIndex, 2);
      expect(finder.currentMatchSelection!.endOffset, 3);
      finder.replaceInputController.text = 'oth';
      finder.replaceMatch();
      await _finish(finder);
      expect(editor.text, 'İ 😀 ID\nother');
      finder.findInputController.text = '[';
      await _finish(finder);
      expect(finder.value!.result, isNull);
      finder.findInputController.text = 'ID|other';
      await _finish(finder);
      finder.replaceInputController.text = 'updated';
      finder.replaceAllMatches();
      await _finish(finder);
      expect(editor.text, 'İ 😀 updated\nupdated');
    },
  );

  test(
    'opening on a huge selection never launches a hidden duplicate scan',
    () async {
      editor
        ..text = 'x' * (maxRenderedLineChars + 1)
        ..selectAll();
      finder.findMode();
      expect(finder.findInputController.text, isEmpty);
      expect(finder.value!.searching, isFalse);
      expect(editor.selectedText, editor.text);
    },
  );

  test('a manual fold stays closed until navigation to the only hit', () async {
    const source = '{\n  "id": 1\n}\nend';
    editor.text = source;
    finder.findMode();
    finder.findInputController.text = 'id';
    await _finish(finder);
    expect(finder.currentMatchSelection!.startIndex, 1);

    for (final navigate in [finder.nextMatch, finder.previousMatch]) {
      editor.collapseChunk(0, 2);
      await _finish(finder);
      expect(editor.codeLines.first.chunkParent, isTrue);
      expect(finder.value!.result!.matches, hasLength(1));
      expect(finder.currentMatchSelection, isNull);
      expect(finder.allMatchSelections, isEmpty);
      navigate();
      expect(editor.codeLines.first.chunkParent, isFalse);
      expect(finder.currentMatchSelection!.startIndex, 1);
      expect(editor.text, source);
    }
  });

  test('Undo restores a nested fold and keeps Redo during find', () async {
    const source = '{\n  {\n    "id": 1\n  }\n}\nend';
    editor
      ..text = source
      ..collapseChunk(1, 3)
      ..collapseChunk(0, 3)
      ..clearHistory()
      ..text = 'new id';
    finder.findMode();
    finder.findInputController.text = 'id';
    await _finish(finder);
    editor.undo();
    expect(editor.canRedo, isTrue);
    await _finish(finder);
    expect(editor.canRedo, isTrue);
    expect(editor.codeLines.first.chunkParent, isTrue);
    expect(finder.value!.result!.matches, hasLength(1));
    editor.redo();
    await _finish(finder);
    expect(editor.text, 'new id');
    editor.undo();
    await _finish(finder);
    finder.nextMatch();
    expect(finder.currentMatchSelection!.startIndex, 2);
    expect(editor.text, source);
  });

  test(
    'a new query can still reveal a match already hidden by a fold',
    () async {
      editor
        ..text = '{\n  "id": 1\n}\nend'
        ..collapseChunk(0, 2);
      finder.findMode();
      finder.findInputController.text = 'id';
      await _finish(finder);
      expect(editor.codeLines.first.chunkParent, isFalse);
      expect(finder.currentMatchSelection!.startIndex, 1);
    },
  );

  test('hidden rows do not exhaust the visible highlight budget', () async {
    editor
      ..text = 'id\n{\n${'  id\n' * 600}}\nid'
      ..collapseChunk(1, 602);
    finder
      ..visibleLines(0, editor.codeLines.length - 1)
      ..findMode();
    finder.findInputController.text = 'id';
    await _finish(finder);
    expect(finder.value!.result!.matches, hasLength(602));
    expect(finder.allMatchSelections, hasLength(2));
    finder.nextMatch();
    expect(finder.currentMatchSelection!.startIndex, 2);
    expect(editor.codeLines.length, 604);
  });

  test(
    'CRLF and UTF-16 positions survive case, mode and replacement',
    () async {
      final windows = CodeLineEditingController.fromText(
        '😀 ID\r\n二 id\r\ntail',
        const CodeLineOptions(lineBreak: TextLineBreak.crlf),
      );
      addTearDown(windows.dispose);
      final search = IndexedCodeFindController(windows)..replaceMode();
      addTearDown(search.dispose);
      expect(search.value!.replaceMode, isTrue);
      search.findInputController.text = 'id';
      await _finish(search);
      expect(search.currentMatchSelection!.startOffset, 3);
      search
        ..toggleMode()
        ..nextMatch();
      expect(search.value!.replaceMode, isFalse);
      expect(search.currentMatchSelection!.startIndex, 1);
      expect(search.currentMatchSelection!.startOffset, 2);
      search.replaceInputController.text = 'key';
      search.replaceMatch();
      await _finish(search);
      expect(windows.text, '😀 ID\r\n二 key\r\ntail');
      expect(search.value!.result!.matches, hasLength(1));
    },
  );

  test(
    'selected text is prefilled, navigation reveals a folded result',
    () async {
      editor
        ..text = 'id\n{\n  id\n}\nend'
        ..collapseChunk(1, 3)
        ..selection = const CodeLineSelection(
          baseIndex: 0,
          baseOffset: 0,
          extentIndex: 0,
          extentOffset: 2,
        );
      finder.findMode();
      await _finish(finder);
      expect(finder.findInputController.text, 'id');
      expect(finder.value!.result!.matches.length, 2);
      expect(finder.allMatchSelections!.length, 1);
      finder.nextMatch();
      expect(finder.currentMatchSelection!.startIndex, 2);
      expect(editor.codeLines.length, 5);
      expect(editor.text, 'id\n{\n  id\n}\nend');
    },
  );
}
