// Widget tests for CodeExportDialog: target selection updates generated code,
// all targets appear in dropdown, and CLOSE dismisses the dialog.
// Pure StatefulWidget with no bloc dependency.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/theme/themes/glass/glass_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/code_gen_service.dart';
import 'package:getman/features/tabs/presentation/widgets/code_export_dialog.dart';
import 'package:getman/l10n/l10n.dart';

const _config = HttpRequestConfigEntity(
  id: 'export-test',
  url: 'https://example.com/api',
);

Widget _buildDirect() {
  return MaterialApp(
    theme: brutalistTheme(Brightness.light),
    home: const Scaffold(body: CodeExportDialog(config: _config)),
  );
}

void main() {
  testWidgets(
    'renders generated_code_text and all CodeGenTarget items in dropdown',
    (tester) async {
      await tester.pumpWidget(_buildDirect());
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('generated_code_text')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('code_gen_target_dropdown')),
        findsOneWidget,
      );

      // Open the dropdown.
      await tester.tap(find.byKey(const ValueKey('code_gen_target_dropdown')));
      await tester.pumpAndSettle();

      for (final target in CodeGenTarget.values) {
        expect(find.text(target.label), findsWidgets);
      }
    },
  );

  testWidgets('selecting a different target updates the generated code', (
    tester,
  ) async {
    await tester.pumpWidget(_buildDirect());
    await tester.pumpAndSettle();

    // Capture initial code (cURL is default).
    final initialText = (tester.widget(
      find.byKey(const ValueKey('generated_code_text')),
    ) as SelectableText).data!;

    // Switch to Python.
    await tester.tap(find.byKey(const ValueKey('code_gen_target_dropdown')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Python — requests').last);
    await tester.pumpAndSettle();

    final updatedText = (tester.widget(
      find.byKey(const ValueKey('generated_code_text')),
    ) as SelectableText).data!;

    expect(updatedText, isNot(equals(initialText)));
  });

  testWidgets('copy acknowledges the exact displayed snippet in place', (
    tester,
  ) async {
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(_buildDirect());
    final snippet = tester.widget<SelectableText>(
      find.byKey(const ValueKey('generated_code_text')),
    );
    final copy = find.text('COPY');
    final position = tester.getRect(copy);
    await tester.tap(copy);
    await tester.pump();
    expect(copied, snippet.data);
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(tester.getRect(copy), position);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('CLOSE button dismisses the dialog', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () => CodeExportDialog.show(ctx, _config),
            child: const Text('OPEN'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    expect(find.text('GENERATE CODE'), findsOneWidget);

    await tester.tap(find.text('CLOSE'));
    await tester.pumpAndSettle();

    expect(find.text('GENERATE CODE'), findsNothing);
  });

  testWidgets('no overflow', (tester) async {
    await tester.pumpWidget(_buildDirect());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final (locale, size, glass) in [
    ('pt', const Size(320, 480), false),
    ('es', const Size(800, 320), false),
    ('en', const Size(760, 360), true),
  ]) {
    testWidgets(
      '2x in $locale, $size can select, inspect and copy a long example',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        addTearDown(tester.view.reset);
        String? copied;
        final messenger = tester.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String;
            }
            return null;
          });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        final l10n = lookupAppLocalizations(Locale(locale));
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(locale),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            theme: glass
                ? glassTheme(Brightness.dark)
                : brutalistTheme(Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: const Scaffold(),
          ),
        );
        final done = CodeExportDialog.show(
          tester.element(find.byType(Scaffold)),
          _config.copyWith(
            url: 'https://{{host}}/foo?name={{unknown}}',
            body: [
              'first',
              for (var line = 0; line < 160; line++) 'example row $line',
              'last',
            ].join('\n'),
          ),
          vars: const {'host': 'synthetic.example'},
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final target = find.byKey(const ValueKey('code_gen_target_dropdown'));
        final copy = find.text(l10n.copy);
        final close = find.text(l10n.close);
        final buttons = [tester.getRect(copy), tester.getRect(close)];
        expect(copy.hitTestable(), findsOneWidget);
        expect(close.hitTestable(), findsOneWidget);
        await tester.tap(target);
        await tester.pumpAndSettle();
        final python = find.text(CodeGenTarget.pythonRequests.label).last;
        await tester.ensureVisible(python);
        await tester.pumpAndSettle();
        await tester.tap(python);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(python.hitTestable(), findsOneWidget);
        final notice = find.textContaining(switch (locale) {
          'pt' => 'credenciais',
          'es' => 'credenciales',
          _ => 'credentials',
        });
        await tester.ensureVisible(notice);
        await tester.pumpAndSettle();
        expect(
          notice.hitTestable(at: const Alignment(0, -0.95)),
          findsOneWidget,
        );
        final preview = find.byKey(const ValueKey('generated_code_text'));
        await tester.ensureVisible(preview);
        await tester.pumpAndSettle();
        final snippet = tester.widget<SelectableText>(preview).data;
        expect(snippet, contains('import requests'));
        expect(snippet, contains('synthetic.example'));
        expect(snippet, contains('{{unknown}}'));
        expect(snippet, contains('example row 159'));
        expect(snippet, contains('last'));
        expect(tester.getTopLeft(preview).dy, lessThan(buttons.first.top));
        expect([tester.getRect(copy), tester.getRect(close)], buttons);
        await tester.tap(copy);
        await tester.pumpAndSettle();
        expect(copied, snippet);
        expect(find.byIcon(Icons.check), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        await tester.tap(close);
        await tester.pumpAndSettle();
        await done;
        expect(find.byType(CodeExportDialog), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'generation failures show no raw details and cannot copy an older result',
    (tester) async {
      Widget app(HttpRequestConfigEntity config) => MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(body: CodeExportDialog(config: config)),
      );
      await tester.pumpWidget(app(_config));
      expect(find.byKey(const ValueKey('generated_code_text')), findsOneWidget);
      await tester.pumpWidget(app(const _BrokenExample()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('private-detail'), findsNothing);
      expect(find.byKey(const ValueKey('generated_code_text')), findsNothing);
      final copyButton = find.ancestor(
        of: find.text('COPY'),
        matching: find.byWidgetPredicate((widget) => widget is TextButton),
      );
      expect(tester.widget<TextButton>(copyButton).onPressed, isNull);
      await tester.pumpWidget(app(_config));
      expect(find.byKey(const ValueKey('generated_code_text')), findsOneWidget);
    },
  );
}

class _BrokenExample extends HttpRequestConfigEntity {
  const new() : super(id: 'broken');
  @override
  Map<String, String> get enabledHeaders => throw StateError('private-detail');
}
