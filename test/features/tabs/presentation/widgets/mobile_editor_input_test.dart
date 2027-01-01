// Exercise the editor through Flutter's input channel and rendered cursor.
// These cases must pass unchanged when switching back to a hosted release.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  const mobile = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.android,
  });
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  const delay = Duration(milliseconds: 120);
  final ink = Paint().color;
  final document = find.byType(CodeEditorTapRegion);
  final caret = paints..rrect(color: ink);
  late CodeLineEditingController editor;
  late FocusNode node;

  Future<void> mount(
    WidgetTester tester, {
    FocusOnKeyEventCallback? onKey,
  }) async {
    node = FocusNode(onKeyEvent: onKey);
    editor = CodeLineEditingController()..text = 'abc';
    addTearDown(node.dispose);
    addTearDown(editor.dispose);
    await tester.pumpWidget(
      WidgetsApp(
        color: ink,
        builder: (context, child) => CodeEditor(
          autofocus: false,
          focusNode: node,
          controller: editor,
          style: CodeEditorStyle(cursorColor: ink),
        ),
      ),
    );
    node.requestFocus();
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);
  }

  testWidgets('dispose before the first mobile blink', (tester) async {
    await mount(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(delay);
    expect(tester.takeException(), isNull);
  }, variant: mobile);

  testWidgets('blur before the first blink leaves no caret', (tester) async {
    await mount(tester);
    node.unfocus();
    await tester.pump();
    expect(node.hasFocus, isFalse);
    await tester.pump(delay);
    expect(document, isNot(caret));
  }, variant: mobile);

  testWidgets('continuous edits cannot postpone the first blink', (
    tester,
  ) async {
    await mount(tester);
    for (var index = 0; index < 4; index++) {
      await tester.pump(const Duration(milliseconds: 35));
      editor.replaceSelection('x');
      await tester.pump();
    }
    expect(editor.text, contains('xxxx'));
    expect(document, caret);
    await tester.pump(delay);
    expect(document, caret);
  }, variant: mobile);

  Future<void> input(
    WidgetTester tester,
    String method,
    List<Object> args,
  ) async {
    final message = const JSONMethodCodec().encodeMethodCall(
      MethodCall('TextInputClient.$method', [-1, ...args]),
    );
    Object? failure;
    var answered = false;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/textinput',
      message,
      (data) {
        answered = true;
        if (data != null) {
          try {
            const JSONMethodCodec().decodeEnvelope(data);
          } on PlatformException catch (error) {
            failure = error;
          }
        }
      },
    );
    await tester.pump();
    expect(answered, isTrue);
    expect(failure, isNull);
  }

  Future<void> drag(WidgetTester tester, {required bool ended}) async {
    await mount(tester);
    await tester.pump(delay);
    expect(document, caret);
    for (final phase in ['start', 'update', if (ended) 'end']) {
      await input(tester, 'updateFloatingCursor', [
        'FloatingCursorDragState.$phase',
        if (phase == 'update')
          {'X': ended ? 12.0 : -120.0, 'Y': 4.0}
        else
          {'X': 0, 'Y': 0},
      ]);
    }
  }

  for (final ended in [false, true]) {
    testWidgets('close during ${ended ? 'snap' : 'edge drag'}', (tester) async {
      await drag(tester, ended: ended);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 620));
      expect(tester.takeException(), isNull);
    }, variant: ios);
  }

  for (final blur in [false, true]) {
    testWidgets('snap respects focus, blur=$blur', (tester) async {
      await drag(tester, ended: true);
      if (blur) node.unfocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(delay);
      expect(document, blur ? isNot(caret) : caret);
    }, variant: ios);
  }

  testWidgets('release without moving keeps the caret', (tester) async {
    await mount(tester);
    await tester.pump(delay);
    final selection = editor.selection;
    for (final phase in ['start', 'end']) {
      await input(tester, 'updateFloatingCursor', [
        'FloatingCursorDragState.$phase',
        {'X': 0, 'Y': 0},
      ]);
    }
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(delay);
    expect(tester.takeException(), isNull);
    expect(editor.selection, selection);
    expect(document, caret);
  }, variant: ios);

  Future<void> compose(WidgetTester tester, {TextEditingValue? from}) async {
    final old =
        from ?? TextEditingValue.fromJSON(tester.testTextInput.editingState!);
    final offset = old.selection.start;
    final delta = {
      'oldText': old.text,
      'deltaText': 'あ',
      'deltaStart': offset,
      'deltaEnd': offset,
      'selectionBase': offset + 1,
      'selectionExtent': offset + 1,
      'selectionAffinity': 'TextAffinity.downstream',
      'selectionIsDirectional': false,
      'composingBase': offset,
      'composingExtent': offset + 1,
    };
    await input(tester, 'updateEditingStateWithDeltas', [
      {
        'deltas': [delta],
      },
    ]);
  }

  testWidgets('the next connection accepts its first edit', (tester) async {
    await drag(tester, ended: true);
    await tester.pump(const Duration(milliseconds: 350));
    node.unfocus();
    await tester.pump();
    node.requestFocus();
    await tester.pump();
    await compose(tester);
    expect(editor.text, contains('あ'));
    await tester.pump(delay);
  }, variant: ios);

  testWidgets('moving the cursor keeps the next composition', (tester) async {
    await drag(tester, ended: true);
    await tester.pump(const Duration(milliseconds: 350));
    await compose(tester);
    expect(editor.text, contains('あ'));
    await tester.pump(delay);
  }, variant: ios);

  testWidgets('a delta from an earlier line cannot overwrite a later one', (
    tester,
  ) async {
    await drag(tester, ended: true);
    final old = TextEditingValue.fromJSON(tester.testTextInput.editingState!);
    editor
      ..text = 'one\ntwo'
      ..selection = const CodeLineSelection.collapsed(index: 1, offset: 1);
    await tester.pump();
    await compose(tester, from: old);
    expect(editor.text, 'one\ntwo');
    await compose(tester);
    expect(editor.text, 'one\ntあwo');
    await tester.pump(delay);
  }, variant: ios);

  testWidgets('a second drag outlives the previous snap', (tester) async {
    await drag(tester, ended: true);
    await input(tester, 'updateFloatingCursor', [
      'FloatingCursorDragState.start',
      {'X': 0, 'Y': 0},
    ]);
    await tester.pump(const Duration(milliseconds: 350));
    await input(tester, 'updateFloatingCursor', [
      'FloatingCursorDragState.end',
      {'X': 0, 'Y': 0},
    ]);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(delay);
    expect(document, caret);
  }, variant: ios);

  testWidgets('the platform closes the keyboard during an edge drag', (
    tester,
  ) async {
    await drag(tester, ended: false);
    final before = editor.selection;
    await input(tester, 'onConnectionClosed', []);
    expect(node.hasFocus, isFalse);
    await tester.pump(const Duration(milliseconds: 620));
    expect(document, isNot(caret));
    expect(editor.selection, before);
    node.requestFocus();
    await tester.pump();
    await compose(tester);
    expect(editor.text, contains('あ'));
    await tester.pump(delay);
  }, variant: ios);

  testWidgets('an old drag end cannot affect a new connection', (tester) async {
    await drag(tester, ended: false);
    node.unfocus();
    await tester.pump();
    node.requestFocus();
    await tester.pump();
    await input(tester, 'updateFloatingCursor', [
      'FloatingCursorDragState.end',
      {'X': 0, 'Y': 0},
    ]);
    await compose(tester);
    expect(editor.text, contains('あ'));
    await tester.pump(delay);
  }, variant: ios);

  testWidgets('the host can accept a suggestion before Enter inserts a line', (
    tester,
  ) async {
    var accepted = false;
    await mount(
      tester,
      onKey: (focus, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.enter &&
            !accepted) {
          accepted = true;
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
    );
    editor.selection = const CodeLineSelection.collapsed(index: 0, offset: 3);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(accepted, isTrue);
    expect(editor.text, 'abc');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(editor.text, 'abc\n');
    await tester.pump(delay);
  }, variant: mobile);

  testWidgets('a held key cannot delete or insert on another key', (
    tester,
  ) async {
    await mount(tester);
    editor.selection = const CodeLineSelection.collapsed(index: 0, offset: 3);
    for (final key in [
      LogicalKeyboardKey.backspace,
      LogicalKeyboardKey.enter,
    ]) {
      await tester.sendKeyDownEvent(key);
      final once = editor.text;
      await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(key);
      expect(editor.text, once);
    }
    expect(editor.text, 'ab\n');
    await tester.pump(delay);
  }, variant: mobile);

  testWidgets('releasing at the edge uses the row reached by scrolling', (
    tester,
  ) async {
    Future<int> release({required int ticks}) async {
      await mount(tester);
      editor
        ..text = List.filled(200, 'row').join('\n')
        ..selection = const CodeLineSelection.zero();
      await tester.pumpAndSettle();
      await input(tester, 'updateFloatingCursor', [
        'FloatingCursorDragState.start',
        {'X': 0, 'Y': 0},
      ]);
      await input(tester, 'updateFloatingCursor', [
        'FloatingCursorDragState.update',
        {'X': 10, 'Y': 2000},
      ]);
      for (var n = 0; n < ticks; n++) {
        await tester.pump(const Duration(milliseconds: 55));
      }
      await input(tester, 'updateFloatingCursor', [
        'FloatingCursorDragState.end',
        {'X': 0, 'Y': 0},
      ]);
      await tester.pumpAndSettle();
      final line = editor.selection.baseIndex;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(delay);
      return line;
    }

    final first = await release(ticks: 0);
    expect(first, greaterThan(0));
    expect(await release(ticks: 6), greaterThan(first));
  }, variant: ios);
}
