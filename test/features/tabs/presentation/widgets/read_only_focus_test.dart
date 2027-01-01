// A read-only editor can be removed immediately after Find restores focus.
// Never wait for the mobile blink callback before removing the editor.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  testWidgets(
    'a focused read-only editor can disappear on the next frame',
    (tester) async {
      final controller = createJsonCodeController()..text = 'response';
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: Scaffold(
            body: JsonCodeEditor(
              controller: controller,
              autofocus: false,
              focusNode: focus,
              readOnly: true,
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pump();
      expect(focus.hasPrimaryFocus, isTrue);
      controller.selectAll();
      await tester.pump();
      expect(controller.selectedText, 'response');
      final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
      await tester.pumpWidget(const SizedBox.shrink());
      // Advance only after disposal to expose a late callback.
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.takeException(), isNull);
      expect(editor.showCursorWhenReadOnly, isFalse);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
