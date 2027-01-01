// Exercise the real menus, routes and collection events with synthetic data.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_node_menu.dart';
import 'package:getman/features/collections/presentation/widgets/node_action_sheet.dart';
import 'package:getman/l10n/l10n.dart';

const _wide = Size(1200, 900);
const _phone = Size(390, 844);
const _folder = CollectionNodeEntity(
  id: 'folder',
  name: 'Example',
  description: 'original',
  variables: {'region': 'original'},
  folderDefaults: FolderDefaults(
    headers: {'X-Demo': 'original'},
    preRequest: '// before',
    postResponse: '// after',
  ),
);

class _Store implements CollectionsRepository {
  List<CollectionNodeEntity> saved = [_folder];
  int writes = 0;

  @override
  Future<List<CollectionNodeEntity>> getCollections() async => saved;

  @override
  Future<void> saveCollections(List<CollectionNodeEntity> collections) async {
    saved = collections;
    writes++;
  }
}

class _Collections extends CollectionsBloc {
  new(_Store store)
    : super(
        getCollectionsUseCase: GetCollectionsUseCase(store),
        saveCollectionsUseCase: SaveCollectionsUseCase(store),
        saveDebounce: Duration.zero,
      );

  int submissions = 0;

  @override
  void add(CollectionsEvent event) {
    if (event is UpdateNodeVariables ||
        event is UpdateFolderDefaults ||
        event is UpdateNodeDescription) {
      submissions++;
    }
    super.add(event);
  }
}

enum _Editor {
  defaults,
  variables,
  description;

  String get menu => switch (this) {
    defaults => english.folderDefaults,
    variables => english.variables,
    description => english.editDescription,
  };

  String field([int i = 0]) => switch (this) {
    defaults => 'folder_header_val_$i',
    variables => 'collection_var_val_$i',
    description => 'name_prompt_field',
  };

  Finder input([int i = 0]) => find.descendant(
    of: find.byKey(ValueKey(field(i)), skipOffstage: false),
    matching: find.byType(EditableText, skipOffstage: false),
    skipOffstage: false,
  );

  String? readDraft(WidgetTester tester, [int i = 0]) {
    final visible = input(i);
    return visible.evaluate().isEmpty
        ? null
        : tester.widget<EditableText>(visible).controller.text;
  }

  String? readSaved(CollectionNodeEntity node) => switch (this) {
    defaults => node.folderDefaults.headers['X-Demo'],
    variables => node.variables['region'],
    description => node.description,
  };

  CollectionNodeEntity revised(String value) => switch (this) {
    defaults => _folder.copyWith(
      folderDefaults: _folder.folderDefaults.copyWith(
        headers: {'X-Demo': value},
      ),
    ),
    variables => _folder.copyWith(variables: {'region': value}),
    description => _folder.copyWith(description: value),
  };
}

Future<(_Store, _Collections)> _open(
  WidgetTester tester,
  _Editor editor, {
  bool phone = false,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = phone ? _phone : _wide;
  addTearDown(tester.view.reset);
  final store = _Store();
  final bloc = _Collections(store)..add(const LoadCollections());
  addTearDown(bloc.close);
  await tester.pumpWidget(
    MaterialApp(
      theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
      home: BlocProvider<CollectionsBloc>.value(
        value: bloc,
        child: Scaffold(
          body: Center(
            child: phone
                ? Builder(
                    builder: (context) => TextButton(
                      onPressed: () => NodeActionSheet.show(context, _folder),
                      child: const Text('open'),
                    ),
                  )
                : const CollectionNodeMenu(node: _folder),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  expect(bloc.state.collections, [_folder]);
  await tester.tap(phone ? find.text('open') : find.byIcon(Icons.more_vert));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(editor.menu));
  await tester.tap(find.text(editor.menu).hitTestable());
  await tester.pumpAndSettle();
  if (editor == _Editor.defaults) {
    final headers = find.widgetWithText(Tab, english.headers);
    await tester.ensureVisible(headers);
    await tester.tap(headers.hitTestable());
    await tester.pumpAndSettle();
  }
  expect(editor.readDraft(tester), 'original');
  return (store, bloc);
}

Future<void> _edit(WidgetTester tester, _Editor editor, [int i = 0]) async {
  await tester.enterText(editor.input(i).hitTestable(), 'draft');
  await tester.pump();
  expect(editor.readDraft(tester, i), 'draft');
}

void main() {
  testWidgets('a changed mask protects an otherwise identical variable', (
    tester,
  ) async {
    const editor = _Editor.variables;
    final (store, bloc) = await _open(tester, editor);
    await _edit(tester, editor);
    bloc.add(
      const UpdateNodeVariables('folder', {'region': 'original'}, {'region'}),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.save).hitTestable());
    await tester.pumpAndSettle();
    expect(store.saved.single.secretKeys, {'region'});
    expect(editor.readDraft(tester), 'draft');
  });

  testWidgets('saving headers does not replace a newer script', (tester) async {
    const editor = _Editor.defaults;
    final (store, bloc) = await _open(tester, editor);
    await _edit(tester, editor);
    final newer = _folder.folderDefaults.copyWith(postResponse: '// changed');
    bloc.add(UpdateFolderDefaults('folder', newer));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.save).hitTestable());
    await tester.pumpAndSettle();
    expect(store.saved.single.folderDefaults, newer);
    expect(editor.readDraft(tester), 'draft');
  });

  for (final editor in _Editor.values) {
    group(editor.name, () {
      for (final phone in [false, true]) {
        testWidgets('workspace switch wins in event order, phone=$phone', (
          tester,
        ) async {
          final (store, bloc) = await _open(tester, editor, phone: phone);
          await _edit(tester, editor);
          final save = tester
              .widget<ButtonStyleButton>(
                find.ancestor(
                  of: find.text(english.save).hitTestable(),
                  matching: find.byWidgetPredicate(
                    (widget) => widget is ButtonStyleButton,
                  ),
                ),
              )
              .onPressed!;
          // Same ID, contents and path. Closing one branch still retires
          // every draft that originated there.
          bloc.add(const ReplaceCollections([_folder]));
          save();
          await tester.pumpAndSettle();
          expect(bloc.submissions, 1);
          expect(bloc.state.collections, [_folder]);
          expect(store.saved.single, _folder);
          expect(editor.readDraft(tester), 'draft');
          expect(find.text(english.collectionDraftConflict), findsOneWidget);
        });
      }

      testWidgets('save preserves concurrent changes', (tester) async {
        final (store, bloc) = await _open(tester, editor);
        await _edit(tester, editor);
        bloc.add(
          ReplaceCollections(
            [editor.revised('newer')],
            expected: bloc.state.collections,
            keepWorkspace: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(editor.readSaved(store.saved.single), 'newer');
        await tester.tap(find.text(english.save).hitTestable());
        await tester.pumpAndSettle();
        expect(
          (editor.readSaved(store.saved.single), editor.readDraft(tester)),
          ('newer', 'draft'),
        );
        expect(find.text(english.descriptionUpdated), findsNothing);
        expect(find.text(english.collectionDraftConflict), findsOneWidget);
        // A later restore of the baseline makes an explicit retry safe.
        bloc.add(
          ReplaceCollections(
            const [_folder],
            expected: bloc.state.collections,
            keepWorkspace: true,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(english.save).hitTestable());
        await tester.pumpAndSettle();
        expect(editor.readDraft(tester), isNull);
        expect(editor.readSaved(store.saved.single), 'draft');
        expect(find.text(english.collectionDraftConflict), findsNothing);
      });
      testWidgets('save respects an update queued in the same turn', (
        tester,
      ) async {
        final (store, bloc) = await _open(tester, editor);
        await _edit(tester, editor);
        final save = tester
            .widget<ButtonStyleButton>(
              find.ancestor(
                of: find.text(english.save).hitTestable(),
                matching: find.byWidgetPredicate(
                  (widget) => widget is ButtonStyleButton,
                ),
              ),
            )
            .onPressed!;
        bloc.add(
          ReplaceCollections(
            [editor.revised('newer')],
            expected: bloc.state.collections,
            keepWorkspace: true,
          ),
        );
        save();
        save();
        await tester.pumpAndSettle();
        expect(bloc.submissions, 1);
        expect(
          (editor.readSaved(store.saved.single), editor.readDraft(tester)),
          ('newer', 'draft'),
        );
      });
      testWidgets('save refuses a deleted target', (tester) async {
        final (store, bloc) = await _open(tester, editor);
        await _edit(tester, editor);
        bloc.add(
          ReplaceCollections(const [], expected: bloc.state.collections),
        );
        await tester.pumpAndSettle();
        expect(store.saved, isEmpty);
        await tester.tap(find.text(english.save).hitTestable());
        await tester.pumpAndSettle();
        expect(store.saved, isEmpty);
        expect(
          (
            editor.readDraft(tester),
            find.text(english.descriptionUpdated).evaluate().isNotEmpty,
          ),
          ('draft', false),
        );
      });
      testWidgets('save keeps unrelated renames', (tester) async {
        final (store, bloc) = await _open(tester, editor);
        await _edit(tester, editor);
        bloc.add(const RenameNode('folder', 'Renamed'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(english.save).hitTestable());
        await tester.pumpAndSettle();
        expect(editor.readDraft(tester), isNull);
        expect(store.saved.single.name, 'Renamed');
        expect(editor.readSaved(store.saved.single), 'draft');
      });
      testWidgets('save accepts the same draft applied by a local edit', (
        tester,
      ) async {
        final (store, bloc) = await _open(tester, editor);
        await _edit(tester, editor);
        bloc.add(
          ReplaceCollections(
            [editor.revised('draft')],
            expected: bloc.state.collections,
            keepWorkspace: true,
          ),
        );
        await tester.pumpAndSettle();
        final writes = store.writes;
        await tester.tap(find.text(english.save).hitTestable());
        await tester.pumpAndSettle();
        expect(editor.readDraft(tester), isNull);
        expect(editor.readSaved(store.saved.single), 'draft');
        expect(store.writes, writes);
      });
      testWidgets(
        'the sheet refuses a different kind of node with the same id',
        (tester) async {
          final (store, bloc) = await _open(tester, editor, phone: true);
          await _edit(tester, editor);
          final leaf = _folder.copyWith(isFolder: false);
          bloc.add(
            ReplaceCollections([leaf], expected: bloc.state.collections),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text(english.save).hitTestable());
          await tester.pumpAndSettle();
          expect(editor.readDraft(tester), 'draft');
          expect(store.saved.single, leaf);
          expect(find.text(english.collectionDraftConflict), findsOneWidget);
          await tester.tap(find.text(english.cancel).hitTestable());
          await tester.pumpAndSettle();
          expect(editor.readDraft(tester), isNull);
          expect(store.saved.single, leaf);
        },
      );
    });
  }
}
