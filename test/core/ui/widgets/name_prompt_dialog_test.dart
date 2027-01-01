import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/theme/themes/editorial/editorial_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/field_hint.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/l10n/l10n.dart';

void main() {
  testWidgets('named fields retain the Material placeholder size and style', (
    tester,
  ) async {
    for (final theme in [
      brutalistTheme(Brightness.light),
      editorialTheme(Brightness.dark, isCompact: true),
    ]) {
      for (final (hint, style) in [
        (english.requestName, null),
        (english.urlHint, theme.textTheme.titleLarge),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    TextField(
                      style: style,
                      decoration: InputDecoration(hintText: hint),
                    ),
                    TextField(
                      style: style,
                      decoration: InputDecoration(
                        hint: fieldHint(context, hint, inputStyle: style),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final fields = find.byType(TextField);
        final labels = find.text(hint);
        expect(labels, findsNWidgets(2));
        expect(tester.getSize(fields.last), tester.getSize(fields.first));
        expect(tester.getSize(labels.last), tester.getSize(labels.first));
        final original = tester.widget<Text>(labels.first);
        final named = tester.widget<Text>(labels.last);
        expect(named.style, original.style);
        expect(named.maxLines, original.maxLines);
        expect(named.overflow, original.overflow);
      }
    }
  });

  Future<void> pump(
    WidgetTester tester, {
    required ValueChanged<String> onConfirm,
    String? initial,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => NamePromptDialog.show(
                context,
                title: 'NAME',
                initialText: initial,
                onConfirm: onConfirm,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('confirm is disabled while the field is empty', (tester) async {
    final confirmed = <String>[];
    await pump(tester, onConfirm: confirmed.add);

    final saveButton = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'SAVE'),
    );
    expect(saveButton.onPressed, isNull, reason: 'empty -> disabled');

    await tester.enterText(find.byType(TextField), 'My Folder');
    await tester.pump();
    final enabled = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'SAVE'),
    );
    expect(enabled.onPressed, isNotNull, reason: 'non-empty -> enabled');

    await tester.tap(find.widgetWithText(TextButton, 'SAVE'));
    await tester.pumpAndSettle();
    expect(confirmed, ['My Folder']);
  });

  testWidgets('whitespace-only input keeps confirm disabled', (tester) async {
    await pump(tester, onConfirm: (_) {});
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    final saveButton = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'SAVE'),
    );
    expect(saveButton.onPressed, isNull);
  });

  testWidgets('Enter and a simultaneous click confirm only once', (
    tester,
  ) async {
    final names = <String>[];
    await pump(tester, initial: 'Draft', onConfirm: names.add);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration, isNotNull);
    final save = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'SAVE'),
    );
    field.onSubmitted!('Draft');
    save.onPressed!();
    await tester.pumpAndSettle();
    expect(names, ['Draft']);
    expect(find.text('open').hitTestable(), findsOneWidget);
  });
}
