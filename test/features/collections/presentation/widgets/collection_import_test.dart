// Synthetic imports through the real blocs and dialogs. A delayed storage
// reply is distinct from accepting a preview into the session.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/openapi/collection_builder.dart';
import 'package:getman/core/utils/openapi/spec_loader.dart';
import 'package:getman/core/utils/openapi/spec_normalizer.dart';
import 'package:getman/core/utils/postman/migration_preview.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/migration_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/openapi_sync_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/spec_import_dialog.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/domain/repositories/environments_repository.dart';
import 'package:getman/features/environments/domain/usecases/environments_usecases.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/tabs/presentation/widgets/request_file_dialog.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../support/test_file_picker.dart';

class _Tree extends Mock implements CollectionsRepository;
class _Index extends Mock implements CollectionLibraryRepository;
class _Envs extends Mock implements EnvironmentsRepository;
class _Network extends Mock implements NetworkService;

const _picker = MethodChannel('miguelruivo.flutter.plugins.filepicker');
const _spec =
    '{"openapi":"3.0.0","info":{"title":"Demo"},'
    '"paths":{"/users":{"get":{"summary":"List"}}}}';
const _pending =
    'Added to this session. Use Retry to save without importing again.';
const _failure = PersistenceFailure('synthetic-storage-error');

List<Map<String, Object>> _file(String name, String text) => [
  {'name': name, 'bytes': utf8.encode(text)},
];

void main() {
  installTestFilePicker();
  late CollectionsBloc collections;
  late EnvironmentsBloc environments;
  late _Tree tree;
  late _Index index;
  late _Envs envs;

  setUpAll(() {
    registerFallbackValue(<CollectionNodeEntity>[]);
    registerFallbackValue(<EnvironmentEntity>[]);
    registerFallbackValue(const CollectionLibrary());
  });

  setUp(() {
    tree = _Tree();
    index = _Index();
    envs = _Envs();
    when(() => tree.saveCollections(any())).thenAnswer((_) async {});
    when(() => index.save(any())).thenAnswer((_) async {});
    when(() => envs.importEnvironments(any())).thenAnswer((_) async {});
  });

  Future<BuildContext> host(WidgetTester tester) async {
    collections = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(tree),
      saveCollectionsUseCase: SaveCollectionsUseCase(tree),
      library: index,
    );
    environments = EnvironmentsBloc(
      getEnvironmentsUseCase: GetEnvironmentsUseCase(envs),
      saveEnvironmentsUseCase: SaveEnvironmentsUseCase(envs),
      putEnvironmentUseCase: PutEnvironmentUseCase(envs),
      deleteEnvironmentUseCase: DeleteEnvironmentUseCase(envs),
    );
    addTearDown(() async {
      if (!collections.isClosed) await collections.close();
      if (!environments.isClosed) await environments.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: MultiBlocProvider(
          providers: [
            BlocProvider<CollectionsBloc>.value(value: collections),
            BlocProvider<EnvironmentsBloc>.value(value: environments),
          ],
          child: RepositoryProvider<NetworkService>.value(
            value: _Network(),
            child: const Scaffold(body: Text('entry')),
          ),
        ),
      ),
    );
    return tester.element(find.text('entry'));
  }

  Future<void> preview(WidgetTester tester, {required bool migration}) async {
    final context = await host(tester);
    if (migration) {
      final candidate = previewPostmanV3({
        'hello.request.yaml': 'method: GET\nurl: https://example.test/hello',
      });
      unawaited(
        showMigrationPreview(context, (
          root: candidate.root.copyWith(name: 'Demo'),
          environments: [EnvironmentEntity(name: 'Environment')],
          skipped: const [],
        ), directory: true),
      );
    } else {
      SpecImportDialog.openImporter(context, initialText: _spec);
    }
    await tester.pumpAndSettle();
  }

  Future<void> waitForWorker(WidgetTester tester, bool Function() ready) async {
    // compute() runs on an isolate outside the widget test's fake clock.
    for (var i = 0; i < 400 && !ready(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(ready(), isTrue);
  }

  for (final attach in [false, true]) {
    testWidgets('YAML location survives file review (attach=$attach)', (
      tester,
    ) async {
      final context = await host(tester);
      final imported = buildImport(normalizeSpec(loadSpec(_spec)));
      collections.add(
        ImportCollections([
          imported.root,
        ], operations: attach ? const {} : imported.baselines),
      );
      await tester.pumpAndSettle();
      final before = collections.state;
      const invalid =
          'openapi: 3.0.0\ninfo:\n  title: Demo\n'
          '  title: synthetic-private-value';
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _picker,
        (_) async => _file('input.yaml', invalid),
      );
      final review = showOpenApiSync(context, attach: attach);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Demo'));
      await tester.pumpAndSettle();
      if (attach) await tester.tap(find.text('PREVIEW'));
      await waitForWorker(
        tester,
        () => find.byType(SnackBar).evaluate().isNotEmpty,
      );
      await review;
      expect(find.textContaining('line 4, column 3'), findsOneWidget);
      expect(find.textContaining('duplicate key'), findsOneWidget);
      expect(find.textContaining('synthetic-private'), findsNothing);
      expect(collections.state, before);
    });

    testWidgets('OpenAPI freezes the reviewed selection (attach=$attach)', (
      tester,
    ) async {
      final context = await host(tester);
      final imported = buildImport(normalizeSpec(loadSpec(_spec)));
      collections.add(
        ImportCollections([
          imported.root,
        ], operations: attach ? const {} : imported.baselines),
      );
      await tester.pumpAndSettle();
      final spec = attach
          ? _spec
          : _spec.replaceFirst('"/users"', '"/new":{"post":{}},"/users"');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _picker,
        (_) async => _file('input.json', spec),
      );
      final review = showOpenApiSync(context, attach: attach);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Demo'));
      await tester.pumpAndSettle();
      if (attach) {
        await tester.tap(find.text('PREVIEW'));
      }
      final options = find.byType(CheckboxListTile);
      await waitForWorker(tester, () => options.evaluate().isNotEmpty);
      if (!attach) {
        await tester.tap(options.first);
        await tester.pumpAndSettle();
      }
      final label = attach ? 'Attach OpenAPI' : 'Sync OpenAPI';
      final submit = tester
          .widget<TextButton>(find.widgetWithText(TextButton, '$label (1)'))
          .onPressed!;
      final uncheck = tester.widget<CheckboxListTile>(options.first).onChanged!;
      submit();
      uncheck(false);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, label));
      await tester.pumpAndSettle();
      await review;
      expect(collections.state.library.operations, hasLength(attach ? 1 : 2));
    });
  }

  testWidgets('choosing another file supersedes OpenAPI root selection', (
    tester,
  ) async {
    final context = await host(tester);
    final imported = buildImport(normalizeSpec(loadSpec(_spec)));
    collections.add(
      ImportCollections([imported.root], operations: imported.baselines),
    );
    await tester.pumpAndSettle();
    final first = Completer<Object?>();
    var picks = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_picker, (
      _,
    ) async {
      if (++picks == 1) return await first.future;
      return null;
    });
    final review = showOpenApiSync(context);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Demo'));
    await tester.pumpAndSettle();
    await importRequests(context, har: false);
    first.completeError(PlatformException(code: 'cancelled'));
    await tester.pumpAndSettle();
    await review;
    expect(find.byType(SnackBar), findsNothing);
    expect(collections.state.library.operations, imported.baselines);
  });

  for (final target in [
    'success',
    'tree',
    'index',
    'environments',
    'migration',
  ]) {
    testWidgets('import waits for every original write ($target)', (
      tester,
    ) async {
      final gate = Completer<void>();
      Future<void> blocked() async {
        if (gate.isCompleted) return;
        await gate.future;
        if (target != 'success') throw _failure;
      }

      switch (target) {
        case 'tree':
          when(() => tree.saveCollections(any())).thenAnswer((_) => blocked());
        case 'index' || 'migration':
          when(() => index.save(any())).thenAnswer((_) => blocked());
        default:
          when(() => envs.importEnvironments(any()))
              .thenAnswer((_) => blocked());
      }
      await preview(tester, migration: target == 'migration');
      await tester.tap(find.widgetWithText(TextButton, 'IMPORT'));
      await tester.pumpAndSettle();
      final early = find.textContaining('Imported').evaluate().isNotEmpty;
      gate.complete();
      await tester.pumpAndSettle();
      expect(early, isFalse);
      expect(collections.state.collections.single.name, 'Demo');
      expect(environments.state.environments, hasLength(1));
      expect(find.textContaining('synthetic-storage-error'), findsNothing);
      verify(() => tree.saveCollections(any())).called(1);
      verify(() => envs.importEnvironments(any())).called(1);
      if (target == 'success') {
        expect(find.text('Imported "Demo".'), findsOneWidget);
        expect(find.text(_pending), findsNothing);
        return;
      }
      expect(find.textContaining('Imported'), findsNothing);
      expect(find.text(_pending), findsOneWidget);
      expect(collections.state.saveFailed, target != 'environments');
      expect(environments.state.saveFailed, target == 'environments');
      if (target != 'environments') {
        when(() => tree.saveCollections(any())).thenAnswer((_) async {});
        when(() => index.save(any())).thenAnswer((_) async {});
        final retry = collections.flushPendingSaves();
        await tester.pump();
        await retry;
        expect(collections.state.saveFailed, isFalse);
      } else {
        final environment = environments.state.environments.single;
        when(
          () => envs.updateEnvironment(
            environment,
            previous: environment,
            retrying: environment,
            recoverAddition: true,
          ),
        ).thenAnswer((_) async {});
        final retry = environments.flushPendingSaves();
        await tester.pump();
        await retry;
        expect(environments.state.saveFailed, isFalse);
        expect(environments.state.environments, [environment]);
        verifyNever(() => envs.importEnvironments(any()));
      }
      expect(collections.state.collections, hasLength(1));
      expect(
        target == 'migration'
            ? collections.state.library.sourceOrder
            : collections.state.library.operations,
        isNotEmpty,
      );
    });
  }

  testWidgets('a retry completed during an environment write stays resolved', (
    tester,
  ) async {
    final gate = Completer<void>();
    when(() => tree.saveCollections(any())).thenThrow(_failure);
    when(() => envs.importEnvironments(any())).thenAnswer((_) => gate.future);
    await preview(tester, migration: false);
    await tester.tap(find.widgetWithText(TextButton, 'IMPORT'));
    await tester.pumpAndSettle();
    final failed = collections.state.saveFailed;
    when(() => tree.saveCollections(any())).thenAnswer((_) async {});
    final retry = collections.flushPendingSaves();
    await tester.pump();
    await retry;
    gate.complete();
    await tester.pumpAndSettle();
    expect(failed, isTrue);
    expect(collections.state.saveFailed, isFalse);
    expect(find.text(_pending), findsNothing);
    expect(collections.state.collections, hasLength(1));
  });

  for (final closeTree in [false, true]) {
    testWidgets('closing a bloc leaves no partial import (tree=$closeTree)', (
      tester,
    ) async {
      await preview(tester, migration: false);
      await tester.runAsync(closeTree ? collections.close : environments.close);
      await tester.pump();
      expect(closeTree ? collections.isClosed : environments.isClosed, isTrue);
      await tester.tap(find.widgetWithText(TextButton, 'IMPORT'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(collections.state.collections, isEmpty);
      expect(environments.state.environments, isEmpty);
      expect(find.textContaining('Imported'), findsNothing);
    });
  }

  for (final migration in [true, false]) {
    testWidgets(
      'a superseded picker is quiet even when it fails (migration=$migration)',
      (tester) async {
        final context = await host(tester);
        final first = Completer<Object?>();
        var picks = 0;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          _picker,
          (_) async {
            if (++picks == 1) return await first.future;
            return null;
          },
        );
        final pending = migration
            ? showMigration(context, 'review')
            : importRequests(context, har: true);
        await tester.pump();
        await importRequests(context, har: false);
        first.completeError(PlatformException(code: 'cancelled'));
        await tester.pumpAndSettle();
        await pending;
        expect(find.byType(SnackBar), findsNothing);
        expect(collections.state.collections, isEmpty);
      },
    );
  }

  for (final allow in [false, true]) {
    testWidgets(
      'HAR keeps the selected row and credential choice (allow=$allow)',
      (tester) async {
        final context = await host(tester);
        const fixture = '''
{"log":{"entries":[
  {"request":{"method":"GET","url":"https://example.test/a?i=1"}},
  {"request":{"url":"invalid"}},
  {"request":{"method":"GET","url":"https://example.test/a?i=2",
   "headers":[{"name":"Authorization","value":"synthetic"}]}}
]}}
''';
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          _picker,
          (_) async => _file('same.har', fixture),
        );
        final pending = importRequests(context, har: true);
        final choices = find.byType(CheckboxListTile);
        await waitForWorker(tester, () => choices.evaluate().isNotEmpty);
        expect(find.text('GET https://example.test/a'), findsNWidgets(2));
        expect(tester.widget<CheckboxListTile>(choices.first).value, isFalse);
        await tester.tap(choices.at(1));
        if (allow) await tester.tap(choices.first);
        await tester.pumpAndSettle();
        final submit = tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'IMPORT (1)'),
            )
            .onPressed!;
        final lateChange = tester
            .widget<CheckboxListTile>(choices.first)
            .onChanged!;
        submit();
        lateChange(!allow);
        submit();
        await waitForWorker(
          tester,
          () => collections.state.collections.isNotEmpty,
        );
        await pending;
        final picked =
            collections.state.collections.single.children.single.config!;
        expect(picked.url, 'https://example.test/a?i=2');
        expect(picked.headers['Authorization'], allow ? 'synthetic' : null);
        expect(find.textContaining('Skipped · 1'), findsOneWidget);
        expect(find.textContaining('synthetic'), findsNothing);
        verify(() => tree.saveCollections(any())).called(1);
      },
    );
  }

  for (final har in [true, false]) {
    testWidgets(
      'file selection waits for storage and preserves HAR opt-in (har=$har)',
      (tester) async {
        final context = await host(tester);
        final gate = Completer<void>();
        when(() => tree.saveCollections(any())).thenAnswer(
          (_) => gate.isCompleted ? Future<void>.value() : gate.future,
        );
        final fixture = har
            ? '{"log":{"entries":[{"request":{"method":"GET","url":"https://example.test/a"}},{"request":{"method":"GET","url":"https://example.test/b","headers":[{"name":"Authorization","value":"synthetic"}]}}]}}'
            : 'GET https://example.test/a\n###\nGET https://example.test/b';
        final name = har ? 'file.har' : 'file.http';
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          _picker,
          (_) async => _file(name, fixture),
        );
        final imported = importRequests(context, har: har);
        final choices = find.byType(CheckboxListTile);
        await waitForWorker(tester, () => choices.evaluate().isNotEmpty);
        if (har) {
          expect(tester.widget<CheckboxListTile>(choices.first).value, isFalse);
          await tester.tap(choices.first);
        }
        await tester.tap(choices.at(har ? 1 : 0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('IMPORT (1)'));
        await waitForWorker(
          tester,
          () => collections.state.collections.isNotEmpty,
        );
        final early = find.textContaining('Imported').evaluate().isNotEmpty;
        gate.completeError(_failure);
        await tester.pumpAndSettle();
        await imported;
        expect(early, isFalse);
        expect(find.text(_pending), findsOneWidget);
        expect(find.textContaining('Imported'), findsNothing);
        final picked =
            collections.state.collections.single.children.single.config!;
        expect(picked.url, 'https://example.test/b');
        expect(picked.headers['Authorization'], har ? 'synthetic' : null);
        expect(collections.state.saveFailed, isTrue);
        verifyNever(() => envs.importEnvironments(any()));
      },
    );
  }
}
