// Widget tests for ExampleMenu's A1 instant-delete + UNDO flow: DELETE no
// longer shows a ConfirmDialog; the example is removed immediately and a 5s
// UNDO snackbar restores it at its original index via RestoreExample.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/delete_node_with_undo.dart';
import 'package:getman/features/collections/presentation/widgets/example_menu.dart';
import 'package:mocktail/mocktail.dart';

class MockCollectionsRepository extends Mock implements CollectionsRepository;

final _ex1 = SavedExampleEntity(
  id: 'e1',
  name: 'First Example',
  capturedAt: DateTime(2026),
  config: const HttpRequestConfigEntity(id: 'e1'),
);
final _ex2 = SavedExampleEntity(
  id: 'e2',
  name: 'Second Example',
  capturedAt: DateTime(2026),
  config: const HttpRequestConfigEntity(id: 'e2'),
);

final _node = CollectionNodeEntity(
  id: 'r1',
  name: 'GetThing',
  isFolder: false,
  config: const HttpRequestConfigEntity(id: 'r1'),
  examples: [_ex1, _ex2],
);

void main() {
  late MockCollectionsRepository repo;

  setUpAll(() => registerFallbackValue(<CollectionNodeEntity>[]));

  setUp(() {
    repo = MockCollectionsRepository();
    when(() => repo.getCollections()).thenAnswer((_) async => const []);
    when(() => repo.saveCollections(any())).thenAnswer((_) async {});
  });

  Future<CollectionsBloc> pumpMenu(WidgetTester tester) async {
    final bloc = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(repo),
      saveCollectionsUseCase: SaveCollectionsUseCase(repo),
      saveDebounce: const Duration(milliseconds: 5),
    )..add(ReplaceCollections([_node]));
    await bloc.stream.first;

    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: BlocProvider.value(
            value: bloc,
            child: const ExampleMenu(
              nodeId: 'r1',
              exampleId: 'e1',
              exampleName: 'First Example',
            ),
          ),
        ),
      ),
    );
    return bloc;
  }

  Future<void> openAndDelete(WidgetTester tester) async {
    await tester.tap(find.byType(ExampleMenu));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DELETE'));
    await tester.pumpAndSettle(); // Wait for snackbar entrance animation
  }

  for (final action in ['DELETE', 'RENAME']) {
    testWidgets('a previous example menu cannot $action after switching back', (
      tester,
    ) async {
      final bloc = await pumpMenu(tester);
      addTearDown(bloc.close);
      await tester.tap(find.byType(ExampleMenu));
      await tester.pumpAndSettle();
      bloc
        ..add(const ReplaceCollections([]))
        ..add(ReplaceCollections([_node]));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      expect(bloc.state.collections.single.examples, [_ex1, _ex2]);
      expect(find.byKey(const ValueKey('name_prompt_field')), findsNothing);
      expect(find.text('UNDO'), findsNothing);
      expect(find.textContaining('collection changed'), findsOneWidget);
    });
  }

  testWidgets('renaming an example allows an unrelated local change', (
    tester,
  ) async {
    final bloc = await pumpMenu(tester);
    addTearDown(bloc.close);
    await tester.tap(find.byType(ExampleMenu));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RENAME'));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('name_prompt_field'));
    await tester.enterText(field, 'New label');
    bloc.add(const RenameNode('r1', 'New request'));
    await tester.pump();
    await tester.tap(find.text('SAVE'));
    await tester.pumpAndSettle();
    final node = bloc.state.collections.single;
    expect(node.name, 'New request');
    expect(node.examples.first.name, 'New label');
    expect(node.examples.last, _ex2);
    expect(field, findsNothing);
  });

  testWidgets('workspace switch cannot rename an identical example', (
    tester,
  ) async {
    final bloc = await pumpMenu(tester);
    addTearDown(bloc.close);
    await tester.tap(find.byType(ExampleMenu));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RENAME'));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('name_prompt_field'));
    await tester.enterText(field, 'Pending');
    await tester.pump();
    bloc.add(ReplaceCollections([_node]));
    await tester.tap(find.text('SAVE'));
    await tester.pumpAndSettle();
    expect(bloc.state.collections.single.examples, [_ex1, _ex2]);
    expect(field.hitTestable(), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, 'Pending');
  });

  testWidgets('DELETE removes the example instantly — no ConfirmDialog', (
    tester,
  ) async {
    final bloc = await pumpMenu(tester);
    addTearDown(bloc.close);

    await openAndDelete(tester);

    expect(find.text('Delete example?'), findsNothing);
    final node = CollectionsTreeHelper.findNode(bloc.state.collections, 'r1')!;
    expect(node.examples.map((e) => e.id).toList(), ['e2']);
    expect(find.text('Deleted "First Example"'), findsOneWidget);
    expect(find.text('UNDO'), findsOneWidget);
  });

  for (final example in [false, true]) {
    testWidgets('a queued workspace replacement wins over an older '
        '${example ? 'example' : 'request'} Undo', (tester) async {
      final bloc = await pumpMenu(tester);
      addTearDown(bloc.close);
      if (example) {
        await openAndDelete(tester);
      } else {
        deleteNodeWithUndo(tester.element(find.byType(ExampleMenu)), _node);
        await tester.pumpAndSettle();
      }
      final undo = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
      final target = example ? _node.id : 'other';
      final replacement = CollectionNodeEntity(
        id: target,
        name: 'Other workspace',
        isFolder: false,
        config: HttpRequestConfigEntity(id: target),
      );
      bloc.add(ReplaceCollections([replacement]));
      undo.onPressed();
      await tester.pumpAndSettle();
      expect(bloc.state.collections.map((e) => e.id), [target]);
      expect(
        bloc.state.collections.single.examples.map((e) => e.id),
        example ? ['e2'] : isEmpty,
      );
    });
  }

  testWidgets('a deletion queued behind another workspace cannot '
      'remove a reused request ID', (tester) async {
    final bloc = await pumpMenu(tester);
    addTearDown(bloc.close);
    final replacement = _node.copyWith(name: 'Other workspace');
    bloc.add(ReplaceCollections([replacement]));
    deleteNodeWithUndo(tester.element(find.byType(ExampleMenu)), _node);
    await tester.pump();
    expect(bloc.state.collections, [replacement]);
    expect(bloc.state.library.trash, isEmpty);
    expect(find.text('UNDO'), findsNothing);
    expect(
      find.text('The collection changed. Nothing was deleted.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'a folder confirmation cannot delete the same ID in another tree',
    (tester) async {
      final bloc = await pumpMenu(tester);
      addTearDown(bloc.close);
      const folder = CollectionNodeEntity(id: 'folder', name: 'Before');
      bloc.add(const ReplaceCollections([folder]));
      await tester.pump();
      deleteNodeWithUndo(tester.element(find.byType(ExampleMenu)), folder);
      await tester.pumpAndSettle();
      final after = folder.copyWith(name: 'After', children: [_node]);
      bloc.add(ReplaceCollections([after]));
      await tester.pump();
      await tester.tap(find.widgetWithText(TextButton, 'DELETE'));
      await tester.pumpAndSettle();
      expect(bloc.state.collections, [after]);
      expect(bloc.state.library.trash, isEmpty);
      expect(find.text('UNDO'), findsNothing);
      expect(
        find.text('The collection changed. Nothing was deleted.'),
        findsOneWidget,
      );
    },
  );

  for (final example in [true, false]) {
    testWidgets('Undo uses the actual deletion after a queued '
        '${example ? 'example' : 'request'} edit', (tester) async {
      final bloc = await pumpMenu(tester);
      addTearDown(bloc.close);
      final context = tester.element(find.byType(ExampleMenu));
      if (example) {
        bloc.add(const RenameExample('r1', 'e1', 'Changed'));
        deleteExampleWithUndo(context, 'r1', 'e1');
      } else {
        bloc.add(const RenameNode('r1', 'Changed'));
        deleteNodeWithUndo(context, _node);
      }
      await tester.pumpAndSettle();
      expect(find.text('Deleted "Changed"'), findsOneWidget);
      await tester.tap(find.text('UNDO').hitTestable());
      await tester.pumpAndSettle();
      final restored = bloc.state.collections.single;
      expect(example ? restored.examples.first.name : restored.name, 'Changed');
    });
  }

  testWidgets('the collection receipt yields to a later Undo', (tester) async {
    final bloc = await pumpMenu(tester);
    addTearDown(bloc.close);
    final context = tester.element(find.byType(ExampleMenu));
    deleteNodeWithUndo(context, _node);
    var restored = false;
    showAppSnackBar(
      context,
      'Second',
      actionLabel: 'UNDO',
      onAction: () => restored = true,
    );
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsOneWidget);
    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();
    expect(restored, isTrue);
    expect(bloc.state.collections, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets(
    'a prior Undo cannot insert into a new opening of the same tree',
    (tester) async {
      final bloc = await pumpMenu(tester);
      addTearDown(bloc.close);
      await openAndDelete(tester);
      final previous = tester.widget<SnackBarAction>(
        find.byType(SnackBarAction),
      );
      final sameTree = bloc.state.collections;
      bloc.add(ReplaceCollections(sameTree, expected: sameTree));
      await tester.pump();
      previous.onPressed();
      await tester.pump();
      expect(bloc.state.collections.single.examples, [_ex2]);
    },
  );

  testWidgets('a rejected replacement and an unrelated edit keep Undo', (
    tester,
  ) async {
    final bloc = await pumpMenu(tester);
    addTearDown(bloc.close);
    await openAndDelete(tester);
    bloc
      ..add(const ReplaceCollections([], expected: []))
      ..add(const RenameNode('r1', 'Renamed'));
    await tester.pump();
    await tester.tap(find.text('UNDO').hitTestable());
    await tester.pumpAndSettle();
    expect(bloc.state.collections.single.name, 'Renamed');
    expect(bloc.state.collections.single.examples, [_ex1, _ex2]);
  });

  testWidgets('rapid double Undo can only restore one example', (tester) async {
    final bloc = await pumpMenu(tester);
    addTearDown(bloc.close);
    await openAndDelete(tester);
    final undo = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
    undo.onPressed();
    undo.onPressed();
    await tester.pump();
    expect(bloc.state.collections.single.examples, [_ex1, _ex2]);
  });

  testWidgets('UNDO restores the example at its original index', (
    tester,
  ) async {
    final bloc = await pumpMenu(tester);
    addTearDown(bloc.close);

    await openAndDelete(tester);
    expect(find.text('UNDO'), findsOneWidget); // Snackbar should be visible
    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();

    final node = CollectionsTreeHelper.findNode(bloc.state.collections, 'r1')!;
    expect(node.examples.map((e) => e.id).toList(), ['e1', 'e2']);
    expect(node.examples.first, _ex1);
  });
}
