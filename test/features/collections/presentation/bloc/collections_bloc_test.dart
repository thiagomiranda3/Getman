import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/collections/data/datasources/collections_local_data_source.dart';
import 'package:getman/features/collections/data/models/collection_node_model.dart';
import 'package:getman/features/collections/data/repositories/collections_repository_impl.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:mocktail/mocktail.dart';

class MockCollectionsRepository extends Mock implements CollectionsRepository;

class _Library extends Mock implements CollectionLibraryRepository;

/// In-memory data source whose FIRST putRoots call blocks on [putGate] —
/// lets a test hold save#1 mid-diff while save#2 is triggered (see the
/// 'save serialization' regression group).
class _GatedCollectionsDataSource implements CollectionsLocalDataSource {
  final Map<String, CollectionNode> store = {};
  final Completer<void> putStarted = Completer<void>();
  final Completer<void> putGate = Completer<void>();
  bool _firstPut = true;

  @override
  Future<List<CollectionNode>> getCollections() async => store.values.toList();

  @override
  Future<void> saveCollections(List<CollectionNode> collections) async {
    store
      ..clear()
      ..addEntries(collections.map((c) => MapEntry(c.id, c)));
  }

  @override
  Future<void> putRoots(List<CollectionNode> roots) async {
    final hold = _firstPut;
    _firstPut = false;
    if (hold) {
      putStarted.complete();
      await putGate.future;
    }
    for (final r in roots) {
      store[r.id] = r;
    }
  }

  @override
  Future<void> deleteRoots(Iterable<String> ids) async =>
      ids.forEach(store.remove);
}

void main() {
  late MockCollectionsRepository repo;

  setUpAll(() {
    registerFallbackValue(<CollectionNodeEntity>[]);
    registerFallbackValue(const CollectionLibrary());
  });

  setUp(() {
    repo = MockCollectionsRepository();
    when(() => repo.getCollections()).thenAnswer((_) async => const []);
    when(() => repo.saveCollections(any())).thenAnswer((_) async {});
  });

  CollectionsBloc build({
    Duration debounce = const Duration(milliseconds: 5),
  }) => CollectionsBloc(
    getCollectionsUseCase: GetCollectionsUseCase(repo),
    saveCollectionsUseCase: SaveCollectionsUseCase(repo),
    saveDebounce: debounce,
  );

  CollectionNodeEntity folder(
    String id,
    String name, {
    List<CollectionNodeEntity> children = const [],
  }) => CollectionNodeEntity(id: id, name: name, children: children);

  CollectionNodeEntity leaf(String id, String name) => CollectionNodeEntity(
    id: id,
    name: name,
    isFolder: false,
    config: HttpRequestConfigEntity(id: id),
  );

  /// Seeds the tree and waits for the (immediate) replace emit.
  Future<void> seed(
    CollectionsBloc bloc,
    List<CollectionNodeEntity> nodes,
  ) async {
    bloc.add(ReplaceCollections(nodes));
    await bloc.stream.first;
  }

  group('mutations', () {
    test('AddFolder appends a folder to the root', () async {
      final bloc = build();
      addTearDown(bloc.close);
      bloc.add(const AddFolder('Auth'));
      await bloc.stream.first;
      expect(
        bloc.state.collections.where((n) => n.name == 'Auth' && n.isFolder),
        hasLength(1),
      );
    });

    test('SaveRequestToCollection honors a caller-supplied node id', () async {
      // The save dialog pre-generates the node id so the open tab can link to
      // it immediately (otherwise the tab stays unlinked → dirty forever +
      // re-save duplicates). The bloc must use that id, not generate its own.
      final bloc = build();
      addTearDown(bloc.close);

      bloc.add(
        const SaveRequestToCollection(
          'Login',
          HttpRequestConfigEntity(id: 'cfg-1'),
          id: 'node-fixed-id',
        ),
      );
      await bloc.stream.first;

      final node = bloc.state.collections.singleWhere((n) => n.name == 'Login');
      expect(node.id, 'node-fixed-id');
      expect(node.isFolder, isFalse);
    });

    test('SaveRequestToCollection still generates an id when none given', () {
      final bloc = build();
      addTearDown(bloc.close);

      bloc.add(
        const SaveRequestToCollection(
          'Anon',
          HttpRequestConfigEntity(id: 'cfg-2'),
        ),
      );

      return expectLater(
        bloc.stream.first.then(
          (_) => bloc.state.collections.singleWhere((n) => n.name == 'Anon').id,
        ),
        completion(isNotEmpty),
      );
    });

    test(
      'UpdateNodeDescription sets and then clears a node description',
      () async {
        final bloc = build();
        addTearDown(bloc.close);
        await seed(bloc, [leaf('R', 'R')]);

        bloc.add(const UpdateNodeDescription('R', 'auth endpoint'));
        await bloc.stream.first;
        expect(
          CollectionsTreeHelper.findNode(
            bloc.state.collections,
            'R',
          )?.description,
          'auth endpoint',
        );

        bloc.add(const UpdateNodeDescription('R', ''));
        await bloc.stream.first;
        expect(
          CollectionsTreeHelper.findNode(
            bloc.state.collections,
            'R',
          )?.description,
          '',
        );
      },
    );

    test('DeleteNode removes the node from the tree', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [folder('A', 'A'), leaf('R', 'R')]);

      bloc.add(const DeleteNode('R'));
      await bloc.stream.first;

      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'R'),
        isNull,
      );
      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'A'),
        isNotNull,
      );
    });

    test('RenameNode renames in place', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [folder('A', 'A')]);

      bloc.add(const RenameNode('A', 'Renamed'));
      await bloc.stream.first;

      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'A')!.name,
        'Renamed',
      );
    });

    test('MoveNode relocates a leaf into a folder', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [folder('A', 'A'), leaf('R', 'R')]);

      bloc.add(const MoveNode('R', 'A'));
      await bloc.stream.first;

      // No longer at root, now under A.
      expect(bloc.state.collections.any((n) => n.id == 'R'), isFalse);
      final a = CollectionsTreeHelper.findNode(bloc.state.collections, 'A')!;
      expect(a.children.any((n) => n.id == 'R'), isTrue);
    });
  });

  group('saved examples', () {
    SavedExampleEntity example(String id, String name) => SavedExampleEntity(
      id: id,
      name: name,
      capturedAt: DateTime.utc(2026, 6, 14),
      config: const HttpRequestConfigEntity(
        id: 'R',
        statusCode: 200,
        responseBody: 'ok',
      ),
    );

    test('SaveExampleToNode appends to the leaf', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [leaf('R', 'R')]);

      bloc.add(SaveExampleToNode('R', example('e1', 'First')));
      await bloc.stream.first;

      final node = CollectionsTreeHelper.findNode(bloc.state.collections, 'R')!;
      expect(node.examples.map((e) => e.id), ['e1']);
      expect(node.examples.single.config.statusCode, 200);
    });

    test('SaveExampleToNode is a no-op for a missing node', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [leaf('R', 'R')]);

      bloc.add(SaveExampleToNode('nope', example('e1', 'First')));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'R')!.examples,
        isEmpty,
      );
    });

    test('DeleteExample removes the example', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [
        leaf(
          'R',
          'R',
        ).copyWith(examples: [example('e1', 'First'), example('e2', 'Second')]),
      ]);

      bloc.add(const DeleteExample('R', 'e1'));
      await bloc.stream.first;

      expect(
        CollectionsTreeHelper.findNode(
          bloc.state.collections,
          'R',
        )!.examples.map((e) => e.id),
        ['e2'],
      );
    });

    test('RenameExample renames the example', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [
        leaf('R', 'R').copyWith(examples: [example('e1', 'First')]),
      ]);

      bloc.add(const RenameExample('R', 'e1', 'Renamed'));
      await bloc.stream.first;

      expect(
        CollectionsTreeHelper.findNode(
          bloc.state.collections,
          'R',
        )!.examples.single.name,
        'Renamed',
      );
    });
  });

  group('destinations', () => _destinationTests(() => repo, build));

  group('move safety', () {
    test(
      'rejects moving a node into its own descendant (no orphaning)',
      () async {
        final bloc = build();
        addTearDown(bloc.close);
        // A contains B.
        await seed(bloc, [
          folder('A', 'A', children: [folder('B', 'B')]),
        ]);

        bloc.add(const MoveNode('A', 'B')); // would strip the whole subtree
        // The handler returns without emitting, so give the event loop a turn.
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final a = CollectionsTreeHelper.findNode(bloc.state.collections, 'A');
        expect(a, isNotNull, reason: 'A must survive the rejected move');
        expect(
          CollectionsTreeHelper.findNode(bloc.state.collections, 'B'),
          isNotNull,
        );
        expect(a!.children.any((n) => n.id == 'B'), isTrue);
      },
    );

    test('rejects moving a node onto itself', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [folder('A', 'A')]);

      bloc.add(const MoveNode('A', 'A'));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'A'),
        isNotNull,
      );
    });
  });

  group('UpdateNodeVariables', () {
    blocTest<CollectionsBloc, CollectionsState>(
      'sets variables + secretKeys on the target folder',
      build: build,
      seed: () => CollectionsState(collections: [folder('f1', 'API')]),
      act: (bloc) =>
          bloc.add(const UpdateNodeVariables('f1', {'base': 'x'}, {'base'})),
      expect: () => [
        isA<CollectionsState>()
            .having(
              (s) => CollectionsTreeHelper.findNode(
                s.collections,
                'f1',
              )!.variables,
              'variables',
              {'base': 'x'},
            )
            .having(
              (s) => CollectionsTreeHelper.findNode(
                s.collections,
                'f1',
              )!.secretKeys,
              'secretKeys',
              {'base'},
            ),
      ],
    );

    blocTest<CollectionsBloc, CollectionsState>(
      'is a no-op for an unknown id',
      build: build,
      seed: () => CollectionsState(collections: [folder('f1', 'API')]),
      act: (bloc) =>
          bloc.add(const UpdateNodeVariables('ghost', {'a': 'b'}, {})),
      expect: () => const <CollectionsState>[],
    );
  });

  group('persistence', () {
    test('coalesces a burst of edits into a single debounced save', () async {
      final bloc = build(debounce: const Duration(milliseconds: 30));
      addTearDown(bloc.close);

      bloc
        ..add(const AddFolder('One'))
        ..add(const AddFolder('Two'))
        ..add(const AddFolder('Three'));
      await untilCalled(() => repo.saveCollections(any()));
      // Let any stray timers fire.
      await Future<void>.delayed(const Duration(milliseconds: 60));

      verify(() => repo.saveCollections(any())).called(1);
    });

    test('close() flushes a pending debounced save', () async {
      // Long debounce so the timer can't fire before close.
      final bloc = build(debounce: const Duration(seconds: 10))
        ..add(const AddFolder('Pending'));
      await bloc.stream.first; // ensure the edit landed

      await bloc.close();

      verify(() => repo.saveCollections(any())).called(1);
    });

    test('ImportCollections persists immediately (no debounce wait)', () async {
      final bloc = build(debounce: const Duration(seconds: 10));
      addTearDown(bloc.close);

      bloc.add(ImportCollections([folder('I', 'Imported')]));
      await untilCalled(() => repo.saveCollections(any()));

      verify(() => repo.saveCollections(any())).called(1);
      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'I'),
        isNotNull,
      );
    });
  });

  _saveRecoveryTests(() => repo, build, folder);

  _importTests(() => repo, build, folder);

  group('save serialization (race regression)', () {
    test('a flush triggered while a save is in flight never runs the '
        'repository save concurrently', () async {
      var active = 0;
      var maxActive = 0;
      final gate = Completer<void>();
      var held = false;
      when(() => repo.saveCollections(any())).thenAnswer((_) async {
        active++;
        if (active > maxActive) maxActive = active;
        if (!held) {
          held = true;
          await gate.future; // hold save#1 mid-write
        }
        active--;
      });

      final bloc = build();
      addTearDown(bloc.close);

      bloc.add(const AddFolder('One'));
      await untilCalled(() => repo.saveCollections(any())); // save#1 held

      // Import flushes immediately (_commitNow) — it must chain behind the
      // held debounce save, not run alongside it.
      bloc.add(ImportCollections([folder('I', 'Imported')]));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      gate.complete();
      await bloc.flushPendingSaves(); // awaits the whole chain tail

      expect(
        maxActive,
        1,
        reason:
            'overlapping saves diff the repository against the same stale '
            'persisted snapshot — they must be serialized',
      );
    });

    test('a root re-added while the save deleting it is in flight survives on '
        'disk (delete must not land after the skipped re-add)', () async {
      // Real repository impl over a gate-able data source: flush#1 diffs
      // {rename Y, delete X} and is held inside putRoots; an import then
      // re-adds X. Unserialized, flush#2 diffs against the same stale
      // snapshot (X "unchanged" → not written) and flush#1's
      // deleteRoots([X]) lands last — X is gone from disk with no pending
      // save, while the bloc still shows it.
      final ds = _GatedCollectionsDataSource();
      final x = folder('X', 'X');
      final y = folder('Y', 'Y');
      await ds.saveCollections([x, y].map(CollectionNode.fromEntity).toList());
      final realRepo = CollectionsRepositoryImpl(ds);
      final bloc = CollectionsBloc(
        getCollectionsUseCase: GetCollectionsUseCase(realRepo),
        saveCollectionsUseCase: SaveCollectionsUseCase(realRepo),
        saveDebounce: const Duration(milliseconds: 5),
      );
      addTearDown(bloc.close);

      bloc.add(const LoadCollections()); // seeds the repo's diff snapshot
      await bloc.stream.firstWhere((s) => s.collections.length == 2);

      // One debounce burst: a changed root (so flush#1 blocks in putRoots)
      // plus the delete of X (so flush#1 ends with deleteRoots([X])).
      bloc
        ..add(const RenameNode('Y', 'Y2'))
        ..add(const DeleteNode('X'));
      await ds.putStarted.future; // flush#1 now held mid-save

      bloc.add(ImportCollections([x])); // re-adds X, flushes immediately
      await Future<void>.delayed(const Duration(milliseconds: 20));

      ds.putGate.complete(); // release flush#1
      await bloc.flushPendingSaves();
      // Give an unserialized flush#1 time to finish its deleteRoots.
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
        bloc.state.collections.map((n) => n.id),
        contains('X'),
        reason: 'the bloc still shows the re-added root',
      );
      expect(
        ds.store.keys,
        containsAll(<String>['X', 'Y']),
        reason:
            'X was re-added while the save deleting it was in flight — '
            'it must survive on disk (restart would otherwise lose it)',
      );
    });
  });

  for (final failure in ['trash', 'tree']) {
    test('a recapture is recoverable when the $failure write fails', () async {
      final old = leaf('R', 'Previous');
      final next = leaf('R', 'Latest');
      // Another branch can bring the same request ID back into the tree
      // while the previous branch's local capture remains in Trash.
      var trash = const CollectionLibrary().capture([old], old);
      var live = [next];
      final writes = <String>[];
      var fail = true;
      final library = _Library();
      when(library.load).thenAnswer((_) async => trash);
      when(() => repo.getCollections()).thenAnswer((_) async => live);
      when(() => library.save(any())).thenAnswer((call) async {
        writes.add('trash');
        if (fail && failure == 'trash') throw const PersistenceFailure('trash');
        trash = call.positionalArguments.single as CollectionLibrary;
      });
      when(() => repo.saveCollections(any())).thenAnswer((call) async {
        writes.add('tree');
        if (fail && failure == 'tree') throw const PersistenceFailure('tree');
        live = call.positionalArguments.single as List<CollectionNodeEntity>;
      });
      final bloc = CollectionsBloc(
        getCollectionsUseCase: GetCollectionsUseCase(repo),
        saveCollectionsUseCase: SaveCollectionsUseCase(repo),
        library: library,
      )..add(const LoadCollections());
      addTearDown(bloc.close);
      await bloc.stream.firstWhere((state) => !state.isLoading);
      bloc.add(const DeleteNode('R'));
      await bloc.stream.firstWhere((state) => state.saveFailed);
      expect(writes, ['trash', if (failure == 'tree') 'tree']);
      expect(live, [next]);
      expect(trash.trash['R']?.node, failure == 'tree' ? next : old);
      expect(bloc.state.library.trash['R']?.node, next);
      fail = false;
      writes.clear();
      await bloc.flushPendingSaves();
      expect(writes, [if (failure == 'trash') 'trash', 'tree']);
      expect(bloc.state.saveFailed, isFalse);
      expect(live, isEmpty);
      expect(trash.trash.values.single.node, next);
    });
  }

  group('undo restore (A1)', () {
    test('DeleteNode then RestoreNodeSubtree puts the leaf back under its '
        'parent, deep-equal', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [
        folder(
          'f1',
          'Auth',
          children: [leaf('r1', 'Login'), leaf('r2', 'Logout')],
        ),
      ]);
      final captured = CollectionsTreeHelper.findNode(
        bloc.state.collections,
        'r1',
      )!;
      final ancestors = CollectionsTreeHelper.ancestorFolderIds(
        bloc.state.collections,
        'r1',
      );
      final index = CollectionsTreeHelper.siblingIndexOf(
        bloc.state.collections,
        'r1',
      );

      bloc.add(const DeleteNode('r1'));
      await bloc.stream.first;
      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'r1'),
        isNull,
      );

      bloc.add(
        RestoreNodeSubtree(
          node: captured,
          ancestorIds: ancestors,
          siblingIndex: index,
        ),
      );
      await bloc.stream.first;

      final restored = CollectionsTreeHelper.findNode(
        bloc.state.collections,
        'r1',
      );
      expect(restored, captured); // Equatable deep-equal (config included)
      expect(
        CollectionsTreeHelper.parentIdOf(bloc.state.collections, 'r1'),
        'f1',
      );
    });

    test('RestoreNodeSubtree restores a folder with subtree + examples + '
        'variables intact', () async {
      final bloc = build();
      addTearDown(bloc.close);
      final example = SavedExampleEntity(
        id: 'ex1',
        name: 'Example',
        capturedAt: DateTime(2026),
        config: const HttpRequestConfigEntity(id: 'ex1'),
      );
      final subtree = CollectionNodeEntity(
        id: 'f2',
        name: 'Users',
        variables: const {'base': 'https://api.dev'},
        secretKeys: const {'base'},
        children: [
          CollectionNodeEntity(
            id: 'r1',
            name: 'GetUser',
            isFolder: false,
            config: const HttpRequestConfigEntity(id: 'r1'),
            examples: [example],
          ),
        ],
      );
      await seed(bloc, [
        folder('f1', 'Root', children: [subtree]),
      ]);
      final captured = CollectionsTreeHelper.findNode(
        bloc.state.collections,
        'f2',
      )!;

      bloc.add(const DeleteNode('f2'));
      await bloc.stream.first;

      bloc.add(
        RestoreNodeSubtree(
          node: captured,
          ancestorIds: const ['f1'],
          siblingIndex: 0,
        ),
      );
      await bloc.stream.first;

      final restored = CollectionsTreeHelper.findNode(
        bloc.state.collections,
        'f2',
      )!;
      expect(restored, captured);
      expect(restored.variables, {'base': 'https://api.dev'});
      expect(restored.secretKeys, {'base'});
      expect(restored.children.single.examples.single.id, 'ex1');
    });

    test('restore falls back to the nearest surviving ancestor when the '
        'parent vanished', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [
        folder(
          'g',
          'Grand',
          children: [
            folder('f', 'Parent', children: [leaf('r1', 'Req')]),
          ],
        ),
      ]);
      final captured = CollectionsTreeHelper.findNode(
        bloc.state.collections,
        'r1',
      )!;

      bloc.add(const DeleteNode('r1'));
      await bloc.stream.first;
      bloc.add(const DeleteNode('f')); // parent gone too
      await bloc.stream.first;

      bloc.add(
        RestoreNodeSubtree(
          node: captured,
          ancestorIds: const ['g', 'f'],
          siblingIndex: 0,
        ),
      );
      await bloc.stream.first;

      expect(
        CollectionsTreeHelper.parentIdOf(bloc.state.collections, 'r1'),
        'g',
      );
    });

    test('restore falls back to root when no ancestor survives — never '
        'crashes', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [
        folder(
          'g',
          'Grand',
          children: [
            folder('f', 'Parent', children: [leaf('r1', 'Req')]),
          ],
        ),
      ]);
      final captured = CollectionsTreeHelper.findNode(
        bloc.state.collections,
        'r1',
      )!;

      bloc.add(const DeleteNode('r1'));
      await bloc.stream.first;
      bloc.add(const DeleteNode('g'));
      await bloc.stream.first;

      bloc.add(
        RestoreNodeSubtree(
          node: captured,
          ancestorIds: const ['g', 'f'],
          siblingIndex: 3,
        ),
      );
      await bloc.stream.first;

      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'r1'),
        isNotNull,
      );
      expect(
        CollectionsTreeHelper.parentIdOf(bloc.state.collections, 'r1'),
        isNull,
      ); // root level
    });

    test(
      'RestoreNodeSubtree is a no-op when the node id already exists',
      () async {
        final bloc = build();
        addTearDown(bloc.close);
        await seed(bloc, [leaf('r1', 'Req')]);
        final captured = CollectionsTreeHelper.findNode(
          bloc.state.collections,
          'r1',
        )!;

        bloc
          ..add(
            RestoreNodeSubtree(
              node: captured,
              ancestorIds: const [],
              siblingIndex: 0,
            ),
          )
          // No emission expected; poke another event to prove liveness.
          ..add(const AddFolder('After'));
        await bloc.stream.first;

        expect(
          bloc.state.collections.where((n) => n.id == 'r1'),
          hasLength(1),
          reason: 'double-restore must not duplicate the node',
        );
      },
    );

    test(
      'DeleteExample then RestoreExample re-inserts at the original index',
      () async {
        final bloc = build();
        addTearDown(bloc.close);
        final ex1 = SavedExampleEntity(
          id: 'e1',
          name: 'One',
          capturedAt: DateTime(2026),
          config: const HttpRequestConfigEntity(id: 'e1'),
        );
        final ex2 = SavedExampleEntity(
          id: 'e2',
          name: 'Two',
          capturedAt: DateTime(2026),
          config: const HttpRequestConfigEntity(id: 'e2'),
        );
        await seed(bloc, [
          CollectionNodeEntity(
            id: 'r1',
            name: 'Req',
            isFolder: false,
            config: const HttpRequestConfigEntity(id: 'r1'),
            examples: [ex1, ex2],
          ),
        ]);

        bloc.add(const DeleteExample('r1', 'e1'));
        await bloc.stream.first;

        bloc.add(RestoreExample(nodeId: 'r1', example: ex1, exampleIndex: 0));
        await bloc.stream.first;

        final node = CollectionsTreeHelper.findNode(
          bloc.state.collections,
          'r1',
        )!;
        expect(node.examples.map((e) => e.id).toList(), ['e1', 'e2']);
      },
    );

    test('RestoreExample is a no-op when the owning node is gone', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [leaf('other', 'Other')]);
      final ex = SavedExampleEntity(
        id: 'e1',
        name: 'One',
        capturedAt: DateTime(2026),
        config: const HttpRequestConfigEntity(id: 'e1'),
      );

      bloc
        ..add(RestoreExample(nodeId: 'ghost', example: ex, exampleIndex: 0))
        ..add(const AddFolder('After'));
      await bloc.stream.first;

      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'ghost'),
        isNull,
      );
    });
  });

  group('loading', () {
    blocTest<CollectionsBloc, CollectionsState>(
      'LoadCollections emits loading, then the sorted repository tree',
      build: build,
      setUp: () {
        when(
          () => repo.getCollections(),
        ).thenAnswer((_) async => [leaf('r1', 'Zeta'), folder('f1', 'Alpha')]);
      },
      act: (bloc) => bloc.add(const LoadCollections()),
      expect: () => [
        isA<CollectionsState>().having((s) => s.isLoading, 'isLoading', true),
        isA<CollectionsState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.collections.map((n) => n.id),
              'ids (folders sorted first)',
              ['f1', 'r1'],
            ),
      ],
    );

    blocTest<CollectionsBloc, CollectionsState>(
      'LoadCollections failure clears isLoading and keeps the tree — '
      'never throws',
      build: build,
      setUp: () {
        when(() => repo.getCollections())
            .thenThrow(const PersistenceFailure('box corrupted'));
      },
      act: (bloc) => bloc.add(const LoadCollections()),
      expect: () => [
        isA<CollectionsState>().having((s) => s.isLoading, 'isLoading', true),
        isA<CollectionsState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having((s) => s.collections, 'collections', isEmpty),
      ],
    );
  });

  group('handler edges', () {
    test('UpdateNodeRequest swaps the config on the target node', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [leaf('R', 'R')]);

      bloc.add(
        const UpdateNodeRequest(
          'R',
          HttpRequestConfigEntity(
            id: 'R',
            method: 'POST',
            url: 'https://api.dev/users',
          ),
        ),
      );
      await bloc.stream.first;

      final node = CollectionsTreeHelper.findNode(bloc.state.collections, 'R')!;
      expect(node.config?.method, 'POST');
      expect(node.config?.url, 'https://api.dev/users');
    });

    test('UpdateNodeRequest is a no-op for an unknown id', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [leaf('R', 'R')]);

      bloc
        ..add(
          const UpdateNodeRequest(
            'ghost',
            HttpRequestConfigEntity(id: 'ghost'),
          ),
        )
        // No emission expected; poke another event to prove liveness.
        ..add(const AddFolder('After'));
      await bloc.stream.first;

      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'ghost'),
        isNull,
      );
    });

    test('UpdateNodeDescription is a no-op for an unknown id', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [leaf('R', 'R')]);

      bloc
        ..add(const UpdateNodeDescription('ghost', 'text'))
        ..add(const AddFolder('After'));
      await bloc.stream.first;

      expect(
        CollectionsTreeHelper.findNode(
          bloc.state.collections,
          'R',
        )?.description,
        isNull,
      );
    });

    test('DeleteExample is a no-op when the owning node is missing', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [leaf('R', 'R')]);

      bloc
        ..add(const DeleteExample('ghost', 'e1'))
        ..add(const AddFolder('After'));
      await bloc.stream.first;

      expect(
        bloc.state.collections.any((n) => n.name == 'After'),
        isTrue,
        reason: 'the bloc must stay live after the no-op',
      );
    });

    test('RenameExample is a no-op when the owning node is missing', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [leaf('R', 'R')]);

      bloc
        ..add(const RenameExample('ghost', 'e1', 'New'))
        ..add(const AddFolder('After'));
      await bloc.stream.first;

      expect(
        bloc.state.collections.any((n) => n.name == 'After'),
        isTrue,
        reason: 'the bloc must stay live after the no-op',
      );
    });

    test('AddFolder with a stale parentId falls back to the root', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [folder('A', 'A')]);

      bloc.add(const AddFolder('Orphan', parentId: 'ghost'));
      await bloc.stream.first;

      expect(
        bloc.state.collections.any((n) => n.name == 'Orphan' && n.isFolder),
        isTrue,
      );
      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'A')!.children,
        isEmpty,
      );
    });

    test('ImportCollections with an empty list neither emits nor '
        'saves', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await seed(bloc, [folder('A', 'A')]);
      clearInteractions(repo);

      bloc.add(const ImportCollections([]));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // An empty import must not trigger the immediate (_commitNow) save.
      verifyNever(() => repo.saveCollections(any()));
      expect(bloc.state.collections.map((n) => n.id), ['A']);

      // And the bloc stays live.
      bloc.add(const AddFolder('After'));
      await bloc.stream.first;
      expect(bloc.state.collections.any((n) => n.name == 'After'), isTrue);
    });

    test('a failing debounced save is logged, never thrown — the bloc keeps '
        'accepting edits', () async {
      when(() => repo.saveCollections(any()))
          .thenThrow(const PersistenceFailure('disk full'));
      final bloc = build();
      addTearDown(bloc.close);

      bloc.add(const AddFolder('One'));
      await bloc.stream.first;
      await untilCalled(() => repo.saveCollections(any()));
      // Give the failed flush a turn to (not) blow up.
      await Future<void>.delayed(const Duration(milliseconds: 20));

      bloc.add(const AddFolder('Two'));
      await bloc.stream.first;

      expect(
        bloc.state.collections.map((n) => n.name),
        containsAll(<String>['One', 'Two']),
      );
    });
  });

  group('ReplaceCollections local-only store (M6)', () {
    SavedExampleEntity example(String id) => SavedExampleEntity(
      id: id,
      name: 'Example $id',
      capturedAt: DateTime.fromMillisecondsSinceEpoch(1),
      config: HttpRequestConfigEntity(id: 'cfg-$id'),
    );

    /// Replaces the tree and waits for the (immediate) emit — the same shape
    /// as [seed], named for readability in the round-trip scenarios.
    Future<void> replace(
      CollectionsBloc bloc,
      List<CollectionNodeEntity> nodes,
    ) async {
      bloc.add(ReplaceCollections(nodes));
      await bloc.stream.first;
    }

    test('branch round trip restores examples and secret values for a node '
        'absent from the intermediate forest', () async {
      final bloc = build();
      addTearDown(bloc.close);

      // Branch A, live: leaf R has a saved example, folder F a secret value.
      await seed(bloc, [
        folder('F', 'API').copyWith(
          variables: {'base': 'https://api.dev', 'token': 'sk-123'},
          secretKeys: {'token'},
        ),
        leaf('R', 'R').copyWith(examples: [example('ex1')]),
      ]);

      // Switch to branch B, which has neither R nor F. The caller's
      // overlayLocalOnly(onDiskB, liveA) is an identity pass here (no
      // shared ids) — exactly the M6 hole.
      await replace(bloc, [leaf('other', 'Other')]);

      // Switch back to branch A: R and F return from disk WITHOUT their
      // app-only data (examples stripped, secret masked to ''), and the
      // caller's overlay can't help — the live forest is branch B's.
      await replace(bloc, [
        folder('F', 'API').copyWith(
          variables: {'base': 'https://api.dev', 'token': ''},
          secretKeys: {'token'},
        ),
        leaf('R', 'R'),
      ]);

      final r = CollectionsTreeHelper.findNode(bloc.state.collections, 'R')!;
      expect(r.examples.map((e) => e.id), [
        'ex1',
      ], reason: 'the bloc store must restore what the belt overlay missed');
      final f = CollectionsTreeHelper.findNode(bloc.state.collections, 'F')!;
      expect(f.variables, {'base': 'https://api.dev', 'token': 'sk-123'});
    });

    test('a node that stays present is untouched by the store', () async {
      final bloc = build();
      addTearDown(bloc.close);

      await seed(bloc, [
        folder(
          'F',
          'API',
        ).copyWith(variables: {'token': 'local-secret'}, secretKeys: {'token'}),
        leaf('S', 'S').copyWith(examples: [example('ex-old')]),
      ]);

      // Both nodes survive the replace. The caller's belt overlay already
      // produced the incoming forest: S carries a FRESHER example and F a
      // deliberate non-empty upstream secret — the store must not stomp
      // either with its older harvest.
      await replace(bloc, [
        folder(
          'F',
          'API',
        ).copyWith(variables: {'token': 'upstream'}, secretKeys: {'token'}),
        leaf('S', 'S').copyWith(examples: [example('ex-new')]),
      ]);

      final s = CollectionsTreeHelper.findNode(bloc.state.collections, 'S')!;
      expect(s.examples.map((e) => e.id), ['ex-new']);
      final f = CollectionsTreeHelper.findNode(bloc.state.collections, 'F')!;
      expect(f.variables['token'], 'upstream');
    });

    test('restored entries are pruned — a deliberate delete is not resurrected '
        'by a later round trip', () async {
      final bloc = build();
      addTearDown(bloc.close);

      await seed(bloc, [
        leaf('R', 'R').copyWith(examples: [example('ex1')]),
      ]);

      // Round trip 1: away (harvests R) and back (restores + prunes R).
      await replace(bloc, [leaf('other', 'Other')]);
      await replace(bloc, [leaf('R', 'R')]);
      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'R')!.examples,
        isNotEmpty,
      );

      // The user now deletes the example for good.
      bloc.add(const DeleteExample('R', 'ex1'));
      await bloc.stream.first;

      // Round trip 2: R leaves (nothing app-only to harvest) and returns.
      // A stale, unpruned entry from round trip 1 would resurrect ex1.
      await replace(bloc, [leaf('other', 'Other')]);
      await replace(bloc, [leaf('R', 'R')]);

      expect(
        CollectionsTreeHelper.findNode(bloc.state.collections, 'R')!.examples,
        isEmpty,
        reason: 'the prune-on-restore must forget deliberately-deleted data',
      );
    });

    test('the store is LRU-capped at 200 node entries', () async {
      final bloc = build();
      addTearDown(bloc.close);

      // 201 leaves, each with one example. Names sort N001..N201, so the
      // harvest walk (over the sorted forest) inserts them in that order and
      // the cap evicts the oldest entry: N001.
      final many = [
        for (var i = 1; i <= 201; i++)
          leaf(
            'N${i.toString().padLeft(3, '0')}',
            'N${i.toString().padLeft(3, '0')}',
          ).copyWith(examples: [example('ex-$i')]),
      ];
      await seed(bloc, many);

      // Away (harvest all 201, evict the first) and back (bare from disk).
      await replace(bloc, [leaf('other', 'Other')]);
      await replace(bloc, [
        for (final node in many) node.copyWith(examples: []),
      ]);

      final tree = bloc.state.collections;
      expect(
        CollectionsTreeHelper.findNode(tree, 'N001')!.examples,
        isEmpty,
        reason: 'the oldest harvest past the 200-entry cap is dropped',
      );
      expect(CollectionsTreeHelper.findNode(tree, 'N002')!.examples, [
        example('ex-2'),
      ]);
      expect(CollectionsTreeHelper.findNode(tree, 'N201')!.examples, [
        example('ex-201'),
      ]);
    });
  });
}

void _destinationTests(
  MockCollectionsRepository Function() repository,
  CollectionsBloc Function() build,
) {
  const request = CollectionNodeEntity(
    id: 'R',
    name: 'Request',
    isFolder: false,
    config: HttpRequestConfigEntity(id: 'R'),
  );
  const source = CollectionNodeEntity(id: 'A', name: 'A', children: [request]);
  const holder = CollectionNodeEntity(
    id: 'H',
    name: 'Holder',
    children: [source],
  );
  // Legacy moves could attach folders under a request. Such rows are
  // present in storage but unreachable from the visible tree.
  const leaf = CollectionNodeEntity(
    id: 'leaf',
    name: 'Not a folder',
    isFolder: false,
    config: HttpRequestConfigEntity(id: 'leaf'),
    children: [CollectionNodeEntity(id: 'hidden', name: 'Hidden')],
  );

  late CollectionsBloc bloc;
  setUp(() {
    bloc = build();
    addTearDown(bloc.close);
  });

  for (final destination in ['ghost', 'leaf', 'hidden', 'A']) {
    test(
      'MoveNode leaves the original parent intact for $destination',
      () async {
        bloc.add(const ReplaceCollections([source, leaf]));
        await bloc.flushPendingSaves();
        final before = bloc.state;
        final repo = repository();
        clearInteractions(repo);
        bloc.add(MoveNode('R', destination));
        await bloc.flushPendingSaves();
        expect(bloc.state, same(before));
        expect(
          CollectionsTreeHelper.parentIdOf(bloc.state.collections, 'R'),
          'A',
        );
        verifyNever(() => repo.saveCollections(any()));
      },
    );
  }

  test(
    'MoveNode keeps a subtree when a queued reload removes its target',
    () async {
      const destination = CollectionNodeEntity(id: 'B', name: 'B');
      bloc.add(const ReplaceCollections([holder, destination]));
      await bloc.stream.first;
      bloc
        ..add(const ReplaceCollections([holder]))
        ..add(const MoveNode('A', 'B'));
      await bloc.flushPendingSaves();
      expect(bloc.state.collections, [holder]);
    },
  );

  test(
    'creation still saves at root if the former folder is a request',
    () async {
      bloc
        ..add(const ReplaceCollections([leaf]))
        ..add(const AddFolder('New folder', parentId: 'leaf', id: 'new'))
        ..add(
          const SaveRequestToCollection(
            'New request',
            HttpRequestConfigEntity(id: 'new-request'),
            parentId: 'leaf',
            id: 'saved',
          ),
        );
      await bloc.flushPendingSaves();
      final tree = bloc.state.collections;
      expect(tree.map((n) => n.id), unorderedEquals(['new', 'saved', 'leaf']));
      expect(CollectionsTreeHelper.findNode(tree, 'leaf'), leaf);
    },
  );

  test('restore skips a destination below a request', () async {
    const root = CollectionNodeEntity(
      id: 'root',
      name: 'Root',
      children: [leaf],
    );
    bloc
      ..add(const ReplaceCollections([root]))
      ..add(
        const RestoreNodeSubtree(
          node: request,
          ancestorIds: ['root', 'leaf', 'hidden'],
          siblingIndex: 0,
        ),
      );
    await bloc.flushPendingSaves();
    expect(
      CollectionsTreeHelper.parentIdOf(bloc.state.collections, 'R'),
      'root',
    );
  });
}

void _importTests(
  MockCollectionsRepository Function() source,
  CollectionsBloc Function({Duration debounce}) build,
  CollectionNodeEntity Function(String id, String name) folder,
) {
  group('import confirmation', () {
    late MockCollectionsRepository repo;
    setUp(() => repo = source());

    for (final fail in [true, false]) {
      test(
        'waits for the original read and preserves local roots (fail=$fail)',
        () async {
          final reading = Completer<List<CollectionNodeEntity>>();
          final saving = Completer<void>();
          final saved = Completer<bool>();
          when(() => repo.getCollections()).thenAnswer((_) => reading.future);
          when(() => repo.saveCollections(any()))
              .thenAnswer((_) => saving.future);
          final bloc = build(debounce: const Duration(hours: 1));
          addTearDown(bloc.close);
          bloc.add(const LoadCollections());
          await bloc.stream.firstWhere((s) => s.isLoading);
          final incoming = folder('a', 'New');
          bloc.add(ImportCollections([incoming], saved: saved));
          await bloc.stream.firstWhere((s) => s.collections.isNotEmpty);
          expect(saved.isCompleted, isFalse);
          verifyNever(() => repo.saveCollections(any()));
          final local = [folder('b', 'Existing')];
          if (fail) {
            reading.completeError(const PersistenceFailure('read'));
            expect(await saved.future, isFalse);
            expect(bloc.state.saveFailed, isTrue);
            verifyNever(() => repo.saveCollections(any()));
            when(() => repo.getCollections()).thenAnswer((_) async => local);
            saving.complete();
            await bloc.flushPendingSaves();
          } else {
            reading.complete(local);
            await untilCalled(() => repo.saveCollections(any()));
            expect(saved.isCompleted, isFalse);
            saving.complete();
            expect(await saved.future, isTrue);
          }
          final roots = verify(() => repo.saveCollections(captureAny()))
              .captured
              .single;
          expect(roots, unorderedEquals([...local, incoming]));
          expect(bloc.state.saveFailed, isFalse);
        },
      );
    }

    test('close skips placeholder writes and resolves the import', () async {
      final reading = Completer<List<CollectionNodeEntity>>();
      final saved = Completer<bool>();
      when(() => repo.getCollections()).thenAnswer((_) => reading.future);
      final bloc = build()..add(const LoadCollections());
      await bloc.stream.firstWhere((s) => s.isLoading);
      bloc.add(ImportCollections([folder('a', 'New')], saved: saved));
      await bloc.stream.firstWhere((s) => s.collections.isNotEmpty);
      await bloc.close();
      expect(await saved.future, isFalse);
      reading.complete([]);
      await Future<void>.delayed(Duration.zero);
      verifyNever(() => repo.saveCollections(any()));
    });

    test(
      'coalesced imports reflect the write that actually contained them',
      () async {
        final first = Completer<void>();
        final results = List.generate(3, (_) => Completer<bool>());
        var writes = 0;
        when(() => repo.saveCollections(any())).thenAnswer((_) async {
          if (++writes == 1) await first.future;
          if (writes == 2) throw const PersistenceFailure('write');
        });
        final bloc = build();
        addTearDown(bloc.close);
        for (final (i, result) in results.indexed) {
          bloc.add(ImportCollections([folder('$i', 'New $i')], saved: result));
        }
        await bloc.stream.firstWhere((s) => s.collections.length == 3);
        expect(results.any((r) => r.isCompleted), isFalse);
        first.complete();
        expect(await Future.wait(results.map((r) => r.future)), [
          true,
          false,
          false,
        ]);
        // A later pass cannot change the original result.
        await bloc.flushPendingSaves();
        expect(bloc.state.collections, hasLength(3));
      },
    );

    test(
      'a rejected input resolves without writing or replacing existing data',
      () async {
        final bloc = build();
        addTearDown(bloc.close);
        final original = folder('same', 'Original');
        bloc.add(ReplaceCollections([original]));
        await bloc.flushPendingSaves();
        clearInteractions(repo);
        for (final roots in [
          <CollectionNodeEntity>[],
          [folder('same', 'Other')],
        ]) {
          final accepted = Completer<bool>();
          final saved = Completer<bool>();
          bloc.add(ImportCollections(roots, accepted: accepted, saved: saved));
          expect(await accepted.future, isFalse);
          expect(await saved.future, isFalse);
        }
        expect(bloc.state.collections, [original]);
        verifyNever(() => repo.saveCollections(any()));
      },
    );
  });
}

void _saveRecoveryTests(
  MockCollectionsRepository Function() source,
  CollectionsBloc Function({Duration debounce}) build,
  CollectionNodeEntity Function(String id, String name) folder,
) {
  group('save recovery', () {
    late MockCollectionsRepository repo;
    setUp(() => repo = source());

    test(
      'an automatic failure stays visible until the latest edit lands',
      () async {
        const cause = PersistenceFailure('private folder name');
        when(() => repo.saveCollections(any())).thenThrow(cause);
        final bloc = build();
        addTearDown(bloc.close);
        bloc.add(const AddFolder('Original'));
        final failed = await bloc.stream.firstWhere((s) => s.saveFailed);
        expect(failed.collections.single.name, 'Original');

        await expectLater(
          bloc.flushPendingSaves(),
          throwsA(
            isA<PersistenceFailure>().having(
              (f) => f.message,
              'message',
              isNot(contains(cause.message)),
            ),
          ),
        );
        expect(bloc.state.saveFailed, isTrue);

        final gate = Completer<void>();
        final started = Completer<List<CollectionNodeEntity>>();
        when(() => repo.saveCollections(any())).thenAnswer((call) {
          started.complete(
            call.positionalArguments.first as List<CollectionNodeEntity>,
          );
          return gate.future;
        });
        bloc.add(const AddFolder('New'));
        final retry = bloc.flushPendingSaves();
        expect((await started.future).map((n) => n.name), ['New', 'Original']);
        expect(bloc.state.saveFailed, isTrue);
        gate.complete();
        await retry;
        expect(bloc.state.saveFailed, isFalse);
      },
    );

    test(
      'an explicit flush includes edits still waiting for event dispatch',
      () async {
        final bloc = build(debounce: const Duration(hours: 1));
        addTearDown(bloc.close);
        bloc
          ..add(const AddFolder('First'))
          ..add(const AddFolder('Second'));
        await bloc.flushPendingSaves();
        final saved =
            verify(() => repo.saveCollections(captureAny())).captured.last
                as List<CollectionNodeEntity>;
        expect(saved.map((n) => n.name), ['First', 'Second']);
      },
    );

    test(
      'edits made during an explicit write are drained before it returns',
      () async {
        final bloc = build(debounce: const Duration(hours: 1));
        addTearDown(bloc.close);
        final gate = Completer<void>();
        final saves = <List<CollectionNodeEntity>>[];
        when(() => repo.saveCollections(any())).thenAnswer((call) {
          saves.add(
            call.positionalArguments.first as List<CollectionNodeEntity>,
          );
          return gate.future;
        });
        bloc.add(const AddFolder('Before'));
        await bloc.stream.first;
        final flushing = bloc.flushPendingSaves();
        await untilCalled(() => repo.saveCollections(any()));
        bloc.add(const AddFolder('During'));
        await bloc.stream.first;
        gate.complete();
        await flushing;
        expect(saves, hasLength(2));
        expect(saves.last.map((n) => n.name), ['Before', 'During']);
      },
    );

    test('close drains a queued edit even on failure', () async {
      when(() => repo.saveCollections(any()))
          .thenThrow(const PersistenceFailure('unavailable'));
      final bloc = build(debounce: const Duration(hours: 1))
        ..add(const AddFolder('Pending'));
      await bloc.close();
      verify(() => repo.saveCollections(any())).called(1);
    });
    test(
      'an unread box is never replaced by edits before a successful retry',
      () async {
        when(repo.getCollections)
            .thenThrow(const PersistenceFailure('unavailable'));
        final bloc = build();
        addTearDown(bloc.close);
        bloc.add(const LoadCollections());
        await bloc.stream.firstWhere((s) => !s.isLoading);
        expect(bloc.state.saveFailed, isTrue);

        bloc.add(const AddFolder('New'));
        await expectLater(
          bloc.flushPendingSaves(),
          throwsA(isA<PersistenceFailure>()),
        );
        verifyNever(() => repo.saveCollections(any()));
        expect(bloc.state.collections.single.name, 'New');

        when(repo.getCollections)
            .thenAnswer((_) async => [folder('existing', 'Existing')]);
        await bloc.flushPendingSaves();
        expect(bloc.state.saveFailed, isFalse);
        final saved =
            verify(() => repo.saveCollections(captureAny())).captured.single
                as List<CollectionNodeEntity>;
        expect(saved.map((node) => node.name), ['Existing', 'New']);
      },
    );

    test(
      'edits during the first read wait for and preserve existing roots',
      () async {
        final gate = Completer<List<CollectionNodeEntity>>();
        when(repo.getCollections).thenAnswer((_) => gate.future);
        final bloc = build();
        addTearDown(bloc.close);
        bloc.add(const LoadCollections());
        await bloc.stream.first;
        bloc.add(const AddFolder('New'));
        await bloc.stream.first;
        final saving = bloc.flushPendingSaves();
        await Future<void>.delayed(const Duration(milliseconds: 15));
        verifyNever(() => repo.saveCollections(any()));
        gate.complete([folder('existing', 'Existing')]);
        await saving;
        final saved =
            verify(() => repo.saveCollections(captureAny())).captured.single
                as List<CollectionNodeEntity>;
        expect(saved.map((node) => node.name), ['Existing', 'New']);
      },
    );

    test(
      'retry of a failed library read preserves both annotations and deletes',
      () async {
        final library = _Library();
        when(library.load).thenThrow(const PersistenceFailure('unreadable'));
        when(() => library.save(any())).thenAnswer((_) async {});
        when(repo.getCollections).thenAnswer(
          (_) async => [folder('keep', 'Keep'), folder('delete', 'Delete')],
        );
        final bloc = CollectionsBloc(
          getCollectionsUseCase: GetCollectionsUseCase(repo),
          saveCollectionsUseCase: SaveCollectionsUseCase(repo),
          library: library,
        );
        addTearDown(bloc.close);
        bloc.add(const LoadCollections());
        await bloc.stream.firstWhere((s) => !s.isLoading);
        expect(bloc.state.saveFailed, isTrue);
        expect(bloc.state.collections, hasLength(2));
        bloc.add(const DeleteNode('delete'));
        await expectLater(
          bloc.flushPendingSaves(),
          throwsA(isA<PersistenceFailure>()),
        );
        verifyNever(() => repo.saveCollections(any()));
        verifyNever(() => library.save(any()));

        when(library.load).thenAnswer(
          (_) async => const CollectionLibrary().tag('keep', ['existing-tag']),
        );
        await bloc.flushPendingSaves();
        expect(bloc.state.saveFailed, isFalse);
        expect(bloc.state.collections.single.id, 'keep');
        expect(bloc.state.library.trash, contains('delete'));
        expect(bloc.state.library.tags['keep'], {'existing-tag'});
        verify(repo.getCollections).called(1);
      },
    );
  });
}
