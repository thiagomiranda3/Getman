import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/datasources/workspace_data_source_factory.dart';
import 'package:getman/features/collections/data/models/collection_node_model.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/domain/logic/semantic_diff.dart';
import 'package:getman/features/collections/domain/logic/three_way_merge.dart';
import 'package:getman/features/collections/domain/logic/workspace_search.dart';

void main() {
  late Directory tmp;
  late WorkspaceCollectionsDataSource ds;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('getman_ws_test');
    ds = createWorkspaceDataSource();
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  for (final (name, bytes) in [
    ('synthetic-name.req.json', 'invalid synthetic-detail'.codeUnits),
    ('non-utf8.req.json', [0xff]),
    ('array.req.json', '[]'.codeUnits),
    ('shape.req.json', '{"request":{"url":25}}'.codeUnits),
    ('.getman/workspace.json', '{"rootOrder":[5]}'.codeUnits),
    ('folder/.folder.json', '{"childOrder":[5]}'.codeUnits),
  ]) {
    test('invalid workspace data has a safe format error for $name', () async {
      final file = File('${tmp.path}/$name')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      final invalid = throwsA(
        isA<FormatException>()
            .having((e) => e.source, 'source', isNull)
            .having(
              (e) => e.toString(),
              'message',
              isNot(contains('synthetic')),
            ),
      );
      await expectLater(ds.read(tmp.path), invalid);
      await expectLater(ds.inspect(tmp.path), invalid);
      expect(file.readAsBytesSync(), bytes);
    });
  }

  test('reviewing a new folder leaves every file untouched', () async {
    final other = File('${tmp.path}/other.txt')..writeAsStringSync('outside');
    final review = await ds.inspect(tmp.path);
    expect(review.forest, isEmpty);
    expect(review.revision, isNotEmpty);
    expect(review.revision, isNot(contains(tmp.path)));
    expect(tmp.listSync().map((f) => f.path), [other.path]);
    expect(other.readAsStringSync(), 'outside');
    other.writeAsStringSync('different');
    expect((await ds.inspect(tmp.path)).revision, review.revision);
    await expectLater(
      ds.inspect('${tmp.path}/missing'),
      throwsA(isA<FileSystemException>()),
    );
  });

  test(
    'a folder alias pointing to a new empty target is a new choice',
    () async {
      final a = Directory('${tmp.path}/a')..createSync();
      final b = Directory('${tmp.path}/b')..createSync();
      final link = Link('${tmp.path}/chosen')..createSync(a.path);
      final first = await ds.inspect(link.path);
      link
        ..deleteSync()
        ..createSync(b.path);
      expect((await ds.inspect(link.path)).revision, isNot(first.revision));
    },
    skip: Platform.isWindows,
  );

  test(
    'review identifies changed requests, paths, folders and manifest',
    () async {
      const child = CollectionNodeEntity(
        id: 'r',
        name: 'Request',
        isFolder: false,
        config: HttpRequestConfigEntity(id: 'c', body: 'value'),
      );
      const folder = CollectionNodeEntity(
        id: 'f',
        name: 'Folder',
        children: [child],
      );
      final blank = await ds.inspect(tmp.path);
      await ds.write(tmp.path, [folder]);
      final files = tmp.listSync(recursive: true).whereType<File>().toList();
      final request = files.singleWhere((e) => e.path.endsWith('.req.json'));
      final initial = await ds.inspect(tmp.path);
      expect(initial.revision, isNot(blank.revision));
      expect(initial.forest, await ds.read(tmp.path));
      expect(initial.revision, isNot(contains('value')));
      for (final file in files) {
        final contents = file.readAsStringSync();
        file.writeAsStringSync('$contents ');
        expect((await ds.inspect(tmp.path)).revision, isNot(initial.revision));
        file.writeAsStringSync(contents);
      }
      expect((await ds.inspect(tmp.path)).revision, initial.revision);
      final copy = request.copySync('${request.parent.path}/second.req.json');
      final copied = await ds.inspect(tmp.path);
      expect(copied.forest.single.children, hasLength(2));
      // The reader repairs duplicate IDs in memory on each read. Re-review
      // must still succeed until the actual files change.
      expect((await ds.inspect(tmp.path)).revision, copied.revision);
      copy.renameSync('${request.parent.path}/moved.req.json');
      expect((await ds.inspect(tmp.path)).revision, isNot(copied.revision));
      request.writeAsStringSync('invalid');
      await expectLater(ds.inspect(tmp.path), throwsA(isA<FormatException>()));
      expect(request.readAsStringSync(), 'invalid');
    },
  );

  test(
    'shared tags travel to another checkout and retain each origin',
    () async {
      const leaf = CollectionNodeEntity(
        id: 'r',
        name: 'Request',
        isFolder: false,
        config: HttpRequestConfigEntity(id: 'c'),
      );
      const root = CollectionNodeEntity(
        id: 'f',
        name: 'Root',
        children: [
          CollectionNodeEntity(id: 'n', name: 'Nested', children: [leaf]),
        ],
      );
      final library = const CollectionLibrary().tag('f', ['profile only']);
      await ds.write(tmp.path, [root]);
      String disk() => tmp
          .listSync(recursive: true)
          .whereType<File>()
          .map((f) => f.readAsStringSync())
          .join();
      expect(disk(), isNot(contains('sharedTags')));
      final folders = CollectionsTreeHelper.setSharedTags(
        [root],
        'f',
        {' Team ', 'both'},
      );
      final forest = CollectionsTreeHelper.setSharedTags(folders, 'r', {
        'both',
      });
      expect(
        CollectionNode.fromEntity(forest.single).toEntity(),
        forest.single,
      );
      await ds.write(tmp.path, forest);
      expect(disk(), isNot(contains('profile only')));
      final fresh = await createWorkspaceDataSource().read(tmp.path);
      List<SearchHit> find(
        List<CollectionNodeEntity> roots,
        String text, [
        Map<String, Set<String>> tags = const {},
      ]) => searchWorkspace((
        roots: roots,
        text: text,
        tags: tags,
        tabs: const [],
        history: const [],
        savedOnly: true,
      ));
      expect(find(fresh, 'tag:team').single.id, 'r');
      expect(find(fresh, 'tag:"profile only"'), isEmpty);
      final both = find(fresh, 'tag:both', library.tags).single;
      expect(both.origins.where((t) => t.tag == 'both').map((t) => t.id), [
        'f',
        'r',
      ]);
      expect(both.origins.where((t) => !t.shared).single.tag, 'profile only');
      final removed = CollectionsTreeHelper.setSharedTags(fresh, 'f', {});
      expect(find(removed, 'tag:team'), isEmpty);
      expect(find(removed, 'tag:both').single.origins.single.id, 'r');
      expect(
        RequestNodeDiff.diff(
          leaf,
          leaf.copyWith(sharedTags: const {'a'}),
        ).changes.single.field,
        'sharedTags',
      );
      final merged = ThreeWayMerge.mergeRequest(
        leaf.copyWith(sharedTags: const {'old'}),
        leaf.copyWith(sharedTags: const {'old', 'remote'}),
        leaf.copyWith(sharedTags: const {'local'}),
      );
      expect(merged.merged.sharedTags, {'remote', 'local'});
    },
  );

  test(
    'write then read round-trips a nested tree and drops response fields',
    () async {
      final forest = [
        const CollectionNodeEntity(
          id: 'f1',
          name: 'Auth',
          children: [
            CollectionNodeEntity(
              id: 'r1',
              name: 'Login',
              isFolder: false,
              config: HttpRequestConfigEntity(
                id: 'c1',
                method: 'POST',
                url: 'https://api.dev/login',
                responseBody: 'SECRET',
                statusCode: 200,
              ),
            ),
          ],
        ),
        const CollectionNodeEntity(
          id: 'r2',
          name: 'Ping',
          isFolder: false,
          config: HttpRequestConfigEntity(
            id: 'c2',
            url: 'https://api.dev/ping',
          ),
        ),
      ];

      await ds.write(tmp.path, forest);

      // Response fields never reach disk.
      final loginFile = File('${tmp.path}/auth/login.req.json');
      expect(loginFile.existsSync(), isTrue);
      expect(loginFile.readAsStringSync(), isNot(contains('SECRET')));

      final back = await ds.read(tmp.path);
      expect(back, hasLength(2));
      final auth = back.firstWhere((n) => n.name == 'Auth');
      expect(auth.isFolder, isTrue);
      expect(auth.children.single.name, 'Login');
      expect(auth.children.single.config!.method, 'POST');
      expect(auth.children.single.config!.responseBody, isNull);
      final ping = back.firstWhere((n) => n.name == 'Ping');
      expect(ping.config!.url, 'https://api.dev/ping');
    },
  );

  group('independent workspace boundaries', () {
    const old = CollectionNodeEntity(
      id: 'first',
      name: 'Existing',
      isFolder: false,
      config: HttpRequestConfigEntity(id: 'existing'),
    );
    const fresh = CollectionNodeEntity(
      id: 'second',
      name: 'Another',
      isFolder: false,
      config: HttpRequestConfigEntity(id: 'another'),
    );
    const api = CollectionNodeEntity(id: 'api', name: 'API', children: [fresh]);

    Map<String, List<int>> snapshot() => {
      for (final file in tmp.listSync(recursive: true).whereType<File>())
        file.path.substring(tmp.path.length): file.readAsBytesSync(),
    };

    test('a first export cannot take over a child workspace', () async {
      final child = '${tmp.path}/api';
      await ds.write(child, [old]);
      final before = snapshot();
      expect(await ds.read(tmp.path), isEmpty);
      Object? failure;
      try {
        await ds.write(tmp.path, [fresh, api]);
      } on Object catch (error) {
        failure = error;
      }
      expect(snapshot(), before);
      expect(failure, isA<WorkspaceOverlap>());
      expect(await ds.read(child), [old]);
    });

    test(
      'check the full destination before connecting or replacing a sibling',
      () async {
        final child = '${tmp.path}/team/api';
        await ds.write(child, [old]);
        final before = snapshot();
        const tree = [
          fresh,
          CollectionNodeEntity(id: 'team', name: 'Team', children: [api]),
        ];
        await expectLater(
          ds.checkExport(tmp.path, tree),
          throwsA(isA<WorkspaceOverlap>()),
        );
        await expectLater(
          ds.write(tmp.path, tree),
          throwsA(isA<WorkspaceOverlap>()),
        );
        expect(snapshot(), before);
      },
    );

    test(
      'a later write rechecks the destination after a safe preview',
      () async {
        await ds.write(tmp.path, [old]);
        await ds.checkExport(tmp.path, [fresh, api]);
        await ds.write('${tmp.path}/api', [old]);
        final before = snapshot();
        await expectLater(
          ds.write(tmp.path, [fresh, api]),
          throwsA(isA<WorkspaceOverlap>()),
        );
        expect(snapshot(), before);
      },
    );

    test('another workspace with a different name stays independent', () async {
      final child = '${tmp.path}/other';
      await ds.write(child, [old]);
      final before = snapshot();
      await ds.checkExport(tmp.path, [api]);
      await ds.write(tmp.path, [api]);
      expect(await ds.read(tmp.path), [api]);
      await ds.write(tmp.path, []);
      expect(await ds.read(child), [old]);
      final after = snapshot();
      for (final entry in before.entries) {
        expect(after[entry.key], entry.value);
      }
    });

    test(
      'cleanup leaves a nested workspace with a leftover folder marker alone',
      () async {
        final child = '${tmp.path}/team/api';
        await ds.write(tmp.path, const [
          CollectionNodeEntity(id: 'team', name: 'Team', children: [api]),
        ]);
        // A second workspace was initialized over an existing Getman folder
        // by an older build. The marker is no longer proof of ownership.
        final other = '${tmp.path}/independent';
        await ds.write(other, [old]);
        for (final entry in Directory(other).listSync()) {
          final name = entry.path.split(Platform.pathSeparator).last;
          await entry.rename('$child/$name');
        }
        final before = snapshot();
        await expectLater(
          ds.write(tmp.path, [fresh]),
          throwsA(isA<WorkspaceOverlap>()),
        );
        expect(snapshot(), before);
      },
    );

    test('a directory alias cannot silently become an owned folder', () async {
      final other = '${tmp.path}/independent';
      await ds.write(other, [old]);
      await Link('${tmp.path}/api').create(other);
      final before = snapshot();
      await expectLater(
        ds.write(tmp.path, [api]),
        throwsA(isA<WorkspaceOverlap>()),
      );
      expect(snapshot(), before);
    }, skip: Platform.isWindows);

    test(
      'do not claim request files from a directory missing both markers',
      () async {
        Directory('${tmp.path}/api').createSync();
        File('${tmp.path}/api/old.req.json').writeAsStringSync('untracked');
        final before = snapshot();
        await expectLater(
          ds.write(tmp.path, [api]),
          throwsA(isA<WorkspaceOverlap>()),
        );
        expect(snapshot(), before);
      },
    );
  });

  test('reconcile deletes orphaned request files on the next write', () async {
    await ds.write(tmp.path, const [
      CollectionNodeEntity(
        id: 'r1',
        name: 'Keep',
        isFolder: false,
        config: HttpRequestConfigEntity(id: 'c1'),
      ),
      CollectionNodeEntity(
        id: 'r2',
        name: 'Drop',
        isFolder: false,
        config: HttpRequestConfigEntity(id: 'c2'),
      ),
    ]);
    expect(File('${tmp.path}/drop.req.json').existsSync(), isTrue);

    await ds.write(tmp.path, const [
      CollectionNodeEntity(
        id: 'r1',
        name: 'Keep',
        isFolder: false,
        config: HttpRequestConfigEntity(id: 'c1'),
      ),
    ]);
    expect(File('${tmp.path}/drop.req.json').existsSync(), isFalse);
    expect(File('${tmp.path}/keep.req.json').existsSync(), isTrue);
  });

  test('reading a non-existent workspace root throws (never masquerades as '
      'an empty workspace)', () async {
    // Returning [] for a missing root (unmounted drive, deleted folder) would
    // let a reload-from-disk wipe the whole in-app tree.
    await expectLater(
      ds.read('${tmp.path}/does-not-exist'),
      throwsA(isA<FileSystemException>()),
    );
  });

  group('reconcile matches names case-insensitively', () {
    // On a case-insensitive filesystem (macOS default) a case-mismatched
    // pre-existing entry ABSORBS the write under its old-case name: the
    // rename onto `login.req.json` keeps `Login.req.json`, and creating
    // `payments/` next to `Payments/` is a no-op. A literal-case compare in
    // reconcile then deleted the very entry that received the write. These
    // tests hold on case-sensitive filesystems too: there the old-case
    // entries are genuine siblings, and case-insensitive matching must keep
    // them rather than delete them.
    test('a case-mismatched request file survives the mirror write', () async {
      File('${tmp.path}/Login.req.json').writeAsStringSync(
        '{"id":"old","name":"Login","request":{"id":"old",'
        '"url":"https://old.dev"}}',
      );

      await ds.write(tmp.path, const [
        CollectionNodeEntity(
          id: 'r1',
          name: 'Login',
          isFolder: false,
          config: HttpRequestConfigEntity(id: 'c1', url: 'https://api.dev'),
        ),
      ]);

      // Resolves to the absorbing file on APFS and to the old-case sibling
      // on a case-sensitive filesystem — it must exist either way.
      expect(File('${tmp.path}/Login.req.json').existsSync(), isTrue);
      final back = await ds.read(tmp.path);
      expect(back.map((n) => n.name), contains('Login'));
    });

    test('a case-mismatched folder (and hand-placed extras inside) survives '
        'the mirror write', () async {
      Directory('${tmp.path}/Payments').createSync();
      File(
        '${tmp.path}/Payments/.folder.json',
      ).writeAsStringSync('{"id":"old-f","name":"Payments","childOrder":[]}');
      File('${tmp.path}/Payments/notes.md').writeAsStringSync('hand-placed');

      await ds.write(tmp.path, const [
        CollectionNodeEntity(id: 'f1', name: 'Payments'),
      ]);

      expect(Directory('${tmp.path}/Payments').existsSync(), isTrue);
      expect(File('${tmp.path}/Payments/notes.md').existsSync(), isTrue);
      final back = await ds.read(tmp.path);
      expect(back.map((n) => n.name), contains('Payments'));
    });
  });

  test('a case-mismatched order-manifest entry still positions its node — '
      'not dumped into the appended-at-the-end bucket', () async {
    // Disk holds capitalized names (e.g. a case-only rename landed via git
    // on a case-insensitive filesystem) while the manifest recorded the
    // lower-case slugs the mirror wrote.
    File('${tmp.path}/Zeta.req.json').writeAsStringSync(
      '{"id":"z","name":"Zeta","request":{"id":"z","url":"https://z.dev"}}',
    );
    File('${tmp.path}/alpha.req.json').writeAsStringSync(
      '{"id":"a","name":"alpha","request":{"id":"a","url":"https://a.dev"}}',
    );
    Directory('${tmp.path}/.getman').createSync();
    File('${tmp.path}/.getman/workspace.json')
        .writeAsStringSync('{"version":1,"rootOrder":["zeta","alpha"]}');

    final back = await ds.read(tmp.path);

    // An exact-only lookup missed "zeta" and appended Zeta AFTER alpha,
    // silently reordering the tree on every such read.
    expect(back.map((n) => n.name).toList(), ['Zeta', 'alpha']);
  });

  test('a folder dir and a request file sharing one slug both survive a read '
      '(clean git merge shape)', () async {
    Directory('${tmp.path}/foo').createSync();
    File('${tmp.path}/foo/.folder.json')
        .writeAsStringSync('{"id":"d1","name":"Shared","childOrder":[]}');
    File('${tmp.path}/foo.req.json').writeAsStringSync(
      '{"id":"r1","name":"Foo Req","request":{"id":"c1", '
      '"url":"https://api.dev/foo"}}',
    );
    Directory('${tmp.path}/.getman').createSync();
    File('${tmp.path}/.getman/workspace.json')
        .writeAsStringSync('{"version":1,"rootOrder":["foo"]}');

    final back = await ds.read(tmp.path);

    expect(back, hasLength(2));
    expect(back.where((n) => n.isFolder).single.name, 'Shared');
    expect(back.where((n) => !n.isFolder).single.name, 'Foo Req');
  });

  test('duplicate node ids across files are re-minted on read (node id and '
      'config id), files left untouched', () async {
    // Hand-copied file (`cp login.req.json signup.req.json`) duplicates ids
    // verbatim — id-keyed mutations would hit both, deletes remove both.
    const json =
        '{"id":"dup","name":"Copied","request":{"id":"cdup",'
        '"url":"https://api.dev"}}';
    File('${tmp.path}/login.req.json').writeAsStringSync(json);
    File('${tmp.path}/signup.req.json').writeAsStringSync(json);

    final back = await ds.read(tmp.path);

    expect(back, hasLength(2));
    expect(back[0].id, isNotEmpty);
    expect(back[1].id, isNotEmpty);
    expect(back[0].id, isNot(back[1].id));
    expect(back[0].config!.id, isNot(back[1].config!.id));
    // The files stay as-is — the next mirror rewrites them with the new id.
    expect(
      File('${tmp.path}/login.req.json').readAsStringSync(),
      contains('"dup"'),
    );
    expect(
      File('${tmp.path}/signup.req.json').readAsStringSync(),
      contains('"dup"'),
    );
  });

  test('an empty node id is re-minted on read', () async {
    File('${tmp.path}/blank.req.json').writeAsStringSync(
      '{"id":"","name":"Blank","request":{"id":"",'
      '"url":"https://api.dev"}}',
    );

    final back = await ds.read(tmp.path);

    expect(back.single.id, isNotEmpty);
  });

  test('reconciling an orphaned folder keeps foreign files and the directory '
      'holding them', () async {
    await ds.write(tmp.path, const [
      CollectionNodeEntity(
        id: 'f1',
        name: 'Temp',
        children: [
          CollectionNodeEntity(
            id: 'r1',
            name: 'Ping',
            isFolder: false,
            config: HttpRequestConfigEntity(id: 'c1'),
          ),
          CollectionNodeEntity(id: 'f2', name: 'Inner'),
        ],
      ),
    ]);
    File('${tmp.path}/temp/notes.md').writeAsStringSync('hand-placed');

    await ds.write(tmp.path, const []);

    // Getman-owned entries are gone…
    expect(File('${tmp.path}/temp/.folder.json').existsSync(), isFalse);
    expect(File('${tmp.path}/temp/ping.req.json').existsSync(), isFalse);
    expect(Directory('${tmp.path}/temp/inner').existsSync(), isFalse);
    // …but the foreign file and the directory holding it survive.
    expect(File('${tmp.path}/temp/notes.md').existsSync(), isTrue);
    expect(Directory('${tmp.path}/temp').existsSync(), isTrue);
  });

  test('reconciling an orphaned folder with only getman content removes it '
      'entirely', () async {
    await ds.write(tmp.path, const [
      CollectionNodeEntity(
        id: 'f1',
        name: 'Gone',
        children: [
          CollectionNodeEntity(
            id: 'r1',
            name: 'Ping',
            isFolder: false,
            config: HttpRequestConfigEntity(id: 'c1'),
          ),
        ],
      ),
    ]);

    await ds.write(tmp.path, const []);

    expect(Directory('${tmp.path}/gone').existsSync(), isFalse);
  });
}
