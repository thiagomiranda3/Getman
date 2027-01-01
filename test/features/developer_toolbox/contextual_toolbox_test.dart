// A real desktop mouse can hold the context-menu button across a frame.
// Sending down and up in one tester.tap hides focus-related cancellation.
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/developer_toolbox/data/local_toolbox_repository.dart';
import 'package:getman/features/developer_toolbox/domain/developer_tool.dart';
import 'package:getman/features/developer_toolbox/presentation/developer_toolbox_dialog.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  const desktop = TargetPlatformVariant({
    TargetPlatform.linux,
    TargetPlatform.macOS,
  });
  const firstLine = '{"field": "original text"}';
  const text = '$firstLine\n{"other":42}';
  final toolbar = find.byType(AdaptiveTextSelectionToolbar);
  final selectAll = find.textContaining(
    RegExp(r'^select all$', caseSensitive: false),
  );
  late CodeLineEditingController controller;
  late FocusNode editor;
  late FocusNode outside;
  late ValueNotifier<bool> present;

  setUp(() {
    controller = createJsonCodeController()..text = text;
    editor = FocusNode();
    outside = FocusNode();
    present = ValueNotifier(true);
  });
  tearDown(() {
    ContextMenuController.removeAny();
    controller.dispose();
    editor.dispose();
    outside.dispose();
    present.dispose();
  });

  Future<void> mount(WidgetTester tester, {bool readOnly = false}) async {
    await tester.pumpWidget(
      RepositoryProvider.value(
        value: const RunDeveloperTool(LocalToolboxRepository()),
        child: MaterialApp(
          theme: resolveThemeData(
            'classic',
            Brightness.light,
            isCompact: false,
          ).copyWith(platform: defaultTargetPlatform),
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: ValueListenableBuilder<bool>(
                    valueListenable: present,
                    builder: (context, visible, child) =>
                        visible ? child! : const SizedBox(),
                    child: JsonCodeEditor(
                      controller: controller,
                      focusNode: editor,
                      readOnly: readOnly,
                      autofocus: false,
                    ),
                  ),
                ),
                TextButton(
                  focusNode: outside,
                  onPressed: outside.requestFocus,
                  child: const Text('Outside'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    editor.requestFocus();
    await tester.pump();
    expect(editor.hasPrimaryFocus, isTrue);
  }

  Future<void> showMenu(
    WidgetTester tester, {
    bool selected = false,
    bool quick = false,
  }) async {
    if (selected) {
      controller.selection = const CodeLineSelection(
        baseIndex: 0,
        baseOffset: firstLine.length,
        extentIndex: 0,
        extentOffset: 0,
      );
      await tester.pump();
    }
    final point =
        tester.getTopLeft(find.byType(CodeEditor)) + const Offset(96, 15);
    final secondary = await tester.startGesture(
      point,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump(Duration(milliseconds: quick ? 16 : 150));
    await secondary.up();
    await tester.pump();
    expect(toolbar, findsOneWidget);
    expect(selectAll.hitTestable(), findsOneWidget);
    if (selected) expect(controller.selectedText, firstLine);
  }

  Future<TestGesture> pressMenuButton(
    WidgetTester tester,
    Finder button,
  ) async {
    final mouse = await tester.startGesture(
      tester.getCenter(button.hitTestable()),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect(button.hitTestable(), findsOneWidget);
    expect(editor.hasPrimaryFocus, isTrue);
    return mouse;
  }

  Future<void> holdClick(WidgetTester tester, Finder button) async {
    final mouse = await pressMenuButton(tester, button);
    await mouse.up();
    await tester.pump();
  }

  for (final readOnly in [false, true]) {
    testWidgets('Select All survives a held click, readOnly=$readOnly', (
      tester,
    ) async {
      await mount(tester, readOnly: readOnly);
      await showMenu(tester);
      expect(controller.selection.isCollapsed, isTrue);
      var selected = 0;
      controller.addListener(() {
        if (controller.selectedText == text) selected++;
      });
      await holdClick(tester, selectAll);
      expect(controller.selectedText, text);
      expect(selected, 1);
      expect(controller.text, text);
      expect(editor.hasPrimaryFocus, isTrue);
      expect(toolbar, findsNothing);
    }, variant: desktop);

    testWidgets(
      'Toolbox opens once with the original selection, readOnly=$readOnly',
      (tester) async {
        await mount(tester, readOnly: readOnly);
        await showMenu(tester, selected: true);
        expect(
          find
              .textContaining(RegExp(r'^copy$', caseSensitive: false))
              .hitTestable(),
          findsOneWidget,
        );
        expect(
          find.textContaining(RegExp(r'^(cut|paste)$', caseSensitive: false)),
          readOnly ? findsNothing : findsNWidgets(2),
        );
        await holdClick(tester, find.text('Developer Toolbox'));
        expect(toolbar, findsNothing);
        await tester.pumpAndSettle();
        expect(find.byType(DeveloperToolboxDialog), findsOneWidget);
        final dialog = tester.widget<DeveloperToolboxDialog>(
          find.byType(DeveloperToolboxDialog),
        );
        expect(dialog.selection, firstLine);
        expect(dialog.initial, DeveloperTool.json);
        expect(controller.text, text);
        expect(editor.hasFocus, isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(DeveloperToolboxDialog), findsNothing);
        expect(controller.selectedText, firstLine);
        expect(editor.hasPrimaryFocus, isTrue);
      },
      variant: desktop,
    );
  }

  testWidgets('Escape dismisses just the menu before selection', (
    tester,
  ) async {
    await mount(tester);
    await showMenu(tester, selected: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(toolbar, findsNothing);
    expect(controller.selectedText, firstLine);
    expect(editor.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(controller.selection.isCollapsed, isTrue);
  }, variant: desktop);

  testWidgets('a quick secondary click keeps tools for the selection', (
    tester,
  ) async {
    await mount(tester);
    await showMenu(tester, selected: true, quick: true);
    expect(find.text('Developer Toolbox'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
  }, variant: desktop);

  for (final selected in [false, true]) {
    testWidgets('Escape cancels a press before mouse up, selected=$selected', (
      tester,
    ) async {
      await mount(tester);
      await showMenu(tester, selected: selected);
      final button = selected ? find.text('Developer Toolbox') : selectAll;
      final mouse = await pressMenuButton(tester, button);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await mouse.up();
      await tester.pump();
      expect(toolbar, findsNothing);
      expect(find.byType(DeveloperToolboxDialog), findsNothing);
      expect(controller.selectedText, selected ? firstLine : '');
      expect(editor.hasFocus, isTrue);
    }, variant: desktop);
  }

  testWidgets('a fresh click in the same editor dismisses the menu', (
    tester,
  ) async {
    await mount(tester);
    await showMenu(tester, selected: true);
    await tester.tapAt(
      tester.getCenter(find.byType(CodeEditor)),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(Duration.zero);
    expect(toolbar, findsNothing);
    expect(editor.hasFocus, isTrue);
  }, variant: desktop);

  testWidgets('a replaced document disarms an already pressed action', (
    tester,
  ) async {
    await mount(tester, readOnly: true);
    await showMenu(tester, selected: true);
    final mouse = await pressMenuButton(tester, find.text('Developer Toolbox'));
    controller.text = 'replacement';
    await mouse.up();
    await tester.pump();
    expect(toolbar, findsNothing);
    expect(find.byType(DeveloperToolboxDialog), findsNothing);
    expect(controller.text, 'replacement');
  }, variant: desktop);

  testWidgets('removing the editor closes its menu', (tester) async {
    await mount(tester);
    await showMenu(tester, selected: true);
    present.value = false;
    await tester.pump();
    await tester.pump();
    expect(toolbar, findsNothing);
  }, variant: desktop);

  for (final pointer in [false, true]) {
    testWidgets('leaving the editor closes the menu, pointer=$pointer', (
      tester,
    ) async {
      await mount(tester);
      await showMenu(tester, selected: true);
      if (pointer) {
        final mouse = await tester.startGesture(
          tester.getCenter(find.text('Outside')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 16));
        expect(toolbar, findsNothing);
        await mouse.up();
        await tester.pump();
      } else {
        outside.requestFocus();
        await tester.pump();
      }
      expect(toolbar, findsNothing);
      expect(editor.hasFocus, isFalse);
      expect(outside.hasPrimaryFocus, isTrue);
      expect(controller.text, text);
    }, variant: desktop);
  }
}
