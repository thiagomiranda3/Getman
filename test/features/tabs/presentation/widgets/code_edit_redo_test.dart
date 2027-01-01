// A caret, selection or fold is navigation, even between Undo and Redo.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/scripting/presentation/widgets/scripts_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/code_text_loader.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  for (final (name, factory)
      in <(String, CodeLineEditingController Function())>[
        ('body', createJsonCodeController),
        (
          'variables',
          () => createJsonCodeController(
            variablesProvider: () => const {},
            resolvedColor: () => Colors.green,
            unresolvedColor: () => Colors.red,
          ),
        ),
        ('script', createScriptCodeController),
      ]) {
    test('Redo survives caret and reversed selection in $name', () {
      final editor = factory();
      addTearDown(editor.dispose);
      editor
        ..text = 'first\nsecond'
        ..clearHistory()
        ..replaceSelection('one\ntwo');
      final revision = editor.value;
      editor
        ..undo()
        ..moveCursorToLineEnd()
        ..selectLines(1, 0)
        ..clearComposing();
      expect(editor.selectedText, 'first\nsecond');
      expect(editor.canRedo, isTrue);
      expect(editor.canUndo, isFalse);
      editor.redo();
      expect(editor.codeLines, same(revision.codeLines));
      expect(editor.selection, revision.selection);
      expect(editor.canRedo, isFalse);
      editor.undo();
      expect(editor.text, 'first\nsecond');
      expect(editor.canUndo, isFalse);
    });
  }

  test('Redo walks revisions in order without recording caret movements', () {
    final editor = createJsonCodeController();
    addTearDown(editor.dispose);
    editor
      ..text = 'a'
      ..moveCursorToLineEnd()
      ..clearHistory()
      ..replaceSelection('b')
      ..replaceSelection('c')
      ..replaceSelection('d');
    for (var turn = 0; turn < 2; turn++) {
      for (final text in ['abc', 'ab', 'a']) {
        editor.undo();
        expect(editor.text, text);
        editor.selectAll();
        expect(editor.canRedo, isTrue);
      }
      expect(editor.canUndo, isFalse);
      for (final text in ['ab', 'abc', 'abcd']) {
        editor
          ..moveCursorToLineStart()
          ..redo();
        expect(editor.text, text);
      }
      expect(editor.canRedo, isFalse);
    }
  });

  test('new input after navigation retires Redo, including IME text', () {
    final editor = createJsonCodeController();
    addTearDown(editor.dispose);
    editor
      ..text = 'ab'
      ..clearHistory()
      ..replaceSelection('before')
      ..undo()
      ..edit(
        const TextEditingValue(
          text: 'ab',
          composing: TextRange(start: 0, end: 1),
          selection: TextSelection.collapsed(offset: 1),
        ),
      );
    expect(editor.canRedo, isTrue);
    editor
      ..clearComposing()
      ..edit(
        const TextEditingValue(
          text: 'aあb',
          composing: TextRange(start: 1, end: 2),
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
    expect(editor.canRedo, isFalse);
    editor
      ..clearComposing()
      ..redo();
    expect(editor.text, 'aあb');
    editor.undo();
    expect(editor.text, 'ab');
    expect(editor.canUndo, isFalse);
    editor.redo();
    expect(editor.text, 'aあb');
    expect(editor.isComposing, isFalse);
  });

  test(
    'Redo survives folds and is retired on a real document change',
    () async {
      final editor = createJsonCodeController();
      addTearDown(editor.dispose);
      const source = '{\n  "key": 1\n}\nlast';
      editor
        ..text = source
        ..clearHistory()
        ..replaceSelection(' ')
        ..undo()
        ..collapseChunk(0, 2);
      expect(editor.codeLines.first.chunkParent, isTrue);
      expect(editor.canRedo, isTrue);
      editor.redo();
      expect(editor.text, ' $source');
      editor
        ..undo()
        ..selectAll()
        ..replaceSelection('new\ntext');
      expect(editor.canRedo, isFalse);
      editor.redo();
      expect(editor.text, 'new\ntext');
      editor.undo();
      expect(editor.text, source);
      expect(editor.canUndo, isFalse);
      await replaceCodeText(
        editor,
        'replacement',
        isCurrent: () => true,
        recordUndo: false,
      );
      expect(editor.canRedo, isFalse);
      expect(editor.canUndo, isFalse);
      editor
        ..redo()
        ..undo();
      expect(editor.text, 'replacement');
    },
  );

  test('Redo preserves formatter revisions until clearHistory', () async {
    final editor = createJsonCodeController();
    addTearDown(editor.dispose);
    editor
      ..text = '{"id":1}'
      ..clearHistory();
    expect(
      await beautifyCodeText(editor, isCurrent: () => true),
      BeautifyResult.applied,
    );
    final formatted = editor.codeLines;
    editor
      ..undo()
      ..moveCursorToLineEnd()
      ..redo();
    expect(editor.codeLines, same(formatted));
    editor
      ..undo()
      ..selectAll()
      ..clearHistory()
      ..redo();
    expect(editor.text, '{"id":1}');
    expect(editor.canUndo, isFalse);
    expect(editor.canRedo, isFalse);
  });

  test(
    'Redo reuses indexed lines and ignores view listener notifications',
    () async {
      final editor = createJsonCodeController();
      addTearDown(editor.dispose);
      final source = await indexCodeLines('row\n' * 18000);
      editor
        ..codeLines = source
        ..clearHistory()
        ..replaceSelection('body ');
      final edited = editor.codeLines;
      editor
        ..undo()
        ..forceRepaint()
        ..notifyListeners();
      expect(editor.codeLines, same(source));
      expect(editor.canRedo, isTrue);
      editor
        ..moveCursorToLineEnd()
        ..redo();
      expect(editor.codeLines, same(edited));
    },
  );

  for (final source in ['navigation', 'platform']) {
    test('Undo keeps earlier typing before a same-line move via $source', () {
      final editor = createJsonCodeController();
      addTearDown(editor.dispose);
      editor
        ..edit(_input('a'))
        ..edit(_input('ab'))
        ..edit(_input('abc'));
      if (source == 'navigation') {
        editor.selection = const CodeLineSelection.collapsed(
          index: 0,
          offset: 1,
        );
      } else {
        editor.edit(
          const TextEditingValue(
            text: 'abc',
            selection: TextSelection.collapsed(offset: 1),
          ),
        );
      }
      editor
        ..edit(
          const TextEditingValue(
            text: 'axbc',
            selection: TextSelection.collapsed(offset: 2),
          ),
        )
        ..edit(
          const TextEditingValue(
            text: 'axybc',
            selection: TextSelection.collapsed(offset: 3),
          ),
        )
        ..undo();
      expect(editor.text, 'abc');
      expect(editor.selection.extentOffset, 1);
      editor.undo();
      expect(editor.text, isEmpty);
      editor
        ..redo()
        ..redo();
      expect(editor.text, 'axybc');
    });
  }

  test('selection changes during composition stay in the same input', () {
    final editor = createScriptCodeController();
    addTearDown(editor.dispose);
    const composition = TextRange(start: 0, end: 1);
    editor
      ..edit(
        const TextEditingValue(
          text: 'a',
          selection: TextSelection.collapsed(offset: 1),
          composing: composition,
        ),
      )
      ..edit(
        const TextEditingValue(
          text: 'a',
          selection: TextSelection(baseOffset: 0, extentOffset: 1),
          composing: composition,
        ),
      )
      ..edit(
        const TextEditingValue(
          text: '亜',
          selection: TextSelection.collapsed(offset: 1),
          composing: composition,
        ),
      )
      ..clearComposing()
      ..undo();
    expect(editor.text, isEmpty);
    expect(editor.canUndo, isFalse);
    editor.redo();
    expect(editor.text, '亜');
    expect(editor.isComposing, isFalse);
  });

  test('Redo preserves native typing groups, including a different branch', () {
    final editor = createScriptCodeController();
    addTearDown(editor.dispose);
    editor
      ..edit(_input('a'))
      ..edit(_input('ab'))
      ..edit(_input('abc'))
      ..undo()
      ..redo();
    expect(editor.text, 'abc');
    editor.undo();
    expect(editor.text, isEmpty);
    editor.edit(_input('x'));
    expect(editor.canRedo, isFalse);
    editor
      ..edit(_input('xy'))
      ..undo();
    expect(editor.text, isEmpty);
    expect(editor.canUndo, isFalse);
  });

  test('typing after one Redo keeps that revision as its Undo target', () {
    final editor = createJsonCodeController();
    addTearDown(editor.dispose);
    editor
      ..edit(_input('a'))
      ..replaceSelection('b')
      ..replaceSelection('c')
      ..undo()
      ..undo()
      ..moveCursorToLineStart()
      ..redo();
    expect(editor.text, 'ab');
    expect(editor.canRedo, isTrue);
    editor.edit(_input('abx'));
    expect(editor.canRedo, isFalse);
    editor.undo();
    expect(editor.text, 'ab');
    editor.redo();
    expect(editor.text, 'abx');
  });

  test('Redo groups a whole replacement made in one revocable operation', () {
    final editor = createJsonCodeController()
      ..text = 'initial'
      ..clearHistory();
    addTearDown(editor.dispose);
    editor.runRevocableOp(() {
      editor
        ..value = CodeLineEditingValue(codeLines: 'intermediate'.codeLines)
        ..value = CodeLineEditingValue(codeLines: 'complete'.codeLines);
    });
    editor.undo();
    expect(editor.text, 'initial');
    expect(editor.canUndo, isFalse);
    editor.redo();
    expect(editor.text, 'complete');
  });

  test(
    'Redo keeps the selection replacement separate from preceding typing',
    () {
      final editor = createJsonCodeController()
        ..edit(_input('typed'))
        ..selectAll()
        ..edit(_input('replacement'))
        ..undo();
      addTearDown(editor.dispose);
      expect(editor.text, 'typed');
      expect(editor.selectedText, 'typed');
      editor.redo();
      expect(editor.text, 'replacement');
    },
  );

  test('Redo separates a multiline platform paste from continued input', () {
    final editor = createJsonCodeController()
      ..edit(_input('first\nsecond'))
      ..edit(_input('second!'))
      ..undo();
    addTearDown(editor.dispose);
    expect(editor.text, 'first\nsecond');
    editor.redo();
    expect(editor.text, 'first\nsecond!');
  });

  test('an edit by a listener during Undo wins over pending Redo', () {
    final editor = createJsonCodeController()
      ..text = 'before'
      ..clearHistory()
      ..replaceSelection('old ');
    addTearDown(editor.dispose);
    void replace() {
      editor
        ..removeListener(replace)
        ..text = 'latest';
    }

    editor
      ..addListener(replace)
      ..undo()
      ..redo();
    expect(editor.text, 'latest');
    expect(editor.canRedo, isFalse);
    editor.undo();
    expect(editor.text, 'before');
  });

  for (final pasted in ['single', 'first\nsecond\nthird\nfourth']) {
    test(
      'Redo separates input from a ${pasted.codeLines.length}-line paste',
      () {
        final editor = createJsonCodeController();
        addTearDown(editor.dispose);
        editor
          ..text = pasted.toUpperCase()
          ..selectAll()
          ..edit(_input('before'))
          ..clearHistory()
          ..selectAll()
          ..replaceSelection(pasted)
          ..selectAll()
          ..edit(_input('after'))
          ..undo();
        expect(editor.text, pasted);
        editor.undo();
        expect(editor.text, 'before');
        expect(editor.canUndo, isFalse);
        editor.redo();
        expect(editor.text, pasted);
        editor.redo();
        expect(editor.text, 'after');
      },
    );
  }

  for (final replaced in ['replaced', 'one\ntwo\nthree']) {
    test('Redo groups IME input over ${replaced.codeLines.length} lines', () {
      final editor = createJsonCodeController();
      addTearDown(editor.dispose);
      editor
        ..edit(_input('draft'))
        ..clearHistory()
        ..text = replaced
        ..selectAll();
      for (var i = 0; i < 32; i++) {
        final text = '漢字$i';
        editor.edit(
          TextEditingValue(
            text: text,
            selection: TextSelection(baseOffset: 0, extentOffset: text.length),
            composing: TextRange(start: 0, end: text.length),
          ),
        );
      }
      editor
        ..clearComposing()
        ..undo();
      expect(editor.text, replaced);
      editor.undo();
      expect(editor.text, 'draft');
      editor
        ..redo()
        ..redo();
      expect(editor.text, '漢字31');
      expect(editor.isComposing, isFalse);
    });
  }

  for (final branch in [false, true]) {
    test('Undo and Redo retain no phantom steps, branch=$branch', () {
      final editor = createJsonCodeController()
        ..text = 'start'
        ..clearHistory()
        ..replaceSelection('middle ')
        ..replaceSelection('last ');
      addTearDown(editor.dispose);
      for (var i = 0; i < 32; i++) {
        editor.undo();
        if (i.isEven) {
          editor.moveCursorToLineStart();
        } else {
          editor.moveCursorToLineEnd();
        }
        if (branch) {
          editor.replaceSelection('branch $i');
        } else {
          editor.redo();
        }
      }
      editor.undo();
      expect(editor.text, 'middle start');
      var notifications = 0;
      editor
        ..addListener(() => notifications++)
        ..undo();
      expect(editor.text, 'start');
      expect(notifications, 1);
    });
  }

  testWidgets('pasting multiline text after navigation retires Redo', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return {'text': 'new\nsecond 🐦'};
        }
        return null;
      });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final editor = createJsonCodeController();
    addTearDown(editor.dispose);
    editor
      ..text = 'start'
      ..clearHistory()
      ..replaceSelection('abandoned')
      ..undo()
      ..selectAll();
    expect(editor.canRedo, isTrue);
    editor.paste();
    await tester.pump();
    expect(editor.text, 'new\nsecond 🐦');
    expect(editor.canRedo, isFalse);
    editor
      ..redo()
      ..undo();
    expect(editor.text, 'start');
    editor
      ..moveCursorToLineEnd()
      ..redo();
    expect(editor.text, 'new\nsecond 🐦');
  });

  testWidgets('Redo through the editor shortcuts after arrow and refocus', (
    tester,
  ) async {
    final focus = FocusNode();
    final other = FocusNode();
    final editor = createJsonCodeController()
      ..text = 'base'
      ..clearHistory();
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
                child: JsonCodeEditor(controller: editor, focusNode: focus),
              ),
            ],
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    editor.replaceSelection('edited ');
    await tester.pump();
    Future<void> chord({bool redo = false}) async {
      const modifier = LogicalKeyboardKey.metaLeft;
      await tester.sendKeyDownEvent(modifier);
      if (redo) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      if (redo) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
    }

    await chord();
    expect(editor.text, 'base');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(editor.selection.extentOffset, 1);
    other.requestFocus();
    await tester.pump();
    focus.requestFocus();
    await tester.pump();
    await chord(redo: true);
    expect(editor.text, 'edited base');
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 600));
    // re_editor resolves the platform shortcut map once per isolate. The
    // mounted Find test exercises the Control chord in a separate file.
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}

TextEditingValue _input(String text) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: text.length),
);
