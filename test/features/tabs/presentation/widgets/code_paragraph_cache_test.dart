// Check layout reuse and document history through the public editor gutter.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/auris/auris_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  late CodeLineEditingController editor;
  late CodeIndicatorValueNotifier view;
  late CodeScrollController scroll;
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  setUp(() {
    editor = createJsonCodeController();
    scroll = CodeScrollController();
    addTearDown(editor.dispose);
    addTearDown(scroll.dispose);
    addTearDown(scroll.verticalScroller.dispose);
    addTearDown(scroll.horizontalScroller.dispose);
  });

  Future<void> show(
    WidgetTester tester, {
    bool readOnly = false,
    bool inactive = false,
    double width = 680,
    bool wrap = false,
    Brightness brightness = Brightness.light,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: aurisTheme(brightness),
        themeAnimationDuration: Duration.zero,
        home: Scaffold(
          body: SizedBox(
            width: width,
            height: 240,
            child: Offstage(
              offstage: inactive,
              child: TickerMode(
                enabled: !inactive,
                child: JsonCodeEditor(
                  controller: editor,
                  scrollController: scroll,
                  wordWrap: wrap,
                  autofocus: false,
                  readOnly: readOnly,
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

  List<CodeLineRenderParagraph> rows() => view.value!.paragraphs;

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.takeException(), isNull);
  }

  testWidgets('typing and paste preserve Undo without caching every revision', (
    tester,
  ) async {
    final first = '{"value":"${'a' * 4000}"}';
    const fixed = '{"fixed":true}';
    final source = '$first\n$fixed\n$fixed';
    editor
      ..text = source
      ..selection = CodeLineSelection.collapsed(
        index: 0,
        offset: first.length - 2,
      )
      ..clearHistory();
    await show(tester);
    final original = rows().first.paragraph;
    final unchanged = rows().last.paragraph;
    expect(rows()[1].paragraph, same(unchanged));
    for (var i = 0; i < 12; i++) {
      final offset = editor.selection.extentOffset;
      editor.edit(
        TextEditingValue(
          text: editor.extentLine.text.replaceRange(offset, offset, 'x'),
          selection: TextSelection.collapsed(offset: offset + 1),
        ),
      );
      await tester.pump();
      expect(rows().last.paragraph, same(unchanged));
    }
    final changed = rows().first.paragraph;
    final result = editor.text;
    editor.undo();
    await tester.pump();
    expect(editor.text, source);
    expect(editor.canUndo, isFalse);
    expect(editor.selection.extentOffset, first.length - 2);
    expect(rows().first.paragraph, isNot(same(original)));
    // A frame or selection overlay can still own an evicted paragraph.
    expect(
      original.getRangeRects(const TextRange(start: 0, end: 1)),
      isNotEmpty,
    );
    editor.redo();
    await tester.pump();
    expect(editor.text, result);
    expect(rows().first.paragraph, isNot(same(changed)));
    final restored = rows().first.paragraph;
    editor
      ..selectAll()
      ..replaceSelection('{"pasted":"🍕"}');
    await tester.pump();
    expect(rows(), hasLength(1));
    editor.undo();
    await tester.pump();
    expect(editor.selectedText, result);
    expect(rows().first.paragraph, isNot(same(restored)));
    await close(tester);
  }, variant: linux);

  testWidgets(
    'replacing an inactive response releases old rows before returning',
    (tester) async {
      const source = '{"version":0}\n{"stable":true}';
      void load(String text) => installReadOnlyDocument(
        editor,
        CodeLineEditingValue(codeLines: text.codeLines),
      );
      load(source);
      await show(tester, readOnly: true);
      final first = rows().first.paragraph;
      final stable = rows().last.paragraph;
      await show(tester, readOnly: true, inactive: true);
      for (var i = 1; i <= 15; i++) {
        load('{"version":$i}\n{"stable":true}');
        await tester.pump();
      }
      await show(tester, readOnly: true);
      expect(find.byType(CodeEditor).hitTestable(), findsOneWidget);
      expect(rows().first.length, '{"version":15}'.length);
      expect(rows().last.paragraph, same(stable));
      load(source);
      await tester.pump();
      expect(editor.canUndo, isFalse);
      expect(editor.canRedo, isFalse);
      expect(rows().first.paragraph, isNot(same(first)));
      expect(rows().last.paragraph, same(stable));
      await close(tester);
    },
    variant: linux,
  );

  testWidgets('scroll reuses overlapping rows and retires distant ones', (
    tester,
  ) async {
    const selection = CodeLineSelection(
      baseIndex: 0,
      baseOffset: 6,
      extentIndex: 0,
      extentOffset: 2,
    );
    editor
      ..text = List.generate(80, (i) => '{"index":$i}').join('\n')
      ..selection = selection;
    await show(tester);
    final first = rows().first.paragraph;
    final overlap = rows().last;
    final vertical = scroll.verticalScroller;
    final shift = overlap.preferredLineHeight * 2;
    vertical.jumpTo(shift);
    await tester.pump();
    expect(vertical.offset, shift);
    expect(rows().first.index, greaterThan(0));
    expect(
      rows().firstWhere((row) => row.index == overlap.index).paragraph,
      same(overlap.paragraph),
    );
    vertical.jumpTo(vertical.position.maxScrollExtent);
    await tester.pump();
    expect(rows().last.index, 79);
    final bottom = rows().first;
    vertical.jumpTo(vertical.position.maxScrollExtent - shift);
    await tester.pump();
    expect(rows().first.index, lessThan(bottom.index));
    expect(
      rows().firstWhere((row) => row.index == bottom.index).paragraph,
      same(bottom.paragraph),
    );
    vertical.jumpTo(0);
    await tester.pump();
    expect(rows().first.index, 0);
    expect(rows().first.paragraph, isNot(same(first)));
    expect(editor.selection, selection);
    await close(tester);
  }, variant: linux);

  testWidgets(
    'wrapped text and token colors follow width and theme on the first frame',
    (tester) async {
      editor.text = '{"name":"${'abc ' * 45}"}';
      await show(tester, wrap: true);
      final wide = rows().first.paragraph;
      await show(tester, wrap: true, width: 300);
      final narrow = rows().first.paragraph;
      expect(narrow.lineCount, greaterThan(wide.lineCount));
      const key = TextPosition(offset: 3);
      final color = narrow.getSpanForPosition(key)!.style!.color;
      await show(tester, wrap: true, width: 300, brightness: Brightness.dark);
      final dark = rows().first.paragraph;
      expect(dark.getSpanForPosition(key)!.style!.color, isNot(color));
      expect(dark, isNot(same(narrow)));
      await close(tester);
    },
    variant: linux,
  );
}
