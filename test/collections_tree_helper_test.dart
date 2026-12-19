import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';

CollectionNodeEntity folder(
  String id,
  String name, {
  List<CollectionNodeEntity> children = const [],
  bool favorite = false,
}) => CollectionNodeEntity(
  id: id,
  name: name,
  children: children,
  isFavorite: favorite,
);

CollectionNodeEntity leaf(String id, String name, {bool favorite = false}) =>
    CollectionNodeEntity(
      id: id,
      name: name,
      isFolder: false,
      config: HttpRequestConfigEntity(id: id, url: 'https://example.com/$id'),
      isFavorite: favorite,
    );

void main() {
  group('findNode', () {
    test('finds a root node', () {
      final nodes = [folder('a', 'A'), folder('b', 'B')];
      expect(CollectionsTreeHelper.findNode(nodes, 'b')?.id, 'b');
    });

    test('finds a deeply nested node', () {
      final nodes = [
        folder(
          'root',
          'Root',
          children: [
            folder('mid', 'Mid', children: [leaf('deep', 'Deep')]),
          ],
        ),
      ];
      expect(CollectionsTreeHelper.findNode(nodes, 'deep')?.name, 'Deep');
    });

    test('returns null for missing id', () {
      final nodes = [folder('a', 'A')];
      expect(CollectionsTreeHelper.findNode(nodes, 'zz'), isNull);
    });
  });

  test('sorting edits reuses only untouched immutable branches', () {
    final original = CollectionsTreeHelper.sort([
      folder('one', 'A', children: [leaf('x', 'X'), leaf('y', 'Y')]),
      folder('two', 'B', children: [leaf('w', 'W')]),
    ]);
    final renamed = CollectionsTreeHelper.sort(
      CollectionsTreeHelper.renameInTree(original, 'y', 'A'),
    );
    expect(renamed.last, same(original.last));
    expect(renamed.first.children.map((n) => n.id), ['y', 'x']);
    expect(original.first.children.last.name, 'Y');
    final removed = CollectionsTreeHelper.removeFromTree(renamed, 'x');
    expect(removed.last, same(original.last));
    expect(removed.first.children.single.id, 'y');
    final restored = CollectionsTreeHelper.sort(
      CollectionsTreeHelper.insertIntoTree(removed, 'one', leaf('x', 'X'), 0),
    );
    expect(restored.last, same(original.last));
    expect(restored.first.children.map((n) => n.id), ['y', 'x']);
    expect(
      CollectionsTreeHelper.removeFromTree(restored, 'missing'),
      same(restored),
    );
  });

  group('sort', () {
    test('orders favorites first, then folders-before-leaves, alphabetical '
        'within each tier', () {
      final nodes = [
        leaf('z-leaf', 'Zebra'),
        folder('b-folder', 'Beta'),
        leaf('fav-leaf', 'Alpha', favorite: true),
        folder('fav-folder', 'Gamma', favorite: true),
        folder('a-folder', 'Alpha'),
      ];
      final sorted = CollectionsTreeHelper.sort(nodes);
      // Favorites first (folders before leaves within favorites),
      // then non-favorites (folders before leaves, alphabetical).
      expect(sorted.map((n) => n.id).toList(), [
        'fav-folder',
        'fav-leaf',
        'a-folder',
        'b-folder',
        'z-leaf',
      ]);
    });

    test('recurses into children', () {
      final nodes = [
        folder(
          'root',
          'Root',
          children: [leaf('c', 'C'), leaf('a', 'A'), leaf('b', 'B')],
        ),
      ];
      final sorted = CollectionsTreeHelper.sort(nodes);
      expect(sorted.first.children.map((n) => n.id).toList(), ['a', 'b', 'c']);
    });

    test('does not mutate input', () {
      final original = [leaf('b', 'B'), leaf('a', 'A')];
      final beforeIds = original.map((n) => n.id).toList();
      CollectionsTreeHelper.sort(original);
      expect(original.map((n) => n.id).toList(), beforeIds);
    });
  });

  group('addToParent', () {
    test('appends to named parent', () {
      final nodes = [
        folder('p', 'P', children: [leaf('x', 'X')]),
      ];
      final result = CollectionsTreeHelper.addToParent(
        nodes,
        'p',
        leaf('y', 'Y'),
      );
      expect(result.first.children.map((n) => n.id), ['x', 'y']);
    });

    test('appends to deeply nested parent', () {
      final nodes = [
        folder('a', 'A', children: [folder('b', 'B', children: [])]),
      ];
      final result = CollectionsTreeHelper.addToParent(
        nodes,
        'b',
        leaf('c', 'C'),
      );
      final b = result.first.children.first;
      expect(b.children.map((n) => n.id), ['c']);
    });

    test('no-op when parent id does not exist', () {
      final nodes = [folder('a', 'A')];
      final result = CollectionsTreeHelper.addToParent(
        nodes,
        'missing',
        leaf('x', 'X'),
      );
      expect(result.first.children, isEmpty);
    });
  });

  group('removeFromTree', () {
    test('removes root node', () {
      final nodes = [folder('a', 'A'), folder('b', 'B')];
      final result = CollectionsTreeHelper.removeFromTree(nodes, 'a');
      expect(result.map((n) => n.id), ['b']);
    });

    test('removes nested node', () {
      final nodes = [
        folder('a', 'A', children: [leaf('x', 'X'), leaf('y', 'Y')]),
      ];
      final result = CollectionsTreeHelper.removeFromTree(nodes, 'x');
      expect(result.first.children.map((n) => n.id), ['y']);
    });

    test('removes entire subtree when removing a folder', () {
      final nodes = [
        folder('p', 'P', children: [leaf('x', 'X')]),
      ];
      final result = CollectionsTreeHelper.removeFromTree(nodes, 'p');
      expect(result, isEmpty);
    });
  });

  group('renameInTree', () {
    test('renames matching node, deep', () {
      final nodes = [
        folder('p', 'P', children: [leaf('x', 'X')]),
      ];
      final result = CollectionsTreeHelper.renameInTree(nodes, 'x', 'NEW');
      expect(result.first.children.first.name, 'NEW');
    });

    test('no-op when id missing', () {
      final nodes = [folder('p', 'P')];
      final result = CollectionsTreeHelper.renameInTree(nodes, 'zz', 'X');
      expect(result, equals(nodes));
    });
  });

  group('toggleFavoriteInTree', () {
    test('toggles twice is a no-op', () {
      final nodes = [leaf('x', 'X')];
      final toggledOnce = CollectionsTreeHelper.toggleFavoriteInTree(
        nodes,
        'x',
      );
      final toggledTwice = CollectionsTreeHelper.toggleFavoriteInTree(
        toggledOnce,
        'x',
      );
      expect(toggledOnce.first.isFavorite, true);
      expect(toggledTwice.first.isFavorite, false);
    });
  });

  group('updateConfigInTree', () {
    test('replaces config on the target leaf', () {
      final nodes = [leaf('x', 'X')];
      const newConfig = HttpRequestConfigEntity(
        id: 'x',
        method: 'POST',
        url: 'https://new',
      );
      final result = CollectionsTreeHelper.updateConfigInTree(
        nodes,
        'x',
        newConfig,
      );
      expect(result.first.config?.url, 'https://new');
      expect(result.first.config?.method, 'POST');
    });
  });

  group('saved examples', () {
    SavedExampleEntity example(String id, String name) => SavedExampleEntity(
      id: id,
      name: name,
      capturedAt: DateTime.utc(2026, 6, 14),
      config: const HttpRequestConfigEntity(
        id: 'x',
        responseBody: '{"ok":true}',
        statusCode: 200,
      ),
    );

    test('addExampleToNode appends to the target leaf (newest last)', () {
      final nodes = [leaf('x', 'X')];
      final result = CollectionsTreeHelper.addExampleToNode(
        nodes,
        'x',
        example('e1', 'First'),
      );
      expect(result.first.examples.map((e) => e.id), ['e1']);
      // The carried response snapshot survives.
      expect(result.first.examples.first.config.statusCode, 200);
      expect(result.first.examples.first.config.responseBody, '{"ok":true}');
    });

    test('addExampleToNode does not mutate the input list', () {
      final nodes = [leaf('x', 'X')];
      CollectionsTreeHelper.addExampleToNode(
        nodes,
        'x',
        example('e1', 'First'),
      );
      expect(nodes.first.examples, isEmpty);
    });

    test('addExampleToNode is a no-op for a missing id', () {
      final nodes = [leaf('x', 'X')];
      final result = CollectionsTreeHelper.addExampleToNode(
        nodes,
        'nope',
        example('e1', 'First'),
      );
      expect(result.first.examples, isEmpty);
    });

    test('removeExampleFromNode drops only the matching example', () {
      final nodes = [
        leaf(
          'x',
          'X',
        ).copyWith(examples: [example('e1', 'First'), example('e2', 'Second')]),
      ];
      final result = CollectionsTreeHelper.removeExampleFromNode(
        nodes,
        'x',
        'e1',
      );
      expect(result.first.examples.map((e) => e.id), ['e2']);
    });

    test('renameExampleInNode renames only the matching example', () {
      final nodes = [
        leaf(
          'x',
          'X',
        ).copyWith(examples: [example('e1', 'First'), example('e2', 'Second')]),
      ];
      final result = CollectionsTreeHelper.renameExampleInNode(
        nodes,
        'x',
        'e2',
        'Renamed',
      );
      expect(
        result.first.examples.firstWhere((e) => e.id == 'e2').name,
        'Renamed',
      );
      expect(
        result.first.examples.firstWhere((e) => e.id == 'e1').name,
        'First',
      );
    });

    test('examples on a nested leaf are reachable', () {
      final nodes = [
        folder('root', 'Root', children: [leaf('deep', 'Deep')]),
      ];
      final result = CollectionsTreeHelper.addExampleToNode(
        nodes,
        'deep',
        example('e1', 'First'),
      );
      final deep = CollectionsTreeHelper.findNode(result, 'deep');
      expect(deep?.examples.map((e) => e.id), ['e1']);
    });

    test('sort leaves examples untouched', () {
      final nodes = [
        leaf('b', 'B').copyWith(examples: [example('e1', 'First')]),
        leaf('a', 'A'),
      ];
      final sorted = CollectionsTreeHelper.sort(nodes);
      expect(sorted.firstWhere((n) => n.id == 'b').examples.map((e) => e.id), [
        'e1',
      ]);
    });
  });

  group('variables', () {
    CollectionNodeEntity folderWithVars(
      String id,
      String name, {
      Map<String, String> variables = const {},
      Set<String> secretKeys = const {},
      List<CollectionNodeEntity> children = const [],
    }) => CollectionNodeEntity(
      id: id,
      name: name,
      variables: variables,
      secretKeys: secretKeys,
      children: children,
    );

    test('setVariablesInTree replaces both maps on the target node', () {
      final tree = [folderWithVars('f1', 'API')];
      final next = CollectionsTreeHelper.setVariablesInTree(
        tree,
        'f1',
        {'base': 'x'},
        {'base'},
      );
      final node = CollectionsTreeHelper.findNode(next, 'f1')!;
      expect(node.variables, {'base': 'x'});
      expect(node.secretKeys, {'base'});
      // input untouched (pure)
      expect(tree.first.variables, isEmpty);
    });

    test('collectVariables merges ancestors, deepest folder wins', () {
      const leaf = CollectionNodeEntity(id: 'L', name: 'req', isFolder: false);
      final inner = folderWithVars(
        'f2',
        'inner',
        variables: {'b': '20', 'c': '3'},
        secretKeys: {'c'},
        children: [leaf],
      );
      final outer = folderWithVars(
        'f1',
        'outer',
        variables: {'a': '1', 'b': '2'},
        secretKeys: {'b'},
        children: [inner],
      );

      final r = CollectionsTreeHelper.collectVariables([outer], 'L');

      expect(r.variables, {'a': '1', 'b': '20', 'c': '3'});
      // b overridden by a non-secret deeper layer -> no longer secret;
      // c secret.
      expect(r.secretKeys, {'c'});
    });

    test('collectVariables returns empty maps for a missing id', () {
      final r = CollectionsTreeHelper.collectVariables(const [], 'nope');
      expect(r.variables, isEmpty);
      expect(r.secretKeys, isEmpty);
    });
  });

  group('ancestorFolderIds', () {
    test('returns empty for a root node', () {
      final nodes = [folder('a', 'A'), leaf('b', 'B')];
      expect(CollectionsTreeHelper.ancestorFolderIds(nodes, 'a'), isEmpty);
      expect(CollectionsTreeHelper.ancestorFolderIds(nodes, 'b'), isEmpty);
    });

    test('returns empty for an unknown id', () {
      final nodes = [
        folder('a', 'A', children: [leaf('b', 'B')]),
      ];
      expect(CollectionsTreeHelper.ancestorFolderIds(nodes, 'zzz'), isEmpty);
    });

    test('returns ordered ancestor ids (root first) for a nested leaf', () {
      final nodes = [
        folder(
          'root',
          'Root',
          children: [
            folder('mid', 'Mid', children: [leaf('deep', 'Deep')]),
          ],
        ),
      ];
      expect(CollectionsTreeHelper.ancestorFolderIds(nodes, 'deep'), [
        'root',
        'mid',
      ]);
    });

    test('excludes the target node itself', () {
      final nodes = [
        folder('root', 'Root', children: [leaf('child', 'Child')]),
      ];
      final ids = CollectionsTreeHelper.ancestorFolderIds(nodes, 'child');
      expect(ids, ['root']);
      expect(ids, isNot(contains('child')));
    });
  });

  group('parentIdOf', () {
    test('returns null for a root-level node (folder or leaf)', () {
      final nodes = [folder('a', 'A'), leaf('b', 'B')];
      expect(CollectionsTreeHelper.parentIdOf(nodes, 'a'), isNull);
      expect(CollectionsTreeHelper.parentIdOf(nodes, 'b'), isNull);
    });

    test('returns null for an unknown id', () {
      final nodes = [
        folder('a', 'A', children: [leaf('b', 'B')]),
      ];
      expect(CollectionsTreeHelper.parentIdOf(nodes, 'zzz'), isNull);
    });

    test('returns the containing folder id for a leaf inside a folder', () {
      final nodes = [
        folder('f1', 'Folder1', children: [leaf('r1', 'R1'), leaf('r2', 'R2')]),
      ];
      // Dropping onto r2 (inside Folder1) must resolve to Folder1, not root.
      expect(CollectionsTreeHelper.parentIdOf(nodes, 'r2'), 'f1');
    });

    test('returns the nearest folder id for a deeply nested node', () {
      final nodes = [
        folder(
          'root',
          'Root',
          children: [
            folder('mid', 'Mid', children: [leaf('deep', 'Deep')]),
          ],
        ),
      ];
      expect(CollectionsTreeHelper.parentIdOf(nodes, 'deep'), 'mid');
    });

    test('returns the parent folder id for a nested folder', () {
      final nodes = [
        folder('root', 'Root', children: [folder('child', 'Child')]),
      ];
      expect(CollectionsTreeHelper.parentIdOf(nodes, 'child'), 'root');
    });
  });

  group('overlayLocalOnly', () {
    test('restores masked secret values from the in-memory tree', () {
      // Disk: the mirror masked the secret 'token' to ''.
      final onDisk = [
        const CollectionNodeEntity(
          id: 'f1',
          name: 'API',
          variables: {'base': 'https://api.dev', 'token': ''},
          secretKeys: {'token'},
        ),
      ];
      final inMemory = [
        const CollectionNodeEntity(
          id: 'f1',
          name: 'API',
          variables: {'base': 'https://api.dev', 'token': 'sk-123'},
          secretKeys: {'token'},
        ),
      ];

      final merged = CollectionsTreeHelper.overlayLocalOnly(onDisk, inMemory);
      expect(CollectionsTreeHelper.findNode(merged, 'f1')!.variables, {
        'base': 'https://api.dev',
        'token': 'sk-123',
      }, reason: 'a branch switch/pull/reload must not blank secret values');
    });

    test('a non-empty disk value wins over the local secret', () {
      final onDisk = [
        const CollectionNodeEntity(
          id: 'f1',
          name: 'API',
          variables: {'token': 'upstream'},
          secretKeys: {'token'},
        ),
      ];
      final inMemory = [
        const CollectionNodeEntity(
          id: 'f1',
          name: 'API',
          variables: {'token': 'local'},
          secretKeys: {'token'},
        ),
      ];
      final merged = CollectionsTreeHelper.overlayLocalOnly(onDisk, inMemory);
      expect(
        CollectionsTreeHelper.findNode(merged, 'f1')!.variables['token'],
        'upstream',
      );
    });

    test('carries saved examples over to the reloaded leaf, by id', () {
      final example = SavedExampleEntity(
        id: 'ex1',
        name: '200 OK',
        capturedAt: DateTime.fromMillisecondsSinceEpoch(1),
        config: const HttpRequestConfigEntity(id: 'c1'),
      );
      final onDisk = [
        folder('f1', 'Folder', children: [leaf('r1', 'R1')]),
      ];
      final inMemory = [
        folder(
          'f1',
          'Folder',
          children: [
            leaf('r1', 'R1').copyWith(examples: [example]),
          ],
        ),
      ];

      final merged = CollectionsTreeHelper.overlayLocalOnly(onDisk, inMemory);
      expect(CollectionsTreeHelper.findNode(merged, 'r1')!.examples, [
        example,
      ], reason: 'examples are app-only and must survive a disk reload');
    });

    test('nodes new on disk pass through untouched', () {
      final onDisk = [leaf('new1', 'New')];
      final merged = CollectionsTreeHelper.overlayLocalOnly(onDisk, [
        leaf('old1', 'Old'),
      ]);
      expect(merged, onDisk);
    });
  });

  group('harvestLocalOnly / reapplyLocalOnly (M6 session store)', () {
    SavedExampleEntity example(String id) => SavedExampleEntity(
      id: id,
      name: 'Example $id',
      capturedAt: DateTime.fromMillisecondsSinceEpoch(1),
      config: HttpRequestConfigEntity(id: 'cfg-$id'),
    );

    test('harvest captures leaf examples and folder secret values, by id', () {
      final forest = [
        folder(
          'f1',
          'API',
          children: [
            leaf('r1', 'R1').copyWith(examples: [example('ex1')]),
          ],
        ).copyWith(
          variables: {'base': 'https://api.dev', 'token': 'sk-123'},
          secretKeys: {'token'},
        ),
      ];

      final store = CollectionsTreeHelper.harvestLocalOnly(forest);

      expect(store.keys, unorderedEquals(['f1', 'r1']));
      expect(store['r1']!.examples.single.id, 'ex1');
      expect(store['r1']!.secretValues, isEmpty);
      expect(store['f1']!.secretValues, {
        'token': 'sk-123',
      }, reason: 'only SECRET values are app-only; base is mirrored to disk');
      expect(store['f1']!.examples, isEmpty);
    });

    test('harvest omits nodes with nothing app-only (compact store)', () {
      final forest = [
        folder('f1', 'Plain', children: [leaf('r1', 'R1')]).copyWith(
          // Secret key whose value is already empty: nothing worth keeping.
          variables: {'token': ''},
          secretKeys: {'token'},
        ),
      ];
      expect(CollectionsTreeHelper.harvestLocalOnly(forest), isEmpty);
    });

    test('reapply fills an empty leaf examples list from the store', () {
      final store = {
        'r1': (
          examples: [example('ex1')],
          secretValues: const <String, String>{},
        ),
      };
      final forest = [
        folder('f1', 'API', children: [leaf('r1', 'R1')]),
      ];

      final merged = CollectionsTreeHelper.reapplyLocalOnly(forest, store);

      expect(
        CollectionsTreeHelper.findNode(merged, 'r1')!.examples.single.id,
        'ex1',
        reason: "a branch round trip must restore R's saved examples",
      );
    });

    test('reapply never stomps examples already present (belt wins)', () {
      final store = {
        'r1': (
          examples: [example('stale')],
          secretValues: const <String, String>{},
        ),
      };
      final forest = [
        leaf('r1', 'R1').copyWith(examples: [example('fresh')]),
      ];

      final merged = CollectionsTreeHelper.reapplyLocalOnly(forest, store);

      expect(
        merged.single.examples.single.id,
        'fresh',
        reason:
            "the caller's overlayLocalOnly ran against the live forest and "
            'is fresher than any harvest — the store only fills gaps',
      );
    });

    test('reapply fills masked secret values; non-empty disk values win', () {
      final store = {
        'f1': (
          examples: const <SavedExampleEntity>[],
          secretValues: {'token': 'sk-123', 'other': 'sk-999'},
        ),
      };
      final forest = [
        folder('f1', 'API').copyWith(
          variables: {'token': '', 'other': 'upstream'},
          secretKeys: {'token', 'other'},
        ),
      ];

      final merged = CollectionsTreeHelper.reapplyLocalOnly(forest, store);

      expect(CollectionsTreeHelper.findNode(merged, 'f1')!.variables, {
        'token': 'sk-123',
        'other': 'upstream',
      });
    });

    test("reapply respects the incoming node's secretKeys set", () {
      final store = {
        'f1': (
          examples: const <SavedExampleEntity>[],
          secretValues: {'token': 'sk-123'},
        ),
      };
      final forest = [
        // Upstream un-flagged 'token' as secret — its empty value is now a
        // deliberate plain value, not a mask to fill.
        folder('f1', 'API').copyWith(variables: {'token': ''}),
      ];

      final merged = CollectionsTreeHelper.reapplyLocalOnly(forest, store);

      expect(
        CollectionsTreeHelper.findNode(merged, 'f1')!.variables['token'],
        '',
      );
    });

    test('reapply with an empty store is an identity pass', () {
      final forest = [
        folder('f1', 'API', children: [leaf('r1', 'R1')]),
      ];
      expect(
        CollectionsTreeHelper.reapplyLocalOnly(forest, const {}),
        same(forest),
      );
    });

    test('round trip: harvest then reapply restores nested app-only data', () {
      final before = [
        folder(
          'f1',
          'API',
          children: [
            folder(
              'f2',
              'Inner',
              children: [
                leaf('r1', 'R1').copyWith(examples: [example('ex1')]),
              ],
            ).copyWith(variables: {'key': 'v'}, secretKeys: {'key'}),
          ],
        ),
      ];
      // The same tree as read back from the git mirror: examples stripped,
      // secrets masked.
      final onDisk = [
        folder(
          'f1',
          'API',
          children: [
            folder(
              'f2',
              'Inner',
              children: [leaf('r1', 'R1')],
            ).copyWith(variables: {'key': ''}, secretKeys: {'key'}),
          ],
        ),
      ];

      final store = CollectionsTreeHelper.harvestLocalOnly(before);
      final merged = CollectionsTreeHelper.reapplyLocalOnly(onDisk, store);

      expect(merged, before);
    });
  });

  group('insertIntoTree / insertExampleInNode / siblingIndexOf (A1 undo)', () {
    CollectionNodeEntity leaf(String id, String name) => CollectionNodeEntity(
      id: id,
      name: name,
      isFolder: false,
      config: HttpRequestConfigEntity(id: id),
    );

    test('insertIntoTree inserts at index under the parent', () {
      final tree = [
        CollectionNodeEntity(
          id: 'f1',
          name: 'Auth',
          children: [leaf('a', 'A'), leaf('c', 'C')],
        ),
      ];
      final next = CollectionsTreeHelper.insertIntoTree(
        tree,
        'f1',
        leaf('b', 'B'),
        1,
      );
      expect(next.single.children.map((n) => n.id).toList(), ['a', 'b', 'c']);
      // Pure: input untouched.
      expect(tree.single.children, hasLength(2));
    });

    test('insertIntoTree with null parentId inserts at the root level', () {
      final tree = [leaf('a', 'A'), leaf('c', 'C')];
      final next = CollectionsTreeHelper.insertIntoTree(
        tree,
        null,
        leaf('b', 'B'),
        1,
      );
      expect(next.map((n) => n.id).toList(), ['a', 'b', 'c']);
    });

    test('insertIntoTree clamps an out-of-range index', () {
      final tree = [
        CollectionNodeEntity(
          id: 'f1',
          name: 'Auth',
          children: [leaf('a', 'A')],
        ),
      ];
      final next = CollectionsTreeHelper.insertIntoTree(
        tree,
        'f1',
        leaf('z', 'Z'),
        99,
      );
      expect(next.single.children.map((n) => n.id).toList(), ['a', 'z']);
    });

    test('insertIntoTree is a no-op walk on a missing parentId', () {
      final tree = [leaf('a', 'A')];
      final next = CollectionsTreeHelper.insertIntoTree(
        tree,
        'ghost',
        leaf('b', 'B'),
        0,
      );
      expect(next.map((n) => n.id).toList(), ['a']);
    });

    test('insertExampleInNode inserts at index and clamps', () {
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
      final tree = [
        CollectionNodeEntity(
          id: 'r1',
          name: 'Req',
          isFolder: false,
          config: const HttpRequestConfigEntity(id: 'r1'),
          examples: [ex2],
        ),
      ];
      final next = CollectionsTreeHelper.insertExampleInNode(
        tree,
        'r1',
        ex1,
        0,
      );
      expect(next.single.examples.map((e) => e.id).toList(), ['e1', 'e2']);

      final clamped = CollectionsTreeHelper.insertExampleInNode(
        tree,
        'r1',
        ex1,
        42,
      );
      expect(clamped.single.examples.map((e) => e.id).toList(), ['e2', 'e1']);

      // Missing node id → no-op.
      final noop = CollectionsTreeHelper.insertExampleInNode(
        tree,
        'ghost',
        ex1,
        0,
      );
      expect(noop.single.examples.map((e) => e.id).toList(), ['e2']);
    });

    test(
      'siblingIndexOf returns position among siblings (root and nested)',
      () {
        final tree = [
          CollectionNodeEntity(
            id: 'f1',
            name: 'Auth',
            children: [leaf('a', 'A'), leaf('b', 'B')],
          ),
          leaf('r', 'Root leaf'),
        ];
        expect(CollectionsTreeHelper.siblingIndexOf(tree, 'b'), 1);
        expect(CollectionsTreeHelper.siblingIndexOf(tree, 'r'), 1);
        expect(CollectionsTreeHelper.siblingIndexOf(tree, 'f1'), 0);
        expect(CollectionsTreeHelper.siblingIndexOf(tree, 'ghost'), -1);
      },
    );
  });
}
