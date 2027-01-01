// Real native worker regressions: existing Hive bytes, subscription ordering,
// shutdown durability, legacy migrations and failures without poisoned queues.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/network_cookie.dart';
import 'package:getman/core/storage/background_repositories.dart';
import 'package:getman/core/storage/hive_adapters.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/core/utils/postman/postman_environment_mapper.dart';
import 'package:getman/features/collections/data/models/collection_node_model.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/cookies/data/models/stored_cookie_model.dart';
import 'package:getman/features/environments/data/models/environment_model.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/scripting/domain/entities/script_patch.dart';
import 'package:getman/features/tabs/data/models/request_tab_model.dart';
import 'package:getman/features/tabs/domain/entities/body_field_entry.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory directory;
  StorageConnection? connection;
  const config = HttpRequestConfigEntity(
    id: 'request',
    url: 'https://api.test',
  );
  const tab = HttpRequestTabEntity(config: config, tabId: 'tab');

  Future<StorageConnection> open() async => connection =
      await openStorageConnection('${directory.path}/settings.hive');

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('getman_storage_worker');
    Hive.init(directory.path);
    registerHiveAdapters();
  });
  tearDown(() async {
    await connection?.close();
    connection = null;
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test('closed worker reports failed cookie deletes and clears', () async {
    final worker = await open();
    final persistence = BackgroundCookiePersistence(worker, const []);
    await worker.close();
    await expectLater(
      persistence.remove('api.test|/|name'),
      throwsA(isA<PersistenceFailure>()),
    );
    await expectLater(
      persistence.clearAll(),
      throwsA(isA<PersistenceFailure>()),
    );
  });

  test('reading the journal opens only the requested cold store', () async {
    final worker = await open();
    final journal = File('${directory.path}/request_journal.hive');
    final trust = File('${directory.path}/script_trust.hive');
    expect(journal.existsSync(), isFalse);
    expect(trust.existsSync(), isFalse);
    expect(
      await worker.invoke<List<Object?>>(StorageOperation.revisions, 'missing'),
      isEmpty,
    );
    expect(journal.existsSync(), isTrue);
    expect(trust.existsSync(), isFalse);
  });

  test(
    'failed session open rejects tab operations and releases locks',
    () async {
      final obstruction = Directory('${directory.path}/tabs.hive');
      await obstruction.create();
      final worker = await open();
      await expectLater(
        worker.invoke<void>(StorageOperation.sessionReady),
        throwsA(isA<PersistenceFailure>()),
      );
      await expectLater(
        BackgroundTabsPersistence(worker).getPanels(),
        throwsA(isA<PersistenceFailure>()),
      );
      await worker.close();
      connection = null;
      await obstruction.delete();
      expect(
        await BackgroundTabsPersistence(await open()).getPanels(),
        isEmpty,
      );
    },
  );

  test(
    'storage returns folders and nested requests in display order',
    () async {
      final repo = BackgroundCollectionsRepository(await open());
      await repo.saveCollections(const [
        CollectionNodeEntity(id: 'a', name: 'A', isFolder: false),
        CollectionNodeEntity(
          id: 'z',
          name: 'Z',
          children: [
            CollectionNodeEntity(id: 'b', name: 'B'),
            CollectionNodeEntity(id: 'c', name: 'C', isFavorite: true),
          ],
        ),
      ]);
      final nodes = await repo.getCollections();
      expect(CollectionsTreeHelper.sort(nodes), same(nodes));
      expect(nodes.map((n) => n.id), ['z', 'a']);
      expect(nodes.first.children.map((n) => n.id), ['c', 'b']);
    },
  );

  test(
    'legacy boxes migrate in the owner and remain readable after restart',
    () async {
      final environments = await Hive.openBox<EnvironmentModel>(
        HiveBoxes.environments,
      );
      final env = EnvironmentEntity(
        id: 'env',
        name: 'Legacy',
        variables: const {'token': 'secret'},
      );
      await environments.add(EnvironmentModel.fromEntity(env));
      final collections = await Hive.openBox<CollectionNode>(
        HiveBoxes.collections,
      );
      const root = CollectionNodeEntity(id: 'root', name: 'Legacy collection');
      await collections.add(CollectionNode.fromEntity(root));
      final tabs = await Hive.openBox<HttpRequestTabModel>(HiveBoxes.tabs);
      await tabs.add(HttpRequestTabModel.fromEntity(tab));
      final cookies = await Hive.openBox<StoredCookieModel>(HiveBoxes.cookies);
      const cookie = NetworkCookie(
        name: 'sid',
        value: 'old',
        domain: 'api.test',
      );
      await cookies.add(StoredCookieModel.fromCookie(cookie));
      await Hive.close();

      var worker = await open();
      expect(await BackgroundEnvironmentsRepository(worker).getEnvironments(), [
        env,
      ]);
      expect(await BackgroundCollectionsRepository(worker).getCollections(), [
        root,
      ]);
      final panels = await BackgroundTabsPersistence(worker).getPanels();
      expect(panels.single.tabs, [tab]);
      expect(
        await worker.invoke<List<NetworkCookie>>(StorageOperation.cookiesGet),
        [cookie],
      );
      for (final name in [
        HiveBoxes.tabs,
        HiveBoxes.collections,
        HiveBoxes.environments,
        HiveBoxes.cookies,
      ]) {
        expect(Hive.isBoxOpen(name), isFalse, reason: 'UI never opens $name');
      }
      await worker.close();
      worker = await open();
      expect(await BackgroundTabsPersistence(worker).getTabs(), [tab]);
      expect(await BackgroundEnvironmentsRepository(worker).getEnvironments(), [
        env,
      ]);
      await worker.close();
      final migrated = await Hive.openBox<EnvironmentModel>(
        HiveBoxes.environments,
      );
      expect(migrated.keys, ['env']);
      expect(migrated.get('env')!.toEntity(), env);
    },
  );

  test(
    'clearing History leaves no preview in tabs or saved requests',
    () async {
      var worker = await open();
      final history = BackgroundHistoryRepository(worker);
      await history.addToHistory(
        config.copyWith(
          responseBody: 'preview',
          responseHeaders: const {'x-result': 'captured'},
          statusCode: 201,
          durationMs: 2,
        ),
        10,
      );
      final entry = (await history.watchHistory().first).single;
      final preview = AddTab.fromHistory(entry);
      final draft = tab.copyWith(
        config: preview.config,
        viewedHistoryEntryId: preview.historyEntryId,
        response: preview.response,
      );
      expect(draft.response?.body, 'preview');
      await BackgroundTabsPersistence(worker).putTab(draft);
      await BackgroundCollectionsRepository(worker).saveCollections([
        CollectionNodeEntity(
          id: 'leaf',
          name: 'Saved',
          isFolder: false,
          config: draft.config,
        ),
      ]);
      await history.clearHistory();
      await worker.close();
      worker = await open();
      expect(
        await BackgroundHistoryRepository(worker).watchHistory().first,
        isEmpty,
      );
      final reopened = (await BackgroundTabsPersistence(
        worker,
      ).getTabs()).single;
      expect(reopened.viewedHistoryEntryId, isNull);
      expect(reopened.response, isNull);
      expect(reopened.responseHistory, isEmpty);
      final saved = (await BackgroundCollectionsRepository(
        worker,
      ).getCollections()).single;
      expect(reopened.config.id, isNot(entry.id));
      final expected = config.withId(draft.config.id);
      expect(reopened.config, expected);
      expect(saved.config, expected);
    },
  );

  test('the worker restores Latest without keeping session labels', () async {
    var worker = await open();
    final tabs = BackgroundTabsPersistence(worker);
    const latest = HttpResponseEntity(
      statusCode: 200,
      body: 'latest',
      headers: {},
      durationMs: 3,
    );
    const older = HttpResponseEntity(
      statusCode: 404,
      body: 'earlier',
      headers: {},
      durationMs: 2,
    );
    const origin = (
      revision: 2,
      environmentId: 'id',
      environmentName: 'Private',
    );
    await tabs.putTab(
      tab.copyWith(
        response: older,
        requestRevision: 4,
        viewedHistoryEntryId: 'old',
        responseOrigin: origin,
        responseHistory: const [
          ResponseHistoryEntry(
            id: 'new',
            response: latest,
            capturedAt: 2,
            origin: origin,
          ),
          ResponseHistoryEntry(
            id: 'old',
            response: older,
            capturedAt: 1,
            origin: origin,
          ),
        ],
      ),
    );
    await worker.close();
    worker = await open();
    final reopened = (await BackgroundTabsPersistence(worker).getTabs()).single;
    expect(reopened.response, latest);
    expect(reopened.responseHistory.last.response, older);
    expect(reopened.viewedHistoryEntryId, isNull);
    expect(reopened.responseOrigin, isNull);
    expect(reopened.requestRevision, 0);
    expect(reopened.responseHistory.map((e) => e.origin), everyElement(isNull));
  });

  test(
    'queued writes drain on close, with caps and no transient media data',
    () async {
      var worker = await open();
      final tabs = BackgroundTabsPersistence(worker);
      final response = HttpResponseEntity(
        statusCode: 200,
        body: 'x' * (kMaxPersistedResponseBodyChars + 1),
        headers: const {},
        durationMs: 1,
        bodyBytes: Uint8List(2 * 1024 * 1024),
      );
      final write = tabs.putTab(tab.copyWith(response: response));
      final panel = tabs.putPanel(
        const PanelEntity(
          id: 'panel',
          name: 'Panel',
          tabs: [tab],
          activeTabId: 'tab',
        ),
      );
      final meta = tabs.savePanelMeta(['panel'], 'panel');
      await worker.close();
      await Future.wait([write, panel, meta]);
      worker = await open();
      final reopened = BackgroundTabsPersistence(worker);
      final loaded = (await reopened.getTabs()).single;
      expect(loaded.response!.body, kResponseBodyTooLargePlaceholder);
      expect(loaded.response!.bodyBytes, isNull);
      expect(response.bodyBytes, hasLength(2 * 1024 * 1024));
      expect((await reopened.getPanels()).single.activeTabId, 'tab');
      expect(await reopened.getActivePanelId(), 'panel');
    },
  );

  test(
    'retry through the storage worker respects newer script assignments',
    () async {
      final worker = await open();
      final repository = BackgroundEnvironmentsRepository(worker);
      final base = EnvironmentEntity(
        id: 'e',
        name: 'Base',
        variables: const {'host': 'original', 'token': 'old'},
      );
      final draft = base.copyWith(
        name: 'Edited',
        variables: {'host': 'failed', 'token': 'failed'},
      );
      await repository.putEnvironment(base);
      await repository.applyVariablePatch(
        'e',
        ScriptPatch(sets: const {'token': 'script', 'host': 'script'}),
      );
      await repository.updateEnvironment(
        draft.copyWith(variables: {...draft.variables, 'host': 'latest'}),
        previous: base,
        retrying: draft,
      );
      expect(
        (await repository.getEnvironments()).single,
        base.copyWith(
          name: 'Edited',
          variables: {'host': 'latest', 'token': 'script'},
        ),
      );
    },
  );

  test('worker can recover an insert once and keep later captures', () async {
    final repository = BackgroundEnvironmentsRepository(await open());
    final base = EnvironmentEntity(id: 'new', name: 'Added');
    Future<void> recover() => repository.updateEnvironment(
      base,
      previous: base,
      retrying: base,
      recoverAddition: true,
    );
    await recover();
    await repository.applyVariablePatch(
      'new',
      ScriptPatch(sets: const {'token': 'captured'}),
    );
    await recover();
    expect(
      (await repository.getEnvironments()).single,
      base.copyWith(variables: {'token': 'captured'}),
    );
  });

  test(
    'a masked replacement survives an intervening unset and a restart',
    () async {
      final worker = await open();
      final repo = BackgroundEnvironmentsRepository(worker);
      final before = EnvironmentEntity(
        id: 'fixture',
        name: 'Sample',
        variables: const {'access': 'old'},
        secretKeys: const {'access'},
      );
      await repo.putEnvironment(before);
      await repo.applyVariablePatch(
        before.id,
        ScriptPatch(
          unsets: const {'access'},
          sets: const {'other': 'captured'},
        ),
      );
      await repo.updateEnvironment(
        before.copyWith(variables: {'access': 'replacement'}),
        previous: before,
      );
      await worker.close();
      final reopened = BackgroundEnvironmentsRepository(await open());
      final saved = (await reopened.getEnvironments()).single;
      expect(saved.variables, {'access': 'replacement', 'other': 'captured'});
      expect(saved.secretKeys, {'access'});
      expect(
        PostmanEnvironmentMapper.toJson(saved),
        isNot(contains('replacement')),
      );
    },
  );

  test(
    'watchers deliver initial and committed values, then allow resubscribe',
    () async {
      final worker = await open();
      final environments = BackgroundEnvironmentsRepository(worker);
      final stream = StreamIterator(environments.watchEnvironments());
      expect(await stream.moveNext(), isTrue);
      expect(stream.current, isEmpty);
      final env = EnvironmentEntity(
        id: 'env',
        name: 'Production',
        variables: const {'keep': 'yes'},
      );
      await environments.putEnvironment(env);
      expect(await stream.moveNext(), isTrue);
      expect(stream.current, [env]);
      await stream.cancel();
      await environments.applyVariablePatch(
        'env',
        ScriptPatch(sets: const {'token': 'captured'}),
      );
      await environments.updateEnvironment(
        env.copyWith(name: 'Renamed'),
        previous: env,
      );
      final restored = await environments.watchEnvironments().first;
      expect(restored.single.name, 'Renamed');
      expect(restored.single.variables, {'keep': 'yes', 'token': 'captured'});
      // A capture queued before deletion may not reach the dialog in time.
      final capture = environments.applyVariablePatch(
        'env',
        ScriptPatch(sets: const {'token': 'updated'}),
      );
      final deleted = environments.deleteEnvironment('env');
      await capture;
      await expectLater(
        deleted,
        completion(
          restored.single.copyWith(
            variables: {'keep': 'yes', 'token': 'updated'},
          ),
        ),
      );
      await expectLater(
        environments.applyVariablePatch(
          'env',
          ScriptPatch(sets: const {'x': 'y'}),
        ),
        throwsA(isA<PersistenceFailure>()),
      );
      expect(await environments.getEnvironments(), isEmpty);
    },
  );

  test('a confirmed clear leaves later sends outside its scope', () async {
    final history = BackgroundHistoryRepository(await open());
    await history.addToHistory(config, 10);
    final confirmed = await history.watchHistory().first;
    final later = config.copyWith(url: 'https://later.example');
    // This write reached the worker but has not appeared in the sidebar yet.
    await history.addToHistory(later, 10);
    await history.clearHistory(ids: {confirmed.single.id});
    expect((await history.watchHistory().first).single.url, later.url);
    await history.restoreHistoryEntries(confirmed);
    final restored = await history.watchHistory().first;
    expect(
      restored.map((row) => row.url),
      containsAll([config.url, later.url]),
    );
    await history.clearHistory(ids: {});
    expect(await history.watchHistory().first, restored);
    await history.clearHistory();
    expect(await history.watchHistory().first, isEmpty);
  });

  test(
    'normal flush drains history submissions in order before a restart',
    () async {
      var worker = await open();
      final history = BackgroundHistoryRepository(worker);
      var confirmed = 0;
      for (var i = 0; i < 18; i++) {
        final entry = config.copyWith(
          url: 'https://api.test/${i % 3}',
          responseBody: 'result $i',
          statusCode: 201,
        );
        unawaited(
          history.addToHistory(entry, 10).then((_) {
            confirmed++;
          }),
        );
      }
      await worker.flush();
      expect(confirmed, 18);
      await worker.close();
      worker = await open();
      final restored = await BackgroundHistoryRepository(worker)
          .watchHistory()
          .first;
      expect(restored, hasLength(3));
      expect(
        restored.map((e) => e.responseBody),
        unorderedEquals(['result 15', 'result 16', 'result 17']),
      );
    },
  );

  test(
    'closing the worker drains a large field paste and the next edit',
    () async {
      final worker = await open();
      final dictionary = BackgroundBodyFieldDictionary(worker, const []);
      final names = {for (var i = 9999; i >= 0; i--) 'field$i': 1};
      final paste = dictionary.recordUsage(names);
      names.clear();
      final edit = dictionary.recordUsage({'field0': 2});
      await Future.wait([paste, edit, worker.close()]);

      final restarted = await open();
      final restored = await restarted.invoke<List<BodyFieldEntry>>(
        StorageOperation.dictionaryGet,
      );
      expect(restored, dictionary.entries);
      expect(restored.length, 2000);
      expect(
        restored.first,
        const BodyFieldEntry(name: 'field0', usageCount: 3),
      );
    },
  );

  test(
    'history dedup, undo, dictionary and script trust survive the RPC boundary',
    () async {
      final worker = await open();
      final history = BackgroundHistoryRepository(worker);
      await history.addToHistory(config, 10);
      await history.addToHistory(config, 10);
      final snapshot = await history.watchHistory().first;
      expect(snapshot, hasLength(1));
      expect(snapshot.single.id, isNot(config.id));
      await history.deleteHistoryEntry(snapshot.single.id);
      expect(await history.watchHistory().first, isEmpty);
      await history.restoreHistoryEntries(snapshot);
      expect(await history.watchHistory().first, snapshot);
      final dictionary = BackgroundBodyFieldDictionary(worker, const []);
      await Future.wait([
        dictionary.recordUsage({'email': 2}),
        dictionary.recordUsage({'email': 3}),
      ]);
      expect(dictionary.entries, const [
        BodyFieldEntry(name: 'email', usageCount: 5),
      ]);
      final trust = BackgroundScriptTrustRepository(worker);
      const scripts = RequestScripts(preRequest: 'gm.log("approved");');
      expect(await trust.isTrusted('request', scripts), isFalse);
      await trust.trust('request', scripts);
      expect(await trust.isTrusted('request', scripts), isTrue);
      expect(
        await trust.isTrusted(
          'request',
          scripts.copyWith(preRequest: 'changed'),
        ),
        isFalse,
      );
    },
  );

  test(
    'failed operations do not poison the queue; a second owner is rejected',
    () async {
      final worker = await open();
      await expectLater(
        openStorageConnection('${directory.path}/settings.hive'),
        throwsStateError,
      );
      await expectLater(
        worker.invoke<void>(StorageOperation.tabsSave, 'invalid'),
        throwsA(isA<PersistenceFailure>()),
      );
      final tabs = BackgroundTabsPersistence(worker);
      await tabs.putTab(tab);
      expect(await tabs.getTabs(), [tab]);
      await worker.close();
      await expectLater(tabs.getTabs(), throwsA(isA<PersistenceFailure>()));
    },
  );

  test('worker refuses feature boxes already owned by the caller', () async {
    final tabs = await Hive.openBox<HttpRequestTabModel>(HiveBoxes.tabs);
    await tabs.put('tab', HttpRequestTabModel.fromEntity(tab));
    await expectLater(open(), throwsStateError);
    expect(tabs.isOpen, isTrue);
    await tabs.close();
    final worker = await open();
    expect(await BackgroundTabsPersistence(worker).getTabs(), [tab]);
  });

  test(
    'startup failure releases ownership and reports instead of hanging',
    () async {
      final obstruction = Directory('${directory.path}/history.hive');
      await obstruction.create();
      await expectLater(
        open().timeout(const Duration(seconds: 10)),
        throwsA(isA<PersistenceFailure>()),
      );
      await obstruction.delete();
      final worker = await open();
      expect(await BackgroundTabsPersistence(worker).getTabs(), isEmpty);
    },
  );
}
