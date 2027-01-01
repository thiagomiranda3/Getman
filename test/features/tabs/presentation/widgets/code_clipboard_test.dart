// Clipboard reads and writes can complete after a selection, focus or
// document change. All text stays in this test's fake platform channel.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/scripting/presentation/widgets/scripts_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

const _source = 'alpha bravo\nsecond';
const _alpha = CodeLineSelection(
  baseIndex: 0,
  baseOffset: 5,
  extentIndex: 0,
  extentOffset: 0,
);
const _bravo = CodeLineSelection(
  baseIndex: 0,
  baseOffset: 6,
  extentIndex: 0,
  extentOffset: 11,
);
const _caret = CodeLineSelection.collapsed(index: 0, offset: 2);

class _Clipboard {
  new(WidgetTester tester) {
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        switch (call.method) {
          case 'Clipboard.getData':
            final read = Completer<String>();
            reads.add(read);
            return {'text': await read.future};
          case 'Clipboard.setData':
            final write = Completer<void>();
            writes.add(write);
            copied.add((call.arguments as Map)['text'] as String);
            await write.future;
          case 'Clipboard.hasStrings':
            return {'value': true};
        }
        return null;
      });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  }

  final reads = <Completer<String>>[];
  final writes = <Completer<void>>[];
  final copied = <String>[];
}

void main() {
  late CodeLineEditingController editor;
  late FocusNode focus;
  late FocusNode other;
  late _Clipboard clipboard;

  Future<void> mount(
    WidgetTester tester, {
    bool script = false,
    bool readOnly = false,
  }) async {
    clipboard = _Clipboard(tester);
    editor =
        (script ? createScriptCodeController() : createJsonCodeController())
          ..text = _source
          ..clearHistory();
    focus = FocusNode();
    other = FocusNode();
    addTearDown(editor.dispose);
    addTearDown(focus.dispose);
    addTearDown(other.dispose);
    addTearDown(ContextMenuController.removeAny);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light)
            .copyWith(platform: TargetPlatform.linux),
        home: Scaffold(
          body: Column(
            children: [
              TextField(focusNode: other),
              Expanded(
                child: JsonCodeEditor(
                  controller: editor,
                  focusNode: focus,
                  readOnly: readOnly,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    editor.selection = _alpha;
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds: 60));
  }

  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  for (final script in [true, false]) {
    testWidgets('a delayed paste belongs to its selection (script=$script)', (
      tester,
    ) async {
      await mount(tester, script: script);
      await key(tester, LogicalKeyboardKey.keyV);
      editor.selection = _bravo;
      clipboard.reads.single.complete('later');
      await tester.pump();
      expect(editor.text, _source);
      expect(editor.selection, _bravo);
      expect(editor.canUndo, isFalse);
    }, variant: linux);
  }

  testWidgets('two paste reads in reverse order keep only the latest', (
    tester,
  ) async {
    await mount(tester);
    await key(tester, LogicalKeyboardKey.keyV);
    await key(tester, LogicalKeyboardKey.keyV);
    expect(clipboard.reads, hasLength(2));
    clipboard.reads.last.complete('latest\nline');
    await tester.pump();
    clipboard.reads.first.complete('late');
    await tester.pump();
    expect(editor.text, 'latest\nline bravo\nsecond');
    editor.undo();
    expect(editor.text, _source);
    expect(editor.selection, _alpha);
    expect(editor.canUndo, isFalse);
    editor.redo();
    expect(editor.text, 'latest\nline bravo\nsecond');
  }, variant: linux);

  testWidgets('edit then undo does not revive a clipboard read', (
    tester,
  ) async {
    await mount(tester);
    editor
      ..paste()
      ..replaceSelection('typed')
      ..undo();
    expect(editor.text, _source);
    expect(editor.selection, _alpha);
    clipboard.reads.single.complete('late');
    await tester.pump();
    expect(editor.text, _source);
    expect(editor.canRedo, isTrue);
  });

  testWidgets('moving to a different field retires the paste after returning', (
    tester,
  ) async {
    await mount(tester);
    editor.paste();
    other.requestFocus();
    await tester.pump();
    focus.requestFocus();
    await tester.pump();
    clipboard.reads.single.complete('late');
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
    expect(editor.text, _source);
  }, variant: linux);

  testWidgets('removing the editor retires its clipboard read', (tester) async {
    await mount(tester);
    editor.paste();
    await tester.pumpWidget(const SizedBox());
    clipboard.reads.single.complete('late');
    await tester.pump(const Duration(milliseconds: 160));
    expect(editor.text, _source);
    expect(tester.takeException(), isNull);
  }, variant: linux);

  const nested = '{\n  "values": [\n    1\n  ]\n}\ntail';
  Future<void> fold(WidgetTester tester) async {
    await mount(tester);
    editor
      ..text = nested
      ..clearHistory()
      ..collapseChunk(1, 3)
      ..collapseChunk(0, 3)
      ..selection = const CodeLineSelection.collapsed(index: 0, offset: 1);
    await tester.pump();
    expect(editor.codeLines.first.chunkParent, isTrue);
    expect(editor.codeLines.first.chunks.first.chunkParent, isTrue);
    expect(editor.text, nested);
  }

  testWidgets('Cut at a folded line removes only what Copy included', (
    tester,
  ) async {
    await fold(tester);
    final before = editor.selection;
    await key(tester, LogicalKeyboardKey.keyX);
    expect(clipboard.copied.single, '{\n');
    expect(editor.text, nested);
    clipboard.writes.single.complete();
    await tester.pump();
    expect(clipboard.copied.single + editor.text, nested);
    expect(editor.codeLines.first.chunkParent, isTrue);
    editor.undo();
    expect(editor.text, nested);
    expect(editor.codeLines.first.chunkParent, isTrue);
    expect(editor.selection, before);
    expect(editor.canUndo, isFalse);
    editor.redo();
    expect(editor.text, nested.substring(2));
  }, variant: linux);

  testWidgets('a failed folded Cut preserves the fold, caret and history', (
    tester,
  ) async {
    await fold(tester);
    final before = editor.value;
    editor.cut();
    clipboard.writes.single.completeError(PlatformException(code: 'denied'));
    await tester.pump();
    expect(editor.value, before);
    expect(editor.canUndo, isFalse);
    expect(find.text(english.copyFailed), findsOneWidget);
  });

  testWidgets('expanding a folded line retires a pending Cut', (tester) async {
    await fold(tester);
    editor
      ..cut()
      ..expandChunk(0);
    clipboard.writes.single.complete();
    await tester.pump();
    expect(editor.text, nested);
    expect(editor.codeLines.first.chunkParent, isFalse);
    expect(editor.canUndo, isFalse);
  });

  testWidgets('explicit selection across a fold copies its nested text', (
    tester,
  ) async {
    await fold(tester);
    editor
      ..selection = const CodeLineSelection(
        baseIndex: 0,
        baseOffset: 0,
        extentIndex: 1,
        extentOffset: 1,
      )
      ..cut();
    expect(clipboard.copied.single, nested.split('\ntail').first);
    clipboard.writes.single.complete();
    await tester.pump();
    expect(editor.text, '\ntail');
    editor.undo();
    expect(editor.text, nested);
    expect(editor.codeLines.first.chunkParent, isTrue);
  });

  for (final line in [true, false]) {
    testWidgets(
      'Cut waits for a successful write and undoes once (line=$line)',
      (tester) async {
        await mount(tester);
        if (line) editor.selection = _caret;
        await key(tester, LogicalKeyboardKey.keyX);
        expect(clipboard.copied.single, line ? 'alpha bravo\n' : 'alpha');
        expect(editor.text, _source);
        expect(editor.canUndo, isFalse);
        clipboard.writes.single.complete();
        await tester.pump();
        expect(editor.text, line ? 'second' : ' bravo\nsecond');
        editor.undo();
        expect(editor.text, _source);
        expect(editor.selection, line ? _caret : _alpha);
        expect(editor.canUndo, isFalse);
      },
      variant: linux,
    );

    testWidgets('failed Cut leaves content and selection intact (line=$line)', (
      tester,
    ) async {
      await mount(tester, script: true);
      if (line) editor.selection = _caret;
      editor.cut();
      clipboard.writes.single.completeError(
        PlatformException(code: 'denied', message: 'private detail'),
      );
      await tester.pump();
      expect(editor.text, _source);
      expect(editor.selection, line ? _caret : _alpha);
      expect(editor.canUndo, isFalse);
      expect(find.text(english.copyFailed), findsOneWidget);
      expect(find.textContaining('private detail'), findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: linux);
  }

  testWidgets('a held Cut cannot delete a new draft after the copy', (
    tester,
  ) async {
    await mount(tester);
    editor
      ..cut()
      ..replaceSelection('typed')
      ..selectAll();
    clipboard.writes.single.complete();
    await tester.pump();
    expect(clipboard.copied, ['alpha']);
    expect(editor.text, 'typed bravo\nsecond');
    expect(editor.selectedText, editor.text);
    editor.undo();
    expect(editor.text, _source);
    expect(editor.canUndo, isFalse);
  }, variant: linux);

  testWidgets('Paste reports a refused read without changing text', (
    tester,
  ) async {
    await mount(tester);
    editor.paste();
    clipboard.reads.single.completeError(PlatformException(code: 'denied'));
    await tester.pump();
    expect(find.text(english.pasteFailed), findsOneWidget);
    expect(editor.text, _source);
    expect(editor.selection, _alpha);
    expect(tester.takeException(), isNull);
  }, variant: linux);

  testWidgets('read-only Copy can fail without enabling Cut or Paste', (
    tester,
  ) async {
    await mount(tester, readOnly: true);
    await key(tester, LogicalKeyboardKey.keyX);
    await key(tester, LogicalKeyboardKey.keyV);
    expect(clipboard.reads, isEmpty);
    expect(clipboard.copied, isEmpty);
    await key(tester, LogicalKeyboardKey.keyC);
    expect(clipboard.copied, ['alpha']);
    clipboard.writes.single.completeError(PlatformException(code: 'denied'));
    await tester.pump();
    expect(find.text(english.copyFailed), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(editor.text, _source);
  }, variant: linux);

  testWidgets('a late failure does not interrupt newer clipboard work', (
    tester,
  ) async {
    await mount(tester);
    editor
      ..cut()
      ..paste();
    clipboard.writes.single.completeError(PlatformException(code: 'denied'));
    await tester.pump();
    expect(find.text(english.copyFailed), findsNothing);
    clipboard.reads.single.complete('later');
    await tester.pump();
    expect(editor.text, 'later bravo\nsecond');
    expect(tester.takeException(), isNull);
  }, variant: linux);

  testWidgets('the IME retains its provisional range while editing', (
    tester,
  ) async {
    await mount(tester);
    editor.paste();
    const composing = TextRange(start: 0, end: 5);
    editor.value = editor.value.copyWith(composing: composing);
    expect(editor.isComposing, isTrue);
    editor
      ..paste()
      ..cut();
    clipboard.reads.single.complete('late');
    await tester.pump();
    expect(clipboard.copied, isEmpty);
    expect(editor.text, _source);
    expect(editor.value.composing, composing);
  }, variant: linux);

  Future<void> openMenu(WidgetTester tester) async {
    await mount(tester);
    editor.selection = const CodeLineSelection(
      baseIndex: 0,
      baseOffset: 11,
      extentIndex: 0,
      extentOffset: 0,
    );
    await tester.pump();
    final point =
        tester.getTopLeft(find.byType(CodeEditor)) + const Offset(90, 15);
    final menu = await tester.startGesture(
      point,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump(const Duration(milliseconds: 150));
    await menu.up();
    await tester.pump();
  }

  for (final action in ['Cut', 'Copy', 'Paste']) {
    testWidgets('a held menu $action cannot move to a new selection', (
      tester,
    ) async {
      await openMenu(tester);
      final item = find.textContaining(
        RegExp('^$action\$', caseSensitive: false),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(item.hitTestable()),
        kind: PointerDeviceKind.mouse,
      );
      editor.selection = _bravo;
      await gesture.up();
      await tester.pump();
      expect(clipboard.copied, isEmpty);
      expect(clipboard.reads, isEmpty);
      expect(editor.text, _source);
      expect(editor.selection, _bravo);
    }, variant: linux);
  }

  for (final cut in [false, true]) {
    for (final moved in [false, true]) {
      testWidgets('menu applies to original selection, cut=$cut moved=$moved', (
        tester,
      ) async {
        await openMenu(tester);
        final item = find.textContaining(
          RegExp(cut ? r'^cut$' : r'^paste$', caseSensitive: false),
        );
        await tester.tap(item.hitTestable(), kind: PointerDeviceKind.mouse);
        await tester.pump();
        if (moved) editor.selection = _bravo;
        if (cut) {
          expect(clipboard.copied, ['alpha bravo']);
          clipboard.writes.single.complete();
        } else {
          clipboard.reads.single.complete('late');
        }
        await tester.pump();
        if (moved) {
          expect(editor.text, _source);
          expect(editor.selection, _bravo);
        } else {
          expect(editor.text, cut ? '\nsecond' : 'late\nsecond');
          editor.undo();
          // Let re_editor publish the restored caret to the input method.
          await tester.pump(const Duration(milliseconds: 16));
          expect(editor.text, _source);
          expect(editor.selectedText, 'alpha bravo');
        }
      }, variant: linux);
    }
  }
}
