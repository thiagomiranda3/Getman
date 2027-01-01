// Cross-theme layout checks for editor tools and import previews.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/domain/logic/request_files.dart';
import 'package:getman/features/tabs/presentation/widgets/request_file_dialog.dart';
import 'package:getman/features/tabs/presentation/widgets/tool_dialog.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:google_fonts/google_fonts.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final id in appThemes.keys) {
    for (final brightness in Brightness.values) {
      for (final compact in [false, true]) {
        testWidgets('$id $brightness compact=$compact wraps short tools', (
          tester,
        ) async {
          tester.view.physicalSize = const Size(1200, 840);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final theme = resolveThemeData(id, brightness, isCompact: compact);
          final layout = theme.extension<AppLayout>()!;
          final accent =
              theme.textButtonTheme.style?.foregroundColor?.resolve({}) ??
              theme.colorScheme.primary;
          final surface = theme.colorScheme.surface;
          final backdrop = Color.alphaBlend(
            theme.dialogTheme.backgroundColor ?? surface,
            surface,
          );
          final ink =
              Color.alphaBlend(accent, backdrop).computeLuminance() + .05;
          final base = backdrop.computeLuminance() + .05;
          expect(ink / base >= 4.5 || base / ink >= 4.5, isTrue);
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: ToolDialog(
                'Tools',
                [
                  const Text('Hint'),
                  const TextField(
                    decoration: InputDecoration(labelText: 'Name'),
                  ),
                  ListTile(title: const Text('Entry'), onTap: () {}),
                ],
                icon: Icons.code,
                actions: [
                  FilledButton(onPressed: () {}, child: const Text('Save')),
                ],
              ),
            ),
          );
          await tester.pump();
          final hint = tester.getRect(find.text('Hint'));
          final field = tester.getRect(find.byType(TextField));
          final list = tester.getRect(find.byType(ListView));
          final save = tester.getRect(find.byType(FilledButton));
          expect(
            field.top - hint.bottom,
            greaterThanOrEqualTo(layout.controlSpacing),
          );
          expect(list.height, lessThan(layout.settingsDialogHeight));
          expect(save.top, greaterThan(list.bottom));
          expect(
            tester.getRect(find.byType(TextButton)).right,
            lessThan(save.left),
          );
          expect(find.text('Entry').hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  testWidgets(
    'narrow tool keeps long localized actions outside the scroll area',
    (tester) async {
      tester.view.physicalSize = const Size(340, 670);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var applied = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: resolveThemeData(
            'brutalist',
            Brightness.light,
            isCompact: false,
          ),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('pt'),
          home: ToolDialog(
            'Histórico',
            [for (var i = 0; i < 80; i++) ListTile(title: Text('Item $i'))],
            actions: [
              FilledButton(
                onPressed: () => applied = true,
                child: const Text('Restaurar versão anterior'),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final save = find.byType(FilledButton);
      final rect = tester.getRect(save);
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.getRect(save), rect);
      expect(find.text('Item 0').hitTestable(), findsNothing);
      await tester.tap(save);
      expect(applied, isTrue);
    },
  );

  for (final cancel in [false, true]) {
    testWidgets('preview ignores late clicks after closing (cancel=$cancel)', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: resolveThemeData('glass', Brightness.light, isCompact: false),
          home: const Scaffold(),
        ),
      );
      final host = tester.element(find.byType(Scaffold));
      final outer = showDialog<void>(
        context: host,
        builder: (_) => const AlertDialog(title: Text('Parent')),
      );
      await tester.pumpAndSettle();
      final result = showImportSelection(
        tester.element(find.text('Parent')),
        readRequests((
          text: 'GET https://example.test/a',
          sensitive: false,
          har: false,
        )),
        har: true,
      );
      await tester.pumpAndSettle();
      final submit = tester
          .widget<FilledButton>(find.byType(FilledButton))
          .onPressed!;
      final dismiss = tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'CANCEL'))
          .onPressed!;
      final edit = tester
          .widget<CheckboxListTile>(find.byType(CheckboxListTile).last)
          .onChanged!;
      if (cancel) {
        dismiss();
      } else {
        submit();
        edit(false);
      }
      submit();
      await tester.pumpAndSettle();
      final choice = await result;
      expect(choice?.selected, cancel ? null : {0});
      expect(find.text('Parent'), findsOneWidget);
      Navigator.of(host).pop();
      await tester.pumpAndSettle();
      await outer;
    });
  }

  testWidgets('preview preserves selection and keeps HAR credentials opt-in', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: resolveThemeData('glass', Brightness.dark, isCompact: false),
        home: const Scaffold(),
      ),
    );
    final requests = readRequests((
      text: 'GET https://example.test/a\n###\nGET https://example.test/b',
      sensitive: false,
      har: false,
    ));
    final result = showImportSelection(
      tester.element(find.byType(Scaffold)),
      requests,
      har: true,
    );
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNWidgets(3));
    await tester.tap(find.byType(CheckboxListTile).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('IMPORT (1)'));
    await tester.pumpAndSettle();
    final choice = await result;
    expect(choice?.selected, {0});
    expect(choice?.allow, isFalse);
  });
}
