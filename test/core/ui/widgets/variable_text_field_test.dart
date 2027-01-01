import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/variable_highlight_controller.dart';
import 'package:getman/core/ui/widgets/variable_hover_popover.dart';
import 'package:getman/core/ui/widgets/variable_text_field.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/features/home/presentation/widgets/tab_content_stack.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';

Widget _host(Widget child) => MaterialApp(
  theme: resolveTheme('brutalist')(Brightness.light),
  home: Scaffold(body: child),
);

const _secret = LayeredVariableContext(
  environmentVariables: {'token': 'sample-value-A'},
  environmentSecrets: {'token'},
);

Future<TestGesture> _reveal(WidgetTester tester) async {
  final editor = tester.state<EditableTextState>(find.byType(EditableText));
  final box = editor.renderEditable;
  final token = box.localToGlobal(
    box.getLocalRectForCaret(const TextPosition(offset: 3)).center,
  );
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  addTearDown(mouse.removePointer);
  await mouse.addPointer();
  await mouse.moveTo(token);
  await tester.pump();
  final reveal = find.byIcon(Icons.visibility).hitTestable();
  expect(reveal, findsOneWidget);
  final eye = tester.getCenter(reveal);
  await mouse.moveTo(eye);
  await tester.pump(const Duration(milliseconds: 200));
  await mouse.down(eye);
  await tester.pump();
  await mouse.up();
  await tester.pump();
  expect(find.text('sample-value-A').hitTestable(), findsOneWidget);
  return mouse;
}

void main() {
  const ctx = LayeredVariableContext(
    environmentVariables: {'host': 'example.com', 'token': 'abc'},
    environmentName: 'Staging',
  );

  testWidgets(
    'first focus follows the platform and a later tap moves the saved caret',
    (tester) async {
      final controller = VariableHighlightController(text: 'sample item');
      final focus = FocusNode();
      final sibling = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      addTearDown(sibling.dispose);
      await tester.pumpWidget(
        _host(
          Column(
            children: [
              VariableTextField(
                variables: ctx,
                controller: controller,
                focusNode: focus,
                onChanged: (_) {},
              ),
              TextField(focusNode: sibling),
            ],
          ),
        ),
      );
      final touch =
          defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS;
      focus.requestFocus();
      await tester.pump();
      expect(
        controller.selection.baseOffset,
        touch && !kIsWeb ? controller.text.length : 0,
      );
      expect(controller.selection.extentOffset, controller.text.length);
      const saved = TextSelection(baseOffset: 4, extentOffset: 2);
      controller.selection = saved;
      sibling.requestFocus();
      await tester.pump();
      focus.requestFocus();
      await tester.pump();
      expect(controller.selection, saved);
      sibling.requestFocus();
      await tester.pump();
      final input = tester.state<EditableTextState>(
        find.byType(EditableText).first,
      );
      final render = input.renderEditable;
      final start = render.getLocalRectForCaret(const TextPosition(offset: 0));
      await tester.tapAt(
        render.localToGlobal(start.center),
        kind: touch ? PointerDeviceKind.touch : PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(focus.hasFocus, isTrue);
      expect(controller.selection.isCollapsed, isTrue);
      expect(controller.selection.extentOffset, 0);
    },
    variant: TargetPlatformVariant.all(excluding: {TargetPlatform.fuchsia}),
  );

  testWidgets(
    'a revealed secret cannot follow a direct switch to another tab',
    (tester) async {
      final tab = ValueNotifier(0);
      final controller = VariableHighlightController(text: '{{token}}');
      final focus = FocusNode();
      addTearDown(tab.dispose);
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        _host(
          CallbackShortcuts(
            bindings: {
              const SingleActivator(
                LogicalKeyboardKey.digit2,
                control: true,
              ): () =>
                  tab.value = 1,
            },
            child: ValueListenableBuilder<int>(
              valueListenable: tab,
              builder: (context, index, _) => TabContentStack(
                tabs: const [
                  HttpRequestTabEntity(
                    tabId: 'A',
                    config: HttpRequestConfigEntity(id: 'a'),
                  ),
                  HttpRequestTabEntity(
                    tabId: 'B',
                    config: HttpRequestConfigEntity(id: 'b'),
                  ),
                ],
                activeIndex: index,
                childBuilder: (id) => id == 'B'
                    ? const Text('Tab B')
                    : Align(
                        alignment: Alignment.topLeft,
                        child: VariableTextField(
                          variables: _secret,
                          controller: controller,
                          focusNode: focus,
                          onChanged: (_) {},
                        ),
                      ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      focus.requestFocus();
      await tester.pump();
      await _reveal(tester);
      final visibleValue = find.text('sample-value-A').hitTestable();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(find.text('Tab B'), findsOneWidget);
      expect(visibleValue, findsNothing);
      expect(find.byType(VariableHoverPopover), findsNothing);
      controller.text = 'changed while offstage';
      await tester.pump(const Duration(milliseconds: 350));
      tab.value = 0;
      await tester.pump();
      expect(find.text('changed while offstage'), findsOneWidget);
      expect(find.byType(VariableHoverPopover), findsNothing);
    },
  );

  group('variable card lifetime', () {
    late VariableHighlightController controller;
    late FocusNode focus;

    setUp(() {
      controller = VariableHighlightController(text: '{{token}}');
      focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
    });

    Widget editor([LayeredVariableContext variables = _secret]) => _host(
      VariableTextField(
        variables: variables,
        controller: controller,
        focusNode: focus,
        onChanged: (_) {},
      ),
    );

    testWidgets(
      'a text edit, but not a caret move, removes the revealed value',
      (tester) async {
        await tester.pumpWidget(editor());
        await _reveal(tester);
        controller.selection = const TextSelection.collapsed(offset: 0);
        await tester.pump();
        expect(find.text('sample-value-A').hitTestable(), findsOneWidget);
        controller.text = 'changed';
        await tester.pump();
        expect(find.byType(VariableHoverPopover), findsNothing);
      },
    );

    testWidgets('the same token in a different environment starts hidden', (
      tester,
    ) async {
      await tester.pumpWidget(editor());
      await _reveal(tester);
      await tester.pumpWidget(
        editor(
          const LayeredVariableContext(
            environmentVariables: {'token': 'sample-value-B'},
            environmentSecrets: {'token'},
            environmentName: 'Another environment',
          ),
        ),
      );
      expect(find.byType(VariableHoverPopover), findsNothing);
      expect(find.text('sample-value-A'), findsNothing);
    });

    testWidgets(
      'opening a dialog removes the card even after the dialog closes',
      (tester) async {
        await tester.pumpWidget(editor());
        await _reveal(tester);
        final context = tester.element(find.byType(VariableTextField));
        final dialog = showDialog<void>(
          context: context,
          builder: (_) => const AlertDialog(title: Text('Review')),
        );
        await tester.pump();
        expect(find.byType(VariableHoverPopover), findsNothing);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await dialog;
        expect(find.text('Review'), findsNothing);
        expect(find.byType(VariableHoverPopover), findsNothing);
      },
    );

    testWidgets(
      'a mouse drag selects the revealed value without editing the field',
      (tester) async {
        await tester.pumpWidget(editor());
        focus.requestFocus();
        await tester.pump();
        final mouse = await _reveal(tester);
        final card = find.byType(VariableHoverPopover);
        final value = find.descendant(
          of: card,
          matching: find.byType(EditableText),
        );
        final box = tester.state<EditableTextState>(value).renderEditable;
        Offset caret(int offset) => box.localToGlobal(
          box.getLocalRectForCaret(TextPosition(offset: offset)).center,
        );
        await mouse.moveTo(caret(0));
        await mouse.down(caret(0));
        await tester.pump();
        await mouse.moveTo(caret(6));
        await tester.pump();
        await mouse.moveTo(caret(8));
        await mouse.up();
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          tester.widget<EditableText>(value).controller.selection.isCollapsed,
          isFalse,
        );
        expect(controller.text, '{{token}}');
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('Escape dismisses a card without moving the field focus', (
      tester,
    ) async {
      await tester.pumpWidget(editor());
      focus.requestFocus();
      await tester.pump();
      final mouse = await _reveal(tester);
      // Leave the eye so its own tooltip is no longer in the Escape stack.
      await mouse.moveTo(tester.getCenter(find.text('sample-value-A')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(focus.hasFocus, isTrue);
      controller.selection = const TextSelection.collapsed(offset: 3);
      await tester.pump();
      expect(find.text('token'), findsOneWidget);
      final original = controller.value;
      // The newer suggestions receive Escape first.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.text('token'), findsNothing);
      expect(find.byType(VariableHoverPopover), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(VariableHoverPopover), findsNothing);
      expect(focus.hasFocus, isTrue);
      expect(controller.value, original);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('resize dismisses the card at its old coordinates', (
      tester,
    ) async {
      await tester.pumpWidget(editor());
      await _reveal(tester);
      addTearDown(tester.view.resetPhysicalSize);
      tester.view.physicalSize = const Size(1100, 800);
      await tester.pump();
      expect(find.byType(VariableHoverPopover), findsNothing);
    });

    testWidgets('losing focus of the source view ends reveal', (tester) async {
      void change(int id, ui.ViewFocusState state) {
        tester.binding.handleViewFocusChanged(
          ui.ViewFocusEvent(
            viewId: id,
            state: state,
            direction: ui.ViewFocusDirection.undefined,
          ),
        );
      }

      await tester.pumpWidget(editor());
      await _reveal(tester);
      final id = tester.view.viewId;
      change(id + 1, ui.ViewFocusState.unfocused);
      await tester.pump();
      expect(find.byType(VariableHoverPopover), findsOneWidget);
      change(id, ui.ViewFocusState.unfocused);
      await tester.pump();
      expect(find.byType(VariableHoverPopover), findsNothing);
      change(id, ui.ViewFocusState.focused);
      await tester.pump();
      expect(find.byType(VariableHoverPopover), findsNothing);
    });

    testWidgets('losing window activation ends reveal before resuming', (
      tester,
    ) async {
      await tester.pumpWidget(editor());
      await _reveal(tester);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.byType(VariableHoverPopover), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.byType(VariableHoverPopover), findsNothing);
    });
  });

  testWidgets('typing {{ opens the suggestion overlay', (tester) async {
    final controller = VariableHighlightController();
    final focus = FocusNode();
    await tester.pumpWidget(
      _host(
        VariableTextField(
          variables: ctx,
          controller: controller,
          focusNode: focus,
          onChanged: (_) {},
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '{{');
    await tester.pumpAndSettle();

    expect(find.text('host'), findsOneWidget);
    expect(find.text('token'), findsOneWidget);
  });

  testWidgets('accepting a suggestion inserts {{name}}', (tester) async {
    final controller = VariableHighlightController();
    final focus = FocusNode();
    await tester.pumpWidget(
      _host(
        VariableTextField(
          variables: ctx,
          controller: controller,
          focusNode: focus,
          onChanged: (_) {},
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '{{ho');
    await tester.pumpAndSettle();
    await tester.tap(find.text('host'));
    await tester.pumpAndSettle();

    expect(controller.text, '{{host}}');
  });

  testWidgets('style parameter is forwarded to the inner TextField', (
    tester,
  ) async {
    const testStyle = TextStyle(fontSize: 21, fontWeight: FontWeight.w900);
    final controller = VariableHighlightController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);

    await tester.pumpWidget(
      _host(
        VariableTextField(
          variables: ctx,
          controller: controller,
          focusNode: focus,
          onChanged: (_) {},
          style: testStyle,
        ),
      ),
    );

    final tf = tester.widget<TextField>(find.byType(TextField));
    expect(tf.style?.fontSize, 21);
    expect(tf.style?.fontWeight, FontWeight.w900);
  });

  testWidgets(
    'rebuilding with a different controller/focusNode keeps autocomplete '
    'alive — typing {{ into the swapped-in field opens the overlay '
    '(regression: AUTH type switch bearer→basic reuses the element)',
    (tester) async {
      // The AUTH tab keeps one controller+focusNode pair per field and swaps
      // which pair the (un-keyed) VariableTextField gets when the auth type
      // changes. Without VariableAutocomplete.didUpdateWidget the overlay
      // listeners stay on pair A and the swapped-in field is dead.
      final controllerA = VariableHighlightController();
      final focusA = FocusNode();
      final controllerB = VariableHighlightController();
      final focusB = FocusNode();
      addTearDown(() {
        controllerA.dispose();
        focusA.dispose();
        controllerB.dispose();
        focusB.dispose();
      });

      Widget build(VariableHighlightController c, FocusNode f) => _host(
        VariableTextField(
          variables: ctx,
          controller: c,
          focusNode: f,
          onChanged: (_) {},
        ),
      );

      await tester.pumpWidget(build(controllerA, focusA));
      await tester.pumpWidget(build(controllerB, focusB));

      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), '{{');
      await tester.pumpAndSettle();

      expect(find.text('host'), findsOneWidget);
      expect(find.text('token'), findsOneWidget);
    },
  );

  testWidgets(
    'with no env/collection vars, {{ still offers dynamic variables',
    (tester) async {
      // Regression: when no environment is active (allVariables empty), the
      // field must still offer dynamic built-ins ({{$guid}}, {{$timestamp}}…),
      // exactly like the URL bar — not degrade to a plain field. Dynamics are
      // always suggestable, so the overlay must appear.
      final controller = VariableHighlightController();
      final focus = FocusNode();
      addTearDown(() {
        controller.dispose();
        focus.dispose();
      });
      await tester.pumpWidget(
        _host(
          VariableTextField(
            variables: LayeredVariableContext.empty,
            controller: controller,
            focusNode: focus,
            onChanged: (_) {},
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), '{{time');
      await tester.pumpAndSettle();

      expect(find.text(r'$timestamp'), findsOneWidget);
    },
  );
}
