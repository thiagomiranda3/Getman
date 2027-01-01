// Desktop keyboard, pointer and caret behavior in the mounted request editor.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/features/tabs/presentation/widgets/body_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/code_find_panel.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/response/large_body_find_view.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  late CodeLineEditingController controller;
  setUp(() => controller = createJsonCodeController());
  tearDown(() => controller.dispose());

  Future<void> mount(
    WidgetTester tester, {
    bool hidden = false,
    double scale = 1,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Offstage(
            offstage: hidden,
            child: TickerMode(
              enabled: !hidden,
              child: BodyCodeEditor(
                controller: controller,
                variableContext: LayeredVariableContext.empty,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> settleSearch(
    WidgetTester tester,
    CodeFindController finder,
  ) async {
    for (var i = 0; i < 100 && finder.value!.searching; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    await tester.pump();
    expect(finder.value!.searching, isFalse);
  }

  testWidgets(
    'returning to a folded hit leaves it closed until the next action',
    (tester) async {
      const filler = 256;
      final source = '{\n${'  "name": 0,\n' * filler}  "id": 1\n}\n';
      controller.text = source;
      await mount(tester);
      final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
      final finder = editor.findController!..findMode();
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'id');
      await tester.pump(kFindDebounce);
      await settleSearch(tester, finder);
      expect(controller.selectedText, 'id');
      controller.collapseChunk(0, filler + 2);
      await mount(tester, hidden: true);
      await settleSearch(tester, finder);
      await mount(tester);
      expect(controller.codeLines.first.chunkParent, isTrue);
      expect(find.text('1/1'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down).hitTestable());
      await tester.pump();
      expect(controller.codeLines.first.chunkParent, isFalse);
      expect(controller.selection.startIndex, filler + 1);
      expect(controller.selectedText, 'id');
      expect(controller.text, source);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('explicit find reveals folded text without taking Redo away', (
    tester,
  ) async {
    const source = '{\n  "id": 1\n}\nend';
    controller
      ..text = source
      ..collapseChunk(0, 2)
      ..clearHistory()
      ..text = 'edited id';
    await mount(tester);
    controller.undo();
    await tester.pump();
    expect(controller.codeLines.first.chunkParent, isTrue);
    final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
    final finder = editor.findController!..findMode();
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'id');
    await tester.pump(kFindDebounce);
    await settleSearch(tester, finder);
    expect(controller.selectedText, 'id');
    expect(controller.codeLines.first.chunkParent, isFalse);
    await mount(tester, hidden: true);
    await mount(tester);
    expect(controller.canRedo, isTrue);
    await settleSearch(tester, finder);
    await tester.tap(find.byType(CodeEditor).hitTestable());
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(controller.text, 'edited id');
    await settleSearch(tester, finder);
    expect(finder.value!.result!.matches, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 600));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'passive search after Undo keeps Redo if the editor has lost focus',
    (tester) async {
      controller.text = '{"id":1}';
      await mount(tester);
      controller
        ..clearHistory()
        ..replaceSelection(' ');
      final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
      final finder = editor.findController!..findMode();
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'id');
      await tester.pump(kFindDebounce);
      await settleSearch(tester, finder);
      expect(controller.selectedText, 'id');
      controller.undo();
      final caret = controller.selection;
      expect(controller.canRedo, isTrue);
      await settleSearch(tester, finder);
      expect(finder.value!.result!.matches, hasLength(1));
      expect(controller.canRedo, isTrue);
      expect(controller.selection, caret);
      controller.redo();
      await settleSearch(tester, finder);
      expect(controller.text, ' {"id":1}');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 600));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  for (final windowed in [false, true]) {
    testWidgets(
      'narrow Find preserves the query and controls, windowed=$windowed',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 400);
        controller.text = windowed
            ? '${'x' * (maxRenderedLineChars + 1)}${'key ' * 12000}'
            : 'key\n' * 12000;
        await mount(tester, scale: 1.5);
        final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
        editor.findController!.findMode();
        await tester.pump();
        await tester.pump();
        final field = find.byType(TextField);
        await tester.enterText(field, 'key');
        await tester.pump(kFindDebounce);
        final input = tester.widget<TextField>(field);
        final editable = find.descendant(
          of: field,
          matching: find.byType(EditableText),
        );
        expect(tester.getSize(editable).width, greaterThanOrEqualTo(80));
        for (
          var i = 0;
          i < 200 && find.text('1/12000').evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(find.text('1/12000'), findsOneWidget);
        const selection = TextSelection(baseOffset: 2, extentOffset: 0);
        input.controller!.selection = selection;
        for (final size in [
          const Size(320, 400),
          const Size(1024, 560),
          const Size(300, 360),
        ]) {
          tester.view.physicalSize = size;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
          expect(tester.takeException(), isNull);
          expect(tester.getSize(editable).width, greaterThanOrEqualTo(80));
          final current = tester.widget<TextField>(field);
          expect(current.focusNode!.hasPrimaryFocus, isTrue);
          expect(current.controller, same(input.controller));
          expect(current.controller!.selection, selection);
          expect(find.byTooltip('Previous match').hitTestable(), findsOne);
          expect(find.byTooltip('Next match').hitTestable(), findsOne);
          expect(find.byTooltip('Close search').hitTestable(), findsOne);
        }
        await tester.tap(find.byTooltip('Previous match'));
        await tester.pump();
        expect(find.text('12000/12000'), findsOneWidget);
        await tester.tap(find.byTooltip('Next match'));
        await tester.pump();
        expect(find.text('1/12000'), findsOneWidget);
        await tester.tap(find.byTooltip('Close search'));
        await tester.pump();
        expect(field, findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 600));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'Ctrl+Alt+F focuses the visible find input, windowed=$windowed',
      (tester) async {
        final body = windowed ? 'x' * (maxRenderedLineChars + 1) : '1';
        final source = 'id: $body';
        controller.text = source;
        await mount(tester);
        final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
        editor.focusNode!.requestFocus();
        await tester.pump();
        controller.selection = const CodeLineSelection(
          baseIndex: 0,
          baseOffset: 0,
          extentIndex: 0,
          extentOffset: 2,
        );
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        await tester.pump();
        final input = tester.widget<TextField>(
          find.byType(TextField).hitTestable(),
        );
        expect(input.focusNode!.hasPrimaryFocus, isTrue);
        expect(input.controller!.text, 'id');
        tester.testTextInput.enterText('next query');
        await tester.pump();
        expect(input.controller!.text, 'next query');
        expect(controller.text, source);
        // Let both browser worker responses settle before the fake clock
        // closes. Neither the selected query nor the new one owns the body.
        await tester.pump(kFindDebounce);
        for (var i = 0; i < 200 && find.text('0/0').evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(find.text('0/0'), findsOneWidget);
        expect(input.focusNode!.hasPrimaryFocus, isTrue);
        expect(controller.text, source);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 600));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }

  testWidgets(
    'multiline search stays editable, scrolls and keeps the panel shortcuts',
    (tester) async {
      const lines = 2048;
      controller.text = List.filled(lines, '{"id":0}').join('\n');
      await mount(tester);
      final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
      final finder = editor.findController!;
      editor.focusNode!.requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      const modifier = LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
      expect(finder.value, isNotNull);
      await tester.pump();
      expect(find.byType(CodeFindPanel), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'id');
      await tester.pump(kFindDebounce);

      await settleSearch(tester, finder);
      expect(finder.value!.result!.matches.length, lines);
      expect(finder.allMatchSelections!.length, inInclusiveRange(2, 100));
      expect(controller.selectedText, 'id');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(controller.selection.startIndex, 1);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(controller.selection.startIndex, 0);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(controller.selection.startIndex, lines - 1);
      expect(finder.allMatchSelections!.last.startIndex, lines - 1);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await tester.pump();
      expect(controller.selection.startIndex, 0);
      editor.focusNode!.requestFocus();
      await tester.pump();
      controller.replaceSelection('edited');
      final caret = controller.selection;
      await settleSearch(tester, finder);
      expect(finder.value!.result!.matches.length, lines - 1);
      expect(controller.selection, caret);
      expect(controller.text, startsWith('{"edited":0}\n'));
      expect(find.byType(CodeEditor), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      expect(finder.value, isNull);
      expect(controller.selection, caret);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'oversized line keeps full content and restores editing when find closes',
    (tester) async {
      final text = '${'x' * (maxRenderedLineChars + 1)} target';
      controller.text = text;
      await mount(tester);
      await tester.pump(const Duration(milliseconds: 120));
      final finder =
          tester.widget<CodeEditor>(find.byType(CodeEditor)).findController!
            ..findMode();
      await tester.pump();
      expect(find.byType(LargeBodyFindView), findsOneWidget);
      expect(find.byType(CodeEditor), findsNothing);
      expect(finder.value!.searching, isFalse);
      await tester.enterText(
        find.byKey(const ValueKey('large_find_field')),
        'target',
      );
      await tester.pump(kFindDebounce);
      for (var i = 0; i < 100 && find.text('1/1').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(find.text('1/1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('large_find_close')));
      await tester.pump();
      expect(find.byType(CodeEditor), findsOneWidget);
      expect(controller.text, text);
      controller.replaceSelection('!');
      expect(controller.text, '!$text');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}
