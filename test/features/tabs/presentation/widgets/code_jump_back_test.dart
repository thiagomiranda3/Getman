// Exercise the public editor gutter and span builder around large reverse
// scrolls. A first frame should depend on its destination and visible rows.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/auris/auris_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/code_find_panel.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  late CodeLineEditingController editor;
  late CodeIndicatorValueNotifier view;
  late CodeScrollController scroll;
  final built = <int>[];
  List<CodeLineRenderParagraph> rows() => view.value!.paragraphs;

  setUp(() {
    built.clear();
    editor = createBoundedCodeController(
      spanBuilder:
          ({
            required context,
            required index,
            required codeLine,
            required textSpan,
            required style,
          }) {
            built.add(index);
            return jsonHighlightSpanBuilder(
              context: context,
              index: index,
              codeLine: codeLine,
              textSpan: textSpan,
              style: style,
            );
          },
    );
    scroll = CodeScrollController();
    addTearDown(editor.dispose);
    addTearDown(scroll.dispose);
    addTearDown(scroll.verticalScroller.dispose);
    addTearDown(scroll.horizontalScroller.dispose);
  });

  Future<void> show(
    WidgetTester tester, {
    bool wrap = true,
    bool hidden = false,
    double width = 620,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: aurisTheme(Brightness.light),
        themeAnimationDuration: Duration.zero,
        home: Scaffold(
          body: SizedBox(
            width: width,
            height: 260,
            child: Offstage(
              offstage: hidden,
              child: TickerMode(
                enabled: !hidden,
                child: JsonCodeEditor(
                  controller: editor,
                  scrollController: scroll,
                  wordWrap: wrap,
                  autofocus: false,
                  indicatorBuilder: (_, _, _, notifier) {
                    view = notifier;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  }

  Future<void> jump(WidgetTester tester, double offset) async {
    built.clear();
    scroll.verticalScroller.jumpTo(offset);
    await tester.pump();
  }

  testWidgets('jump to the start builds visible rows only and preserves Undo', (
    tester,
  ) async {
    const selection = CodeLineSelection(
      baseIndex: 0,
      baseOffset: 6,
      extentIndex: 0,
      extentOffset: 2,
    );
    final source = List.generate(512, (i) => '{"item":$i}').join('\n');
    editor
      ..text = source
      ..selection = selection
      ..clearHistory()
      ..replaceSelection('key');
    final edited = editor.text;
    final caret = editor.selection;
    await show(tester, wrap: false);
    final start = rows().first;
    await jump(tester, scroll.verticalScroller.position.maxScrollExtent);
    expect(rows().last.index, 511);
    await jump(tester, 0);
    expect(rows().first.index, 0);
    expect(rows().first.offset, start.offset);
    expect(rows().first.paragraph, isNot(same(start.paragraph)));
    expect(built, rows().map((row) => row.index));
    expect(editor.selection, caret);
    editor.undo();
    await tester.pump();
    expect(editor.text, source);
    expect(editor.selection, selection);
    editor.redo();
    await tester.pump();
    expect(editor.text, edited);
    await close(tester);
  }, variant: linux);

  for (final wrap in [true, false]) {
    testWidgets(
      'fractional jump with ${wrap ? 'soft wrap' : 'Unicode line separators'}',
      (tester) async {
        final extra = wrap ? 'é 水 🇧🇷 ' * 18 : '🇧🇷\u2028café';
        final source = List.generate(
          500,
          (i) => i % 5 == 0 ? '{"note":"$extra"}' : '{"index":$i}',
        ).join('\n');
        editor
          ..text = source
          ..clearHistory();
        await show(tester, wrap: wrap);
        final top = rows().first.top;
        final unit = rows().first.preferredLineHeight;
        expect(rows().first.height, greaterThan(unit));
        await jump(tester, scroll.verticalScroller.position.maxScrollExtent);
        expect(rows().first.index, greaterThan(400));
        final offset = top + unit * 50.875;
        await jump(tester, offset);
        expect(scroll.verticalScroller.offset, offset);
        expect(rows().first.index, 50);
        expect(rows().first.top, closeTo(-0.875 * unit, 0.01));
        expect(rows().first.height, greaterThan(unit));
        expect(built, rows().map((row) => row.index));
        await jump(tester, 0);
        expect(scroll.verticalScroller.offset, 0);
        expect(rows().first.index, 0);
        expect(rows().first.top, top);
        expect(editor.text, source);
        await close(tester);
      },
      variant: linux,
    );
  }

  testWidgets(
    'a small reverse scroll reveals the previous tall row from below',
    (tester) async {
      final tall = '{"note":"${'accent naïve 🍕 ' * 110}"}';
      editor.text = List.generate(
        100,
        (i) => i == 39 ? tall : '{"index":$i}',
      ).join('\n');
      await show(tester);
      final top = rows().first.top;
      final unit = rows().first.preferredLineHeight;
      final offset = top + 40 * unit;
      await jump(tester, offset);
      final anchor = rows().first;
      expect(anchor.index, 40);
      await jump(tester, offset - unit / 2);
      final previous = rows().first;
      expect(previous.index, 39);
      expect(
        previous.height,
        greaterThan(scroll.verticalScroller.position.viewportDimension),
      );
      expect(previous.bottom, closeTo(unit / 2, 0.01));
      expect(rows()[1].paragraph, same(anchor.paragraph));
      expect(rows()[1].top, closeTo(unit / 2, 0.01));
      await jump(tester, scroll.verticalScroller.offset - unit);
      expect(rows().first.paragraph, same(previous.paragraph));
      expect(rows().first.bottom, closeTo(unit * 1.5, 0.01));
      await close(tester);
    },
    variant: linux,
  );

  testWidgets('Find returns to the first hit after an inactive resize', (
    tester,
  ) async {
    const hint = 'needle';
    final source = [
      '"$hint"',
      for (var i = 1; i < 400; i++)
        if (i % 5 == 0) '"${'tall ' * 42}"' else '$i',
      '"$hint"',
    ].join('\n');
    editor
      ..text = source
      ..selection = const CodeLineSelection.collapsed(index: 400, offset: 1)
      ..clearHistory();
    await show(tester);
    final finder =
        tester.widget<CodeEditor>(find.byType(CodeEditor)).findController!
          ..findMode();
    await tester.pump();
    await tester.enterText(find.byType(TextField), hint);
    await tester.pump(kFindDebounce);
    for (var i = 0; i < 100 && finder.value!.searching; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    await tester.pump();
    expect(finder.value!.result!.matches, hasLength(2));
    expect(editor.selection.startIndex, 400);
    await show(tester, hidden: true, width: 400);
    await show(tester, width: 400);
    await jump(tester, scroll.verticalScroller.position.maxScrollExtent);
    expect(rows().first.index, greaterThan(300));
    built.clear();
    finder.previousMatch();
    await tester.pump();
    expect(editor.selection.startIndex, 0);
    expect(editor.selectedText, hint);
    expect(rows().first.index, 0);
    expect(built, everyElement(lessThanOrEqualTo(rows().last.index)));
    expect(editor.canUndo, isFalse);
    expect(editor.text, source);
    await close(tester);
  }, variant: linux);

  testWidgets('a jump from deep inside a wrapped row still reaches the top', (
    tester,
  ) async {
    final header = '"${'header ' * 30}"';
    final long = '"${'body 隠 🍕 ' * 600}"';
    editor.text = '$header\n42\n$long\n0';
    await show(tester);
    final first = rows().first;
    expect(first.height, greaterThan(first.preferredLineHeight));
    final vertical = scroll.verticalScroller;
    await jump(tester, vertical.position.maxScrollExtent / 2);
    expect(rows().first.index, 2);
    expect(rows().first.top, lessThan(-vertical.position.viewportDimension));
    await jump(tester, 0);
    expect(vertical.offset, 0);
    expect(rows().first.index, 0);
    expect(rows().first.top, first.top);
    await close(tester);
  }, variant: linux);

  testWidgets(
    'Ctrl+Home returns to the first row without overriding the next scroll',
    (tester) async {
      final line = '"${'naïve 🌎 ' * 24}"';
      editor.text = List.generate(
        300,
        (i) => i % 7 == 0 ? line : '$i',
      ).join('\n');
      await show(tester);
      await tester.tap(find.byType(CodeEditor).hitTestable());
      await tester.pump();
      final vertical = scroll.verticalScroller;
      await jump(tester, vertical.position.maxScrollExtent);
      expect(rows().first.index, greaterThan(200));
      built.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(
        editor.selection,
        const CodeLineSelection.collapsed(index: 0, offset: 0),
      );
      expect(rows().first.index, 0);
      expect(rows().first.top, greaterThanOrEqualTo(0));
      expect(built, everyElement(lessThanOrEqualTo(rows().last.index)));
      final later = vertical.position.maxScrollExtent / 2;
      await jump(tester, later);
      await tester.pump();
      expect(vertical.offset, later);
      await close(tester);
    },
    variant: linux,
  );
}
