import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/variable_highlight_controller.dart';
import 'package:getman/core/ui/widgets/variable_text_field.dart';
import 'package:getman/core/utils/layered_variable_context.dart';

Widget _host(Widget child) => MaterialApp(
  theme: resolveTheme('brutalist')(Brightness.light),
  home: Scaffold(body: child),
);

void main() {
  const ctx = LayeredVariableContext(
    environmentVariables: {'host': 'example.com', 'token': 'abc'},
    environmentName: 'Staging',
  );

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
