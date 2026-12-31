// test/features/collections/presentation/widgets/export_api_docs_dialog_test.dart
import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/theme/themes/glass/glass_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/collections/presentation/widgets/export_api_docs_dialog.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class _MockCollectionsBloc extends Mock implements CollectionsBloc;

/// Capture exports, including successful native saves, entirely in memory.
class _ExportPicker extends FilePickerPlatform {
  final calls = <Map<String, Object?>>[];
  Future<Uri?> Function() save = () async => null;
  Completer<void> reached = Completer<void>();

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) {
    calls.add({
      'fileName': fileName,
      'bytes': bytes,
      'allowedExtensions': darwinOptions.saveExtensions,
    });
    if (!reached.isCompleted) reached.complete();
    return save();
  }
}

class _MockEnvironmentsBloc extends Mock implements EnvironmentsBloc;

class _MockSettingsBloc extends Mock implements SettingsBloc;

void main() {
  const node = CollectionNodeEntity(
    id: 'r',
    name: 'My API',
    children: [
      CollectionNodeEntity(
        id: 'a',
        name: 'Ping',
        isFolder: false,
        config: HttpRequestConfigEntity(
          id: 'c',
          url: 'https://api.test.com/ping',
        ),
      ),
    ],
  );

  test('buildExport: OpenAPI JSON produces .openapi.json content', () {
    final out = buildExport(node, null, ExportDocFormat.openApiJson);
    expect(out.fileName, 'my_api.openapi.json');
    expect(out.ext, ['json']);
    expect(out.content.contains('"openapi": "3.0.3"'), isTrue);
  });

  test('buildExport: OpenAPI YAML produces .openapi.yaml content', () {
    final out = buildExport(node, null, ExportDocFormat.openApiYaml);
    expect(out.fileName, 'my_api.openapi.yaml');
    expect(out.ext, ['yaml']);
    expect(out.content.startsWith('openapi:'), isTrue);
  });

  test('buildExport: Markdown produces .md content', () {
    final out = buildExport(node, null, ExportDocFormat.markdown);
    expect(out.fileName, 'my_api.md');
    expect(out.ext, ['md']);
    expect(out.content.startsWith('# My API'), isTrue);
  });

  test('buildExport reports no warnings for a clean absolute URL', () {
    final out = buildExport(node, null, ExportDocFormat.openApiJson);
    expect(out.warnings, isEmpty);
  });

  test('buildExport surfaces a warning for an unresolvable server URL', () {
    final out = buildExport(
      const CollectionNodeEntity(
        id: 'r',
        name: 'API',
        children: [
          CollectionNodeEntity(
            id: 'a',
            name: 'x',
            isFolder: false,
            config: HttpRequestConfigEntity(id: 'c', url: 'orphan/path'),
          ),
        ],
      ),
      null,
      ExportDocFormat.openApiJson,
    );
    expect(out.warnings, isNotEmpty);
    expect(out.warnings.first, contains('Could not determine'));
  });

  group('ExportApiDocsDialog widget', () {
    // The node's URL leads with a `{{base}}` template — the one server shape
    // CollectionToApiDoc resolves against an environment — so resolution is
    // observable in the exported content.
    const templatedNode = CollectionNodeEntity(
      id: 'r',
      name: 'My API',
      children: [
        CollectionNodeEntity(
          id: 'a',
          name: 'Ping',
          isFolder: false,
          config: HttpRequestConfigEntity(id: 'c', url: '{{base}}/ping'),
        ),
      ],
    );
    final prodEnv = EnvironmentEntity(
      id: 'e1',
      name: 'Prod',
      variables: const {'base': 'https://api.test.com'},
    );

    late _MockEnvironmentsBloc envsBloc;
    late _MockSettingsBloc settingsBloc;
    late _MockCollectionsBloc collectionsBloc;
    late _ExportPicker picker;
    final confirm = find.byKey(const ValueKey('export_confirm'));
    const orphanNode = CollectionNodeEntity(
      id: 'r',
      name: 'API',
      isFolder: false,
      config: HttpRequestConfigEntity(
        id: 'c',
        url: 'private-url?query=private-detail',
      ),
    );
    const saveError =
        'Could not save the file. Try again or choose another location.';

    setUp(() {
      envsBloc = _MockEnvironmentsBloc();
      settingsBloc = _MockSettingsBloc();
      when(() => envsBloc.state)
          .thenReturn(EnvironmentsState(environments: [prodEnv]));
      when(() => envsBloc.stream).thenAnswer((_) => const Stream.empty());
      when(() => settingsBloc.state).thenReturn(
        const SettingsState(
          settings: SettingsEntity(activeEnvironmentId: 'e1'),
        ),
      );
      when(() => settingsBloc.stream).thenAnswer((_) => const Stream.empty());
      collectionsBloc = _MockCollectionsBloc();
      when(() => collectionsBloc.stream)
          .thenAnswer((_) => const Stream.empty());
      final original = FilePickerPlatform.instance;
      picker = _ExportPicker();
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = original);
    });

    Future<void> export(WidgetTester tester, {bool twice = false}) async {
      // The serializer worker runs outside the widget test's fake clock.
      await tester.runAsync(() async {
        picker.reached = Completer<void>();
        await tester.tap(confirm);
        if (twice) await tester.tap(confirm);
        await picker.reached.future.timeout(const Duration(seconds: 10));
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
    }

    Future<void> openDialog(
      WidgetTester tester, {
      CollectionNodeEntity node = templatedNode,
      String language = 'en',
      ThemeData? theme,
      double scale = 1,
      bool twice = false,
    }) async {
      when(() => collectionsBloc.state)
          .thenReturn(CollectionsState(collections: [node]));
      await tester.pumpWidget(
        MaterialApp(
          theme: theme ?? brutalistTheme(Brightness.light),
          locale: Locale(language),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: MultiBlocProvider(
            providers: [
              BlocProvider<CollectionsBloc>.value(value: collectionsBloc),
              BlocProvider<EnvironmentsBloc>.value(value: envsBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => ExportApiDocsDialog.show(context, node),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      if (twice) {
        final open = tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'open'))
            .onPressed!;
        open();
        open();
      } else {
        await tester.tap(find.text('open'));
      }
      await tester.pumpAndSettle();
    }

    Map<String, Object?> savedArgs() => picker.calls.single;
    String savedContent() => utf8.decode(savedArgs()['bytes']! as Uint8List);

    DropdownButton<String?> envDropdown(WidgetTester tester) {
      return tester.widget<DropdownButton<String?>>(
        find.byKey(const ValueKey('export_env_dropdown')),
      );
    }

    // Start the real worker and change the inputs in the same turn, before
    // the isolate can post a result. Wait on the action, not a timing guess.
    Future<void> duringExport(WidgetTester tester, VoidCallback change) async {
      final start =
          tester.widget<TextButton>(confirm).onPressed!
              as Future<void> Function();
      await tester.runAsync(() async {
        final pending = start();
        change();
        await pending;
      });
      await tester.pump();
    }

    for (final (size, lang, review) in [
      (const Size(930, 410), 'en', 'literal values and response examples'),
      (const Size(340, 450), 'pt', 'valores literais e exemplos de respostas'),
      (
        const Size(340, 450),
        'es',
        'valores literales y ejemplos de respuestas',
      ),
    ]) {
      testWidgets(
        'sharing note and save error are readable at large type in $lang',
        (tester) async {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = size;
          addTearDown(tester.view.reset);
          await openDialog(tester, language: lang, scale: 1.5);
          expect(MediaQuery.sizeOf(tester.element(confirm)), size);
          expect(tester.takeException(), isNull);

          final note = find.textContaining(review);
          expect(note, findsOneWidget);
          await Scrollable.ensureVisible(tester.element(note), alignment: 0.5);
          await tester.pump();
          expect(note.hitTestable(), findsOneWidget);
          expect(confirm.hitTestable(), findsOneWidget);
          picker.save = () async =>
              throw PlatformException(code: 'private-code');
          await export(tester);

          final l10n = lookupAppLocalizations(Locale(lang));
          expect(find.text(l10n.saveFailed).hitTestable(), findsOneWidget);
          expect(confirm.hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'the frosted dialog keeps save errors visible on a short screen',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(930, 410);
        addTearDown(tester.view.reset);
        await openDialog(tester, theme: glassTheme(Brightness.dark));
        picker.save = () async => throw PlatformException(code: 'fail');
        await export(tester);

        expect(find.text(saveError).hitTestable(), findsOneWidget);
        expect(confirm.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('same-frame double opening and dismissal own only one route', (
      tester,
    ) async {
      await openDialog(tester, twice: true);
      expect(find.byType(ExportApiDocsDialog), findsOneWidget);
      final cancel = tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'CANCEL'))
          .onPressed!;
      cancel();
      cancel();
      await tester.pumpAndSettle();
      expect(find.text('open').hitTestable(), findsOneWidget);
      expect(picker.calls, isEmpty);
    });

    testWidgets('closing during preparation never opens a picker', (
      tester,
    ) async {
      await openDialog(tester);
      final cancel = tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'CANCEL'))
          .onPressed!;
      await duringExport(tester, cancel);
      await tester.pumpAndSettle();

      expect(find.text('open').hitTestable(), findsOneWidget);
      expect(picker.calls, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a value masked during preparation requires a fresh export', (
      tester,
    ) async {
      await openDialog(tester);
      await duringExport(tester, () {
        when(() => envsBloc.state).thenReturn(
          EnvironmentsState(
            environments: [
              prodEnv.copyWith(secretKeys: {'base'}),
            ],
          ),
        );
      });
      expect(picker.calls, isEmpty);
      expect(
        find.textContaining('Check the selection').hitTestable(),
        findsOneWidget,
      );

      await export(tester);
      expect(savedContent(), isNot(contains('api.test.com')));
      expect(find.textContaining('Check the selection'), findsNothing);
    });

    testWidgets('deleting the selected item blocks the stale export', (
      tester,
    ) async {
      await openDialog(tester);
      when(() => collectionsBloc.state).thenReturn(CollectionsState());
      await tester.tap(confirm);
      await tester.pump();

      expect(
        find.textContaining('no longer available').hitTestable(),
        findsOneWidget,
      );
      expect(picker.calls, isEmpty);
      expect(confirm.hitTestable(), findsOneWidget);
    });

    testWidgets('seeds the environment dropdown from the active environment', (
      tester,
    ) async {
      await openDialog(tester);
      expect(envDropdown(tester).value, 'e1');
    });

    testWidgets('falls back to No Environment for an unknown active id', (
      tester,
    ) async {
      when(() => settingsBloc.state).thenReturn(
        const SettingsState(
          settings: SettingsEntity(activeEnvironmentId: 'gone'),
        ),
      );
      await openDialog(tester);
      expect(envDropdown(tester).value, isNull);
    });

    testWidgets(
      'EXPORT hands OpenAPI JSON to the save picker with env vars resolved',
      (tester) async {
        await openDialog(tester);
        await export(tester);
        await tester.pumpAndSettle();

        final args = savedArgs();
        expect(args['fileName'], 'my_api.openapi.json');
        expect(args['allowedExtensions'], ['json']);
        final content = savedContent();
        expect(content, contains('"openapi": "3.0.3"'));
        expect(content, contains('api.test.com'));
        if (kIsWeb) {
          expect(confirm, findsNothing);
          expect(find.text(english.fileDownloadRequested), findsOneWidget);
          return;
        }
        // A native null means the user cancelled the picker.
        expect(confirm.hitTestable(), findsOneWidget);
        expect(envDropdown(tester).value, 'e1');
        expect(find.byType(SnackBar), findsNothing);
      },
    );

    testWidgets('selecting No Environment leaves template vars unresolved', (
      tester,
    ) async {
      await openDialog(tester);
      await tester.tap(find.byKey(const ValueKey('export_env_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('No Environment').last);
      await tester.pumpAndSettle();

      await export(tester);
      await tester.pumpAndSettle();

      expect(savedContent(), isNot(contains('api.test.com')));
    });

    testWidgets('the Markdown radio exports a .md file', (tester) async {
      await openDialog(tester);
      await tester.tap(find.byKey(const ValueKey('fmt_markdown')));
      await tester.pumpAndSettle();
      await export(tester);
      await tester.pumpAndSettle();

      final args = savedArgs();
      expect(args['fileName'], 'my_api.md');
      expect(args['allowedExtensions'], ['md']);
      expect(savedContent(), startsWith('# My API'));
    });

    testWidgets('the YAML radio exports a .openapi.yaml file', (tester) async {
      await openDialog(tester);
      await tester.tap(find.byKey(const ValueKey('fmt_openapi_yaml')));
      await tester.pumpAndSettle();
      await export(tester);
      await tester.pumpAndSettle();

      expect(savedArgs()['fileName'], 'my_api.openapi.yaml');
      expect(savedContent(), startsWith('openapi:'));
    });

    testWidgets(
      'distinguishes native cancellation from browser download requests',
      (tester) async {
        await openDialog(tester, node: orphanNode);
        await tester.tap(find.byKey(const ValueKey('fmt_openapi_yaml')));
        await tester.pump();
        await export(tester);
        await tester.pumpAndSettle();

        if (kIsWeb) {
          expect(confirm, findsNothing);
          expect(
            find.textContaining(english.fileDownloadRequested),
            findsOneWidget,
          );
          expect(
            find.textContaining(english.exportUnknownServer),
            findsOneWidget,
          );
          expect(find.textContaining('private-'), findsNothing);
          return;
        }
        expect(find.byType(SnackBar), findsNothing);
        expect(confirm.hitTestable(), findsOneWidget);
        expect(tester.widget<TextButton>(confirm).onPressed, isNotNull);
        expect(envDropdown(tester).value, 'e1');
        expect(
          tester
              .widget<RadioGroup<ExportDocFormat>>(
                find.byType(RadioGroup<ExportDocFormat>),
              )
              .groupValue,
          ExportDocFormat.openApiYaml,
        );
      },
    );

    for (final size in [const Size(970, 560), const Size(355, 540)]) {
      testWidgets(
        'failure stays visible with choices and one explicit retry at $size',
        (tester) async {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = size;
          addTearDown(tester.view.reset);
          await openDialog(tester, node: orphanNode);
          await tester.tap(find.byKey(const ValueKey('fmt_markdown')));
          await tester.pump();
          picker.save = () async => throw PlatformException(
            code: 'fail',
            message: '/private-path',
            details: 'private-detail',
          );
          await export(tester, twice: true);

          expect(picker.calls, hasLength(1));
          expect(find.text(saveError).hitTestable(), findsOneWidget);
          expect(find.textContaining('private-'), findsNothing);
          expect(find.byType(SnackBar), findsNothing);
          expect(tester.widget<TextButton>(confirm).onPressed, isNotNull);
          expect(envDropdown(tester).value, 'e1');
          picker.save = () async => Uri.file('/output/api.md');
          await export(tester, twice: true);
          await tester.pumpAndSettle();

          expect(picker.calls.map((e) => e['fileName']), ['api.md', 'api.md']);
          expect(find.byType(ExportApiDocsDialog), findsNothing);
          expect(find.byType(SnackBar), findsOneWidget);
          expect(
            find.textContaining(
              kIsWeb ? english.fileDownloadRequested : 'Exported to',
            ),
            findsOneWidget,
          );
          expect(find.textContaining('Could not determine'), findsOneWidget);
          expect(find.textContaining('private-'), findsNothing);
        },
      );
    }

    testWidgets(
      'confirm resolves current collection and masking before the next frame',
      (tester) async {
        await openDialog(tester);
        when(() => envsBloc.state).thenReturn(
          EnvironmentsState(
            environments: [
              prodEnv.copyWith(secretKeys: {'base'}),
            ],
          ),
        );
        when(() => collectionsBloc.state).thenReturn(
          CollectionsState(
            collections: [templatedNode.copyWith(name: 'Current API')],
          ),
        );
        await export(tester);

        expect(savedContent(), isNot(contains('api.test.com')));
        expect(savedArgs()['fileName'], 'current_api.openapi.json');
      },
    );

    testWidgets('a restricted key shadows an older value with the same name', (
      tester,
    ) async {
      final locked = prodEnv.copyWith(
        restricted: {
          'base': RestrictedSecret(
            value: 'private-literal',
            destinations: const ['https://api.test.com'],
          ),
        },
      );
      when(() => envsBloc.state)
          .thenReturn(EnvironmentsState(environments: [locked]));
      await openDialog(tester);
      await export(tester);
      expect(savedContent(), isNot(contains('private-literal')));
      expect(savedContent(), isNot(contains('api.test.com')));
      expect(savedContent(), contains('{base}'));
    });

    testWidgets('generation failure stays inline before opening a picker', (
      tester,
    ) async {
      // JSON decoding accepts this exponent as infinity. Re-encoding the
      // example in an OpenAPI document requires a finite JSON number.
      const invalid = CollectionNodeEntity(
        id: 'r',
        name: 'API',
        isFolder: false,
        config: HttpRequestConfigEntity(
          id: 'c',
          method: 'POST',
          url: 'https://example.test',
          body: '{"private-value":1e999}',
        ),
      );
      await openDialog(tester, node: invalid);
      await duringExport(tester, () {});
      expect(picker.calls, isEmpty);
      expect(find.text(english.exportFailed).hitTestable(), findsOneWidget);
      expect(find.textContaining('private-value'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.widget<TextButton>(confirm).onPressed, isNotNull);
    });

    for (final (config, warning) in [
      (
        const HttpRequestConfigEntity(
          id: 'a',
          url: 'https://example.test',
          method: 'POST',
          body: 'private-value',
        ),
        english.exportInvalidJsonBody,
      ),
      (
        const HttpRequestConfigEntity(
          id: 'b',
          url: 'https://example.test',
          scripts: RequestScripts(preRequest: 'private-script'),
        ),
        english.exportScriptsSkipped,
      ),
    ]) {
      testWidgets('shows a safe warning after save for ${config.id}', (
        tester,
      ) async {
        final source = CollectionNodeEntity(
          id: 'r',
          name: 'API',
          children: [
            CollectionNodeEntity(
              id: 'leaf',
              name: 'private-name',
              isFolder: false,
              config: config,
            ),
          ],
        );
        await openDialog(tester, node: source);
        picker.save = () async => Uri.file('/output/api.json');
        await export(tester);
        await tester.pumpAndSettle();
        expect(find.textContaining(warning), findsOneWidget);
        expect(find.textContaining('private-'), findsNothing);
      });
    }

    testWidgets(
      'a vanished environment cannot be exported by a stale callback',
      (tester) async {
        await openDialog(tester);
        when(() => envsBloc.state).thenReturn(const EnvironmentsState());
        final action = tester.widget<TextButton>(confirm).onPressed!;
        await tester.runAsync(() async => action());
        await tester.pump();

        expect(picker.calls, isEmpty);
        expect(envDropdown(tester).value, isNull);
        expect(
          find.textContaining('Check the selection').hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'late save cannot dismiss a new route or show an obsolete warning',
      (tester) async {
        await openDialog(tester, node: orphanNode);
        final pending = Completer<Uri?>();
        picker.save = () => pending.future;
        await export(tester, twice: true);
        expect(picker.calls, hasLength(1));
        expect(tester.widget<TextButton>(confirm).onPressed, isNull);
        expect(envDropdown(tester).onChanged, isNull);
        expect(
          tester
              .widget<RadioListTile<ExportDocFormat>>(
                find.byKey(const ValueKey('fmt_markdown')),
              )
              .enabled,
          isFalse,
        );

        final context = tester.element(confirm);
        unawaited(
          showDialog<void>(
            context: context,
            builder: (_) => const AlertDialog(title: Text('New route')),
          ),
        );
        await tester.pumpAndSettle();
        pending.complete(Uri.file('/output/api.md'));
        await tester.pumpAndSettle();

        expect(find.text('New route').hitTestable(), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        Navigator.of(tester.element(find.text('New route'))).pop();
        await tester.pumpAndSettle();
        expect(tester.widget<TextButton>(confirm).onPressed, isNotNull);
      },
    );

    testWidgets('CANCEL closes without touching the file picker', (
      tester,
    ) async {
      await openDialog(tester);
      await tester.tap(find.text('CANCEL'));
      await tester.pumpAndSettle();

      expect(find.text('EXPORT AS API DOCS'), findsNothing);
      expect(picker.calls, isEmpty);
    });
  });
}
