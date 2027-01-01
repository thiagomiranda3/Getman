// Paint synthetic JavaScript as text only. To time paste and editing, add
// --dart-define=GETMAN_MEASURE_SCRIPT_KIB=32 to the focused Flutter test.
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/auris/auris_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/scripting/presentation/widgets/scripts_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

String _source(int length, {bool descriptive = false}) {
  final result = StringBuffer('const expected=[');
  const suffix = 'null];';
  for (var i = 1; ; i++) {
    final item = descriptive
        ? '{"id":$i,"ok":true,"message":"Sample item $i will be available '
              'in the next stage of this synthetic workflow."},'
        : '{"id":1,"ok":true},';
    if (result.length + item.length + suffix.length > length) break;
    result.write(item);
  }
  return '$result$suffix'.padRight(length);
}

TextSpan _span(
  BuildContext context,
  CodeLineEditingController controller,
  TextSpan original,
) => controller.buildTextSpan(
  context: context,
  index: 0,
  textSpan: original,
  style: const TextStyle(),
);

Widget _editor(CodeLineEditingController controller) => MaterialApp(
  theme: aurisTheme(Brightness.light),
  home: Scaffold(
    body: JsonCodeEditor(controller: controller, autofocus: false),
  ),
);

void main() {
  testWidgets('only script lines above 2048 UTF-16 units lose color', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    final controller = createScriptCodeController();
    addTearDown(controller.dispose);

    // A surrogate pair counts twice. Shrinking the same line must also
    // restore the ordinary per-token colors immediately.
    for (final size in [2048, 2049, 2047]) {
      final source = _source(size).replaceFirst('"id"', '"🐦"');
      expect(source.length, size);
      controller.text = source;
      final raw = TextSpan(text: source);
      final span = _span(context, controller, raw);
      expect(span.toPlainText(), source);
      if (size <= 2048) {
        expect(span.children, isNotEmpty);
      } else {
        expect(identical(span, raw), isTrue);
      }
    }
    final json = createJsonCodeController();
    addTearDown(json.dispose);
    final source = '{"label":"${'x' * 2048}"}';
    json.text = source;
    expect(_span(context, json, TextSpan(text: source)).children, isNotEmpty);
  });

  testWidgets('editing after the ellipsis keeps the complete script for Undo', (
    tester,
  ) async {
    final source = '${_source(18 * 1024)}// tail';
    final controller = createScriptCodeController()..text = source;
    addTearDown(controller.dispose);
    await tester.pumpWidget(_editor(controller));
    expect(tester.takeException(), isNull);
    controller.selection = CodeLineSelection(
      baseIndex: 0,
      baseOffset: source.length - 4,
      extentIndex: 0,
      extentOffset: source.length,
    );
    expect(controller.selectedText, 'tail');
    controller.replaceSelection('end');
    await tester.pump();
    expect(controller.text, source.replaceFirst('tail', 'end'));
    controller.undo();
    await tester.pump();
    expect(controller.text, source);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  const maxKiB = int.fromEnvironment('GETMAN_MEASURE_SCRIPT_KIB');
  if (maxKiB > 0) {
    testWidgets('measure single-line script paste and typing', (tester) async {
      // Warm the grammar, theme and editor before measuring. Keep timings
      // descriptive, since these are debug builds with different clocks.
      await _measure(tester, 1, warmUp: true);
      for (final kib in [1, 2, 3, 4, 8, 16, 32, 64]) {
        if (kib > maxKiB) break;
        await _measure(tester, kib);
        if (kib <= 8) await _measure(tester, kib, descriptive: true);
      }
    });
  }
}

Future<void> _measure(
  WidgetTester tester,
  int kib, {
  bool descriptive = false,
  bool warmUp = false,
}) async {
  final source = _source(kib * 1024, descriptive: descriptive);
  for (final script in [false, true]) {
    final controller = script
        ? createScriptCodeController()
        : createBoundedCodeController(
            spanBuilder: ({
              required context,
              required index,
              required codeLine,
              required textSpan,
              required style,
            }) => codeLinePaintSpan(codeLine, textSpan),
          );
    addTearDown(controller.dispose);
    await tester.pumpWidget(_editor(controller));
    final paste = Stopwatch()..start();
    controller.replaceSelection(source);
    await tester.pump();
    paste.stop();
    expect(controller.text, source);

    final edits = <int>[];
    final spans = <int>[];
    for (final char in 'abcdefg'.split('')) {
      final edit = Stopwatch()..start();
      controller.replaceSelection(
        char,
        const CodeLineSelection(
          baseIndex: 0,
          baseOffset: 6,
          extentIndex: 0,
          extentOffset: 7,
        ),
      );
      await tester.pump();
      edit.stop();
      edits.add(edit.elapsedMicroseconds);
      final context = tester.element(find.byType(Scaffold));
      final raw = TextSpan(text: controller.text);
      final watch = Stopwatch()..start();
      final span = _span(context, controller, raw);
      watch.stop();
      spans.add(watch.elapsedMicroseconds);
      expect(span.toPlainText(), source.replaceRange(6, 7, char));
    }
    edits.sort();
    spans.sort();
    if (!warmUp) {
      debugPrintSynchronously(
        'SCRIPT ${script ? 'script' : 'plain'} kib=$kib '
        'sample=${descriptive ? 'descriptive' : 'dense'} '
        'pasteUs=${paste.elapsedMicroseconds} '
        'editMedianUs=${edits[edits.length ~/ 2]} '
        'spanMedianUs=${spans[spans.length ~/ 2]}',
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
  }
}
