import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/openapi/normalized_api.dart';
import 'package:getman/features/collections/presentation/widgets/spec_import_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/spec_import_preview.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../support/test_file_picker.dart';

class _MockNetworkService extends Mock implements NetworkService;

const _badYaml =
    'openapi: 3.0.0\ninfo:\n  title: Demo\n'
    '  title: synthetic-private-value\npaths: {}';
const _validYaml =
    'openapi: 3.0.0\ninfo:\n  title: Fixed\npaths:\n  /pets:\n    get: {}';
const _picker = MethodChannel('miguelruivo.flutter.plugins.filepicker');

const _spec = '''
{
  "openapi": "3.0.0",
  "info": {"title": "Demo"},
  "servers": [{"url": "https://api.example.com"}],
  "paths": {
    "/users": {"get": {"summary": "List", "tags": ["Users"]}},
    "/pets": {"get": {"summary": "Pets", "tags": ["Pets"]}}
  }
}
''';

Future<void> _open(
  WidgetTester tester,
  void Function(ImportResult) onImport, {
  NetworkService? networkService,
  Locale? locale,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: brutalistTheme(Brightness.light),
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => SpecImportDialog.show(
              context,
              networkService: networkService, // null: paste-only paths
              onImport: onImport,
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

void main() {
  installTestFilePicker();

  for (final (code, expected) in [
    (
      'en',
      'Invalid YAML at line 4, column 3. '
          'Rename or remove the duplicate key.',
    ),
    (
      'pt',
      'YAML inválido na linha 4, coluna 3. '
          'Renomeie ou remova a chave repetida.',
    ),
    (
      'es',
      'YAML no válido en la línea 4, columna 3. '
          'Cambia el nombre de la clave repetida o elimínala.',
    ),
  ]) {
    testWidgets(
      'YAML paste identifies the location and accepts a fix ($code)',
      (tester) async {
        final accepted = <ImportResult>[];
        final locale = Locale(code);
        final strings = lookupAppLocalizations(locale);
        await _open(tester, accepted.add, locale: locale);
        await tester.tap(find.text(strings.paste));
        await tester.pumpAndSettle();
        final input = find.byType(TextField);
        await tester.enterText(input, _badYaml);
        await tester.tap(find.text(strings.parse));
        await tester.pump();
        final error = find.byType(SpecImportErrorText);
        final message = tester.widget<SpecImportErrorText>(error).message;
        expect(message, isNot(contains('synthetic-private')));
        expect(message, expected);
        expect(
          tester
              .widget<TextButton>(
                find.widgetWithText(TextButton, strings.importAction),
              )
              .onPressed,
          isNull,
        );
        expect(tester.widget<TextField>(input).controller!.text, _badYaml);
        await tester.enterText(input, _validYaml);
        await tester.pump();
        expect(error, findsNothing);
        await tester.tap(find.text(strings.parse));
        await tester.pumpAndSettle();
        await tester.tap(find.text(strings.importAction));
        await tester.pumpAndSettle();
        expect(accepted.single.root.name, 'Fixed');
      },
    );
  }

  testWidgets('a fetched document never echoes an unknown YAML tag', (
    tester,
  ) async {
    final service = _MockNetworkService();
    when(
      () => service.request(
        url: any(named: 'url'),
        method: 'GET',
      ),
    ).thenAnswer(
      (_) async => const HttpResponseEntity(
        statusCode: 200,
        body: 'openapi: 3.0.0\nx: !!synthetic-private-tag value',
        headers: {},
        durationMs: 1,
      ),
    );
    await _open(
      tester,
      (_) => fail('Unexpected import'),
      networkService: service,
    );
    await tester.tap(find.text('URL'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'https://example.test/api');
    await tester.tap(find.text('FETCH'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SpecImportErrorText>(find.byType(SpecImportErrorText))
          .message,
      'Invalid YAML at line 2, column 4. Check the YAML tag.',
    );
  });

  testWidgets('large YAML file errors keep location through the worker', (
    tester,
  ) async {
    final accepted = <ImportResult>[];
    var input = '$_badYaml\n#${'x' * 65537}';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _picker,
      (_) async => [
        {'name': 'synthetic-private-file.yaml', 'bytes': utf8.encode(input)},
      ],
    );
    await _open(tester, accepted.add);
    await tester.tap(find.text('PICK FILE'));
    await tester.pump();
    final error = find.byType(SpecImportErrorText);
    for (var i = 0; i < 400 && error.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    final message = tester.widget<SpecImportErrorText>(error).message;
    expect(message, isNot(contains('synthetic-private')));
    expect(message, contains('line 4, column 3'));
    expect(message, contains('duplicate key'));
    expect(accepted, isEmpty);
    input = _validYaml;
    await tester.tap(find.text('PICK FILE'));
    await tester.pumpAndSettle();
    expect(error, findsNothing);
    await tester.tap(find.text('IMPORT'));
    await tester.pumpAndSettle();
    expect(accepted.single.root.name, 'Fixed');
  });

  testWidgets('file reader failures never echo a platform path or exception', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _picker,
      (_) async => throw PlatformException(
        code: 'private',
        message: 'synthetic-private-file.yaml',
      ),
    );
    await _open(tester, (_) => fail('Unexpected import'));
    await tester.tap(find.text('PICK FILE'));
    await tester.pumpAndSettle();
    expect(find.text(english.readFailed), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
  });

  for (final change in ['edit', 'away and back', 'source', 'newer paste']) {
    testWidgets('ignore a late URL preview after $change', (tester) async {
      final service = _MockNetworkService();
      final pending = Completer<HttpResponseEntity>();
      when(
        () => service.request(
          url: any(named: 'url'),
          method: 'GET',
        ),
      ).thenAnswer((_) => pending.future);
      await _open(tester, (_) {}, networkService: service);
      await tester.tap(find.text('URL'));
      await tester.pumpAndSettle();
      const original = 'https://example.test/first';
      await tester.enterText(find.byType(TextField), original);
      await tester.tap(find.text('FETCH'));
      await tester.pump();
      if (change == 'edit' || change == 'away and back') {
        await tester.enterText(
          find.byType(TextField),
          'https://example.test/other',
        );
        if (change == 'away and back') {
          await tester.enterText(find.byType(TextField), original);
        }
      } else {
        await tester.tap(find.text('PASTE'));
        await tester.pumpAndSettle();
        if (change == 'newer paste') {
          await tester.enterText(
            find.byType(TextField),
            _spec.replaceAll('Users', 'Latest'),
          );
          await tester.tap(find.text('PARSE'));
        }
      }
      await tester.pump();
      pending.complete(
        const HttpResponseEntity(
          statusCode: 200,
          body: _spec,
          headers: {},
          durationMs: 1,
        ),
      );
      await tester.pump();
      expect(find.text('Users'), findsNothing);
      expect(find.byType(SpecImportErrorText), findsNothing);
      if (change == 'newer paste') {
        expect(find.text('Latest'), findsOneWidget);
      } else {
        expect(find.byType(SpecImportPreview), findsNothing);
      }
      await tester.pumpAndSettle();
    });
  }

  testWidgets('a late picker cannot replace a paste or report its error', (
    tester,
  ) async {
    final file = Completer<Object?>();
    const picker = MethodChannel('miguelruivo.flutter.plugins.filepicker');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      picker,
      (_) => file.future,
    );
    await _open(tester, (_) {});
    await tester.tap(find.text('PICK FILE'));
    await tester.pump();
    await tester.tap(find.text('PASTE'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      _spec.replaceAll('Users', 'Latest'),
    );
    await tester.tap(find.text('PARSE'));
    await tester.pump();
    file.complete([
      {'name': 'old.json', 'bytes': utf8.encode(_spec)},
    ]);
    await tester.idle();
    await tester.pump();
    expect(find.text('Latest'), findsOneWidget);
    expect(find.text('Users'), findsNothing);
    expect(find.byType(SpecImportErrorText), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('a previous preview cannot submit the newer document', (
    tester,
  ) async {
    final accepted = <ImportResult>[];
    final input = _spec.replaceAll('\n', ' ');
    await _open(tester, accepted.add);
    await tester.tap(find.text('PASTE'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), input);
    await tester.tap(find.text('PARSE'));
    await tester.pumpAndSettle();
    final stale = tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'IMPORT'))
        .onPressed!;
    await tester.tap(find.text('LOAD ANOTHER'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      input.replaceFirst('Demo', 'Latest'),
    );
    // Browser text metrics can push the action below the fold on re-entry.
    await tester.ensureVisible(find.text('PARSE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PARSE').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('LOAD ANOTHER'), findsOneWidget);
    stale();
    await tester.pumpAndSettle();
    expect(accepted, isEmpty);
    await tester.tap(find.text('IMPORT'));
    await tester.pumpAndSettle();
    expect(accepted.single.root.name, 'Latest');
  });

  for (final cancel in [true, false]) {
    testWidgets('a closing preview cannot import again (cancel=$cancel)', (
      tester,
    ) async {
      final accepted = <ImportResult>[];
      await _open(tester, accepted.add);
      await tester.tap(find.text('PASTE'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), _spec);
      await tester.tap(find.text('PARSE'));
      await tester.pumpAndSettle();
      final submit = tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'IMPORT'))
          .onPressed!;
      await tester.tap(find.text(cancel ? 'CANCEL' : 'IMPORT'));
      submit();
      await tester.pumpAndSettle();
      expect(accepted, hasLength(cancel ? 0 : 1));
      expect(find.text('open').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'large spec parses in background and publishes a complete preview',
    (tester) async {
      await _open(tester, (_) {});
      await tester.tap(find.text('PASTE'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        '${' ' * 65537}$_spec',
      );
      final parse = find.widgetWithText(TextButton, 'PARSE');
      await tester.tap(parse);
      await tester.pump();
      // Native parsing waits for an isolate. On web compute can already
      // finish in this turn. Neither frame may offer a second parse.
      if (kIsWeb && parse.evaluate().isEmpty) {
        expect(find.byType(SpecImportPreview), findsOneWidget);
      } else {
        expect(tester.widget<TextButton>(parse).onPressed, isNull);
      }
      for (
        var i = 0;
        i < 1000 && find.byType(SpecImportPreview).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(find.text('Users'), findsOneWidget);
      expect(find.text('Pets'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('paste → preview lists folders, import fires callback', (
    tester,
  ) async {
    ImportResult? captured;
    await _open(tester, (r) => captured = r);

    // Switch to the Paste tab and enter the spec.
    await tester.tap(find.text('PASTE'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, _spec);
    await tester.tap(find.widgetWithText(TextButton, 'PARSE'));
    await tester.pumpAndSettle();

    // Preview shows both folders. (In this fixture the `/pets` operation's
    // summary is also "Pets", so it appears once as the folder name and once
    // as the request-leaf name — hence findsWidgets, not findsOneWidget.)
    expect(find.text('Users'), findsOneWidget);
    expect(find.text('Pets'), findsWidgets);

    await tester.tap(find.widgetWithText(TextButton, 'IMPORT'));
    await tester.pumpAndSettle();

    expect(captured, isNotNull);
    expect(captured!.root.name, 'Demo');
    expect(captured!.root.children, hasLength(2));
    expect(captured!.environments, hasLength(1));
  });

  testWidgets('deselecting a folder excludes it from the import', (
    tester,
  ) async {
    ImportResult? captured;
    await _open(tester, (r) => captured = r);
    await tester.tap(find.text('PASTE'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, _spec);
    await tester.tap(find.widgetWithText(TextButton, 'PARSE'));
    await tester.pumpAndSettle();

    // Uncheck the "Pets" folder checkbox.
    final petsCheckbox = find.descendant(
      of: find.ancestor(of: find.text('Pets'), matching: find.byType(Row)),
      matching: find.byType(Checkbox),
    );
    await tester.tap(petsCheckbox.first);
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'IMPORT'));
    await tester.pumpAndSettle();

    expect(captured!.root.children, hasLength(1));
    expect(captured!.root.children.single.name, 'Users');
  });

  testWidgets('deselecting a single leaf prunes just that request', (
    tester,
  ) async {
    ImportResult? captured;
    await _open(tester, (r) => captured = r);
    await tester.tap(find.text('PASTE'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, _spec);
    await tester.tap(find.widgetWithText(TextButton, 'PARSE'));
    await tester.pumpAndSettle();

    // Uncheck the 'List' request leaf (the only child of the Users folder).
    final listCheckbox = find.descendant(
      of: find.ancestor(of: find.text('List'), matching: find.byType(Row)),
      matching: find.byType(Checkbox),
    );
    await tester.tap(listCheckbox.first);
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'IMPORT'));
    await tester.pumpAndSettle();

    expect(captured!.root.children, hasLength(1));
    expect(captured!.root.children.single.name, 'Pets');
  });

  testWidgets(
    'a JSON-valid but type-wrong paste that cannot be coerced surfaces an '
    'error instead of a silent no-op',
    (tester) async {
      // schema {"type": 5} throws TypeError (not FormatException) deep in
      // the sampler — the paste path must message-ify it, not swallow it.
      const uncoercible =
          '{"openapi":"3.0.0","info":{"title":"T"},"paths":{"/x":{"post":'
          '{"requestBody":{"content":{"application/json":'
          '{"schema":{"type":5}}}}}}}}';
      await _open(tester, (_) {});
      await tester.tap(find.text('PASTE'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, uncoercible);
      await tester.tap(find.widgetWithText(TextButton, 'PARSE'));
      await tester.pump();

      expect(find.byType(SpecImportErrorText), findsOneWidget);
      expect(find.textContaining('Import failed'), findsOneWidget);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'a coercible type-wrong paste ({"info":{"title":5}}) imports what it '
    'can instead of silently doing nothing',
    (tester) async {
      const coercible = '{"openapi":"3.0.0","info":{"title":5},"paths":{}}';
      await _open(tester, (_) {});
      await tester.tap(find.text('PASTE'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, coercible);
      await tester.tap(find.widgetWithText(TextButton, 'PARSE'));
      await tester.pump();

      // Parse succeeded: step 2 (preview) is shown, no error text.
      expect(find.text('LOAD ANOTHER'), findsOneWidget);
      expect(find.byType(SpecImportErrorText), findsNothing);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('a malformed paste shows the error and disables IMPORT', (
    tester,
  ) async {
    await _open(tester, (_) {});
    await tester.tap(find.text('PASTE'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'not a spec at all');
    await tester.tap(find.widgetWithText(TextButton, 'PARSE'));
    await tester.pumpAndSettle();

    expect(find.byType(SpecImportErrorText), findsOneWidget);
    final import = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'IMPORT'),
    );
    expect(import.onPressed, isNull);
  });

  testWidgets('LOAD ANOTHER resets back to the source input', (tester) async {
    // Minified: the paste controller keeps its text across the reset, and a
    // multi-line spec would re-render the paste editor at maxLines (12) —
    // overflowing the 600px test surface (see the layout note in the report).
    final oneLineSpec = _spec.replaceAll('\n', ' ');
    await _open(tester, (_) {});
    await tester.tap(find.text('PASTE'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, oneLineSpec);
    await tester.tap(find.widgetWithText(TextButton, 'PARSE'));
    await tester.pumpAndSettle();
    expect(find.text('LOAD ANOTHER'), findsOneWidget);

    await tester.tap(find.text('LOAD ANOTHER'));
    await tester.pumpAndSettle();

    // Back on step 1: the source input is shown, the preview is gone and
    // IMPORT is disabled again.
    expect(find.widgetWithText(TextButton, 'PARSE'), findsOneWidget);
    expect(find.text('Users'), findsNothing);
    final import = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'IMPORT'),
    );
    expect(import.onPressed, isNull);
  });

  group('URL source', () {
    testWidgets('FETCH parses the fetched spec into the preview', (
      tester,
    ) async {
      final service = _MockNetworkService();
      when(
        () => service.request(
          url: any(named: 'url'),
          method: any(named: 'method'),
        ),
      ).thenAnswer(
        (_) async => const HttpResponseEntity(
          statusCode: 200,
          body: _spec,
          headers: {},
          durationMs: 5,
        ),
      );

      await _open(tester, (_) {}, networkService: service);
      await tester.tap(find.text('URL'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'https://example.com/openapi.json',
      );
      await tester.tap(find.widgetWithText(TextButton, 'FETCH'));
      await tester.pumpAndSettle();

      verify(
        () => service.request(
          url: 'https://example.com/openapi.json',
          method: 'GET',
        ),
      ).called(1);
      expect(find.text('Users'), findsOneWidget);
    });

    testWidgets('a failed fetch surfaces a Fetch failed error', (tester) async {
      final service = _MockNetworkService();
      when(
        () => service.request(
          url: any(named: 'url'),
          method: any(named: 'method'),
        ),
      ).thenThrow(Exception('offline'));

      await _open(tester, (_) {}, networkService: service);
      await tester.tap(find.text('URL'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'https://x.dev/s');
      await tester.tap(find.widgetWithText(TextButton, 'FETCH'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Fetch failed'), findsOneWidget);
      expect(find.textContaining('selected file'), findsNothing);
      expect(find.textContaining('offline'), findsNothing);
    });

    testWidgets('FETCH with an empty URL asks for one', (tester) async {
      await _open(tester, (_) {}, networkService: _MockNetworkService());
      await tester.tap(find.text('URL'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'FETCH'));
      await tester.pumpAndSettle();

      expect(find.text('Enter a URL to fetch.'), findsOneWidget);
    });

    testWidgets('FETCH without a network service reports unavailable', (
      tester,
    ) async {
      await _open(tester, (_) {});
      await tester.tap(find.text('URL'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'FETCH'));
      await tester.pumpAndSettle();

      expect(find.text('Remote fetch is unavailable.'), findsOneWidget);
    });

    testWidgets(
      'CANCEL during a slow fetch that later succeeds does not setState a '
      'defunct State',
      (tester) async {
        final completer = Completer<HttpResponseEntity>();
        final service = _MockNetworkService();
        when(
          () => service.request(
            url: any(named: 'url'),
            method: any(named: 'method'),
          ),
        ).thenAnswer((_) => completer.future);

        await _open(tester, (_) {}, networkService: service);
        await tester.tap(find.text('URL'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'https://x/slow');
        await tester.tap(find.widgetWithText(TextButton, 'FETCH'));
        await tester.pump();

        // Close the dialog mid-fetch, then let the fetch complete.
        await tester.tap(find.widgetWithText(TextButton, 'CANCEL'));
        await tester.pumpAndSettle();
        completer.complete(
          const HttpResponseEntity(
            statusCode: 200,
            body: _spec,
            headers: {},
            durationMs: 5,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CANCEL during a slow fetch that later fails does not setState a '
      'defunct State',
      (tester) async {
        final completer = Completer<HttpResponseEntity>();
        final service = _MockNetworkService();
        when(
          () => service.request(
            url: any(named: 'url'),
            method: any(named: 'method'),
          ),
        ).thenAnswer((_) => completer.future);

        await _open(tester, (_) {}, networkService: service);
        await tester.tap(find.text('URL'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'https://x/slow');
        await tester.tap(find.widgetWithText(TextButton, 'FETCH'));
        await tester.pump();

        await tester.tap(find.widgetWithText(TextButton, 'CANCEL'));
        await tester.pumpAndSettle();
        completer.completeError(Exception('offline'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      },
    );
  });
}
