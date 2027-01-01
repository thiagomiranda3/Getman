// Exercise both FIFO owners, including commands accepted before the previous
// snapshot was acknowledged. Add --dart-define=GETMAN_MEASURE_QUEUE=true on
// the VM for a synthetic transfer comparison with a real storage isolate.
import 'dart:io' show Directory;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrintSynchronously, kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/storage/background_repositories.dart';
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/tabs/data/repositories/request_journal_impl.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';

void main() {
  String? path;
  late StorageConnection worker;
  late BackgroundCollectionsRepository repo;

  Future<void> open() async {
    worker = await openStorageConnection(path);
    repo = BackgroundCollectionsRepository(worker);
  }

  setUp(() async {
    if (!kIsWeb) {
      final dir = await Directory.systemTemp.createTemp(
        'getman_collection_queue',
      );
      addTearDown(() => dir.delete(recursive: true));
      path = '${dir.path}/settings.hive';
    }
    await open();
    addTearDown(() => worker.close());
  });

  const a = CollectionNodeEntity(id: 'a', name: 'A');
  const b = CollectionNodeEntity(id: 'b', name: 'B');
  const c = CollectionNodeEntity(id: 'c', name: 'C');
  const config = HttpRequestConfigEntity(
    id: 'example',
    url: 'https://example.invalid',
  );
  const folder = CollectionNodeEntity(
    id: 'folder',
    name: 'Folder',
    children: [
      CollectionNodeEntity(
        id: 'request',
        name: 'Test',
        isFolder: false,
        config: config,
      ),
    ],
  );

  test('duplicate root ids keep the last keyed record even on undo', () async {
    await repo.saveCollections(const [a, b]);
    await repo.saveCollections([a.copyWith(name: 'Changed'), a, b]);
    await worker.close();
    await open();
    expect(await repo.getCollections(), [a, b]);
  });

  test(
    'applying a backup invalidates the previous tree before queued saves',
    () async {
      await repo.saveCollections(const [a, c]);
      final backup = await worker.invoke<Uint8List>(
        StorageOperation.backupExport,
        const SettingsEntity(),
      );
      await repo.saveCollections(const [b, c]);
      final restored = worker.invoke<SettingsEntity>(
        StorageOperation.backupApply,
        backup,
      );
      final save = repo.saveCollections(const [b, c]);
      await restored;
      await save;
      expect(await repo.getCollections(), [b, c]);
    },
  );

  test(
    'queued saves, reads, checkpoint and deletion keep FIFO order',
    () async {
      await repo.saveCollections(const [a, b, folder]);
      final first = await repo.getCollections();
      final edited = config.copyWith(url: 'https://changed.invalid');
      final next = CollectionsTreeHelper.sort(
        CollectionsTreeHelper.updateConfigInTree(first, 'request', edited),
      );
      final save = repo.saveCollections(next);
      final byOtherProxy = BackgroundCollectionsRepository(worker);
      final read = byOtherProxy.getCollections();
      final journal = BackgroundRequestJournal(worker);
      final checkpoint = journal.checkpoint(edited);
      final tab = HttpRequestTabEntity(tabId: 'tab', config: edited);
      final put = BackgroundTabsPersistence(worker).putTab(tab);
      final remove = repo.saveCollections([first.first, c]);
      final flush = worker.flush();
      final close = worker.close();
      await save;
      expect((await read).last.children.single.config, edited);
      await Future.wait([checkpoint, put, remove, flush]);
      await close;
      await open();
      expect(await repo.getCollections(), [a, c]);
      expect(
        (await BackgroundRequestJournal(worker).revisions(edited.id))
            .single
            .config,
        edited,
      );
      expect((await BackgroundTabsPersistence(worker).getTabs()).single, tab);
    },
  );

  test('a failed save cannot acknowledge a pending deletion', () async {
    await repo.saveCollections(const [a, b]);
    final tooLong = CollectionNodeEntity(id: 'x' * 300, name: 'Bad key');
    await expectLater(
      repo.saveCollections([a, tooLong]),
      throwsA(isA<PersistenceFailure>()),
    );
    await repo.saveCollections(const [b, c]);
    await worker.close();
    await open();
    expect(await repo.getCollections(), [b, c]);
  });

  if (!kIsWeb && const bool.fromEnvironment('GETMAN_MEASURE_QUEUE')) {
    for (final (roots, width) in [(8, 16), (128, 32), (1, 4096)]) {
      test('measure queue for $roots roots of $width requests', () async {
        await _measure(worker, roots, width);
      });
    }
  }
}

List<CollectionNodeEntity> _forest(int roots, int width) => [
  for (var i = 0; i < roots; i++)
    CollectionNodeEntity(
      id: 'folder-$i',
      name: 'Folder $i',
      children: [
        for (var j = 0; j < width; j++)
          CollectionNodeEntity(
            id: 'node-$i-$j',
            name: 'Request $j',
            isFolder: false,
            config: HttpRequestConfigEntity(
              id: 'request-$i-$j',
              url: 'https://example.invalid/$i/$j',
              headers: {
                'Accept': 'application/json',
                'X-Number': '$j',
                'X-Source': 'example $i',
                'X-Trace': '$i-$j',
              },
              body: '{"first":$i,"second":$j}',
            ),
          ),
      ],
    ),
];

// Allocate fresh roots for the control, leaving all request data identical
// in shape. Prepare them outside the timer; alternate order after warmup.
// Debug/JIT scheduling samples, not rendered frame times or test thresholds.
Future<void> _measure(StorageConnection worker, int roots, int width) async {
  final repo = BackgroundCollectionsRepository(worker);
  final tabs = BackgroundTabsPersistence(worker);
  final journal = BackgroundRequestJournal(worker);
  await repo.saveCollections(_forest(roots, width));
  var tree = await repo.getCollections();
  final leaf = tree.last.children.last;
  final tab = HttpRequestTabEntity(tabId: 'tab-0', config: leaf.config!);
  await tabs.saveTabs([
    for (var i = 0; i < 384; i++)
      HttpRequestTabEntity(
        tabId: 'tab-$i',
        config: tab.config.withId('tab-conf-$i'),
      ),
  ]);
  final samples = {
    for (final full in [true, false])
      full: {
        for (final key in ['enqueue', 'tab', 'all']) key: <int>[],
      },
  };
  var pending = 0;
  var peak = 0;
  Future<void> track(Future<void> operation) {
    pending++;
    if (pending > peak) peak = pending;
    return operation.whenComplete(() {
      pending--;
    });
  }

  for (var i = -2; i < 7; i++) {
    for (final full in [i.isEven, i.isOdd]) {
      final next = tab.config.copyWith(
        body: '{"sample":$i,"path":${full ? 1 : 0}}',
      );
      final changed = CollectionsTreeHelper.updateConfigInTree(
        tree,
        leaf.id,
        next,
      );
      tree = CollectionsTreeHelper.sort(
        full ? [for (final root in changed) root.copyWith()] : changed,
      );
      final watch = Stopwatch()..start();
      final save = track(repo.saveCollections(tree));
      final queued = watch.elapsedMicroseconds;
      final put = track(tabs.putTab(tab.copyWith(config: next)));
      final tabTime = watch.elapsedMicroseconds - queued;
      final checkpoint = track(journal.checkpoint(next));
      final flush = track(worker.flush());
      await Future.wait([save, put, checkpoint, flush]);
      final elapsed = watch.elapsedMicroseconds;
      if (i >= 0) {
        final times = samples[full]!;
        times['enqueue']!.add(queued);
        times['tab']!.add(tabTime);
        times['all']!.add(elapsed);
      }
    }
  }
  expect(pending, 0);
  final last = tree.last.children.last.config;
  expect((await repo.getCollections()).last.children.last.config, last);
  expect((await journal.revisions(tab.config.id)).first.config, last);
  for (final entry in samples.entries) {
    final medians = entry.value.map(
      (key, times) => MapEntry(key, (times..sort())[times.length ~/ 2]),
    );
    debugPrintSynchronously(
      'Q194 ${roots}x$width full=${entry.key} peak=$peak mediansUs=$medians',
    );
  }
}
