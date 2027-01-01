// Executes complete repository operations in the storage owner, including
// model conversion, history dedup/sorting, migrations and Hive serialization.
// Existing repository rules and file formats are reused without a data rewrite.
import 'dart:typed_data';

import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/network_cookie.dart';
import 'package:getman/core/storage/backup_codec.dart';
import 'package:getman/core/storage/box_size_stub.dart'
    if (dart.library.io) 'package:getman/core/storage/box_size_io.dart';
import 'package:getman/core/storage/collection_transfer.dart';
import 'package:getman/core/storage/hive_adapters.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/core/storage/vault_boxes.dart';
import 'package:getman/features/collections/data/datasources/collections_local_data_source.dart';
import 'package:getman/features/collections/data/models/collection_node_model.dart';
import 'package:getman/features/collections/data/repositories/collections_repository_impl.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/cookies/data/hive_cookie_persistence.dart';
import 'package:getman/features/cookies/data/models/stored_cookie_model.dart';
import 'package:getman/features/environments/data/datasources/environments_local_data_source.dart';
import 'package:getman/features/environments/data/models/environment_model.dart';
import 'package:getman/features/environments/data/repositories/environments_repository_impl.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/history/data/datasources/history_local_data_source.dart';
import 'package:getman/features/history/data/models/request_config_model.dart';
import 'package:getman/features/history/data/repositories/history_repository_impl.dart';
import 'package:getman/features/scripting/data/repositories/script_trust_repository_impl.dart';
import 'package:getman/features/scripting/domain/entities/script_patch.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/repositories/storage_inspector.dart';
import 'package:getman/features/tabs/data/datasources/tabs_local_data_source.dart';
import 'package:getman/features/tabs/data/models/panel_model.dart';
import 'package:getman/features/tabs/data/models/request_tab_model.dart';
import 'package:getman/features/tabs/data/repositories/body_field_dictionary_repository_impl.dart';
import 'package:getman/features/tabs/data/repositories/editor_library_impl.dart';
import 'package:getman/features/tabs/data/repositories/hive_tabs_persistence.dart';
import 'package:getman/features/tabs/data/repositories/request_journal_impl.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:hive_ce/hive.dart';

class StorageBackend {
  new({this.vaultKey});
  final List<int>? vaultKey;
  final List<Box<dynamic>> _boxes = [];
  Future<void>? _session;

  Future<void> _openSession() async {
    await Future.wait<Box<dynamic>>([
      _open<HttpRequestTabModel>(HiveBoxes.tabs),
      _open<PanelModel>(HiveBoxes.panels),
    ]);
  }

  Future<Box<T>> _open<T>(String name) async {
    final box = await openLocalBox<T>(name, vaultKey);
    _boxes.add(box);
    return box;
  }

  late final journal = HiveRequestJournal(Hive.box(HiveBoxes.requestJournal));
  final tabs = HiveTabsPersistence(TabsLocalDataSourceImpl());
  final collections = CollectionsRepositoryImpl(
    CollectionsLocalDataSourceImpl(),
  );
  final history = HistoryRepositoryImpl(HistoryLocalDataSourceImpl());
  final environments = EnvironmentsRepositoryImpl(
    EnvironmentsLocalDataSourceImpl(),
  );
  final cookies = HiveCookiePersistence();
  late final dictionary = BodyFieldDictionaryRepositoryImpl(
    Hive.box<int>(HiveBoxes.bodyFieldDictionary),
  );
  late final trust = ScriptTrustRepositoryImpl(
    Hive.box<String>(HiveBoxes.scriptTrust),
  );

  static const List<String> boxNames = [
    HiveBoxes.environments,
    HiveBoxes.history,
    HiveBoxes.tabs,
    HiveBoxes.tabsMeta,
    HiveBoxes.requestJournal,
    HiveBoxes.collections,
    HiveBoxes.cookies,
    HiveBoxes.panels,
    HiveBoxes.bodyFieldDictionary,
    HiveBoxes.scriptTrust,
  ];

  Future<List<StorageEntry>> _inspect() async {
    await _session;
    // Existing lazy stores have to be opened to count their records. Avoid
    // creating a journal or trust store just to display zero.
    if (!Hive.isBoxOpen(HiveBoxes.requestJournal) &&
        await Hive.boxExists(HiveBoxes.requestJournal)) {
      await _open<dynamic>(HiveBoxes.requestJournal);
    }
    if (!Hive.isBoxOpen(HiveBoxes.scriptTrust) &&
        await Hive.boxExists(HiveBoxes.scriptTrust)) {
      await _open<String>(HiveBoxes.scriptTrust);
    }
    const categories = {
      HiveBoxes.environments: StorageCategory.environments,
      HiveBoxes.collections: StorageCategory.collections,
      HiveBoxes.tabsMeta: StorageCategory.tabsMeta,
      HiveBoxes.tabs: StorageCategory.tabs,
      HiveBoxes.panels: StorageCategory.panels,
      HiveBoxes.requestJournal: StorageCategory.requestJournal,
      HiveBoxes.history: StorageCategory.history,
      HiveBoxes.cookies: StorageCategory.cookies,
      HiveBoxes.bodyFieldDictionary: StorageCategory.bodyFieldDictionary,
      HiveBoxes.scriptTrust: StorageCategory.scriptTrust,
    };
    final boxes = {for (final box in _boxes) logicalName(box.name): box};
    return [
      for (final entry in categories.entries)
        (
          category: entry.value,
          records: boxes[entry.key]?.length ?? 0,
          protected: boxes[entry.key]?.name.startsWith('vault_') ?? false,
          bytes: await boxSize(boxes[entry.key]?.path),
        ),
    ];
  }

  Future<void> open() async {
    registerHiveAdapters();
    try {
      final boot = Future.wait<Box<dynamic>>([
        _open<EnvironmentModel>(HiveBoxes.environments),
        _open<HttpRequestConfig>(HiveBoxes.history),
        _open(HiveBoxes.tabsMeta),
        _open<CollectionNode>(HiveBoxes.collections),
        _open<StoredCookieModel>(HiveBoxes.cookies),
        _open<int>(HiveBoxes.bodyFieldDictionary),
      ]);
      _session = _openSession()..ignore();
      await boot;
      await EnvironmentsLocalDataSourceImpl.migrateLegacyKeysIfNeeded();
      await CollectionsLocalDataSourceImpl.migrateLegacyKeysIfNeeded();
      await HiveCookiePersistence.migrateLegacyKeysIfNeeded();
    } on Object {
      await close();
      rethrow;
    }
  }

  // Commands are serialized by both connection implementations. Open these
  // stores only when needed and retry a failed open on the next call.
  Future<void> _prepare(StorageOperation operation) async {
    if (const {
      StorageOperation.tabsGet,
      StorageOperation.tabsSave,
      StorageOperation.tabPut,
      StorageOperation.tabsDelete,
      StorageOperation.panelsGet,
      StorageOperation.panelPut,
      StorageOperation.panelsDelete,
      StorageOperation.backupExport,
      StorageOperation.backupApply,
      StorageOperation.flush,
    }.contains(operation)) {
      await _session;
    }
    if (const {
          StorageOperation.revisions,
          StorageOperation.checkpoint,
          StorageOperation.clearRevisions,
          StorageOperation.baseline,
          StorageOperation.setBaseline,
          StorageOperation.backupExport,
          StorageOperation.backupApply,
        }.contains(operation) &&
        !Hive.isBoxOpen(HiveBoxes.requestJournal)) {
      await _open<dynamic>(HiveBoxes.requestJournal);
    }
    if ((operation == StorageOperation.trustCheck ||
            operation == StorageOperation.trustSave ||
            operation == StorageOperation.backupApply) &&
        !Hive.isBoxOpen(HiveBoxes.scriptTrust)) {
      await _open<String>(HiveBoxes.scriptTrust);
    }
  }

  Future<void> _putPanels(
    List<(String, String, List<String>, String)> panels,
  ) => tabs.localDataSource.putPanels([
    for (final (id, name, ids, active) in panels)
      PanelModel(id: id, name: name, orderedTabIds: ids, activeTabId: active),
  ]);

  Future<void> _flush() async {
    for (final box in _boxes) {
      await box.flush();
    }
  }

  Future<void> close() async {
    // Await partial opens too so close cannot leak a lock on a failed launch.
    try {
      await _session;
    } on Object {
      // Session reads already report this error. Close all successful opens.
    }
    for (final box in _boxes) {
      if (box.isOpen) await box.close();
    }
    _boxes.clear();
  }

  Stream<Object?> watch(StorageOperation operation) => switch (operation) {
    StorageOperation.historyWatch => history.watchHistory(),
    StorageOperation.environmentsWatch => environments.watchEnvironments(),
    _ => throw ArgumentError('Not a storage stream: $operation'),
  };

  // Only the Time Machine dialog needs a storage receipt for Clear.
  Future<Object> _readRevisions(Object? args) => switch (args) {
    (withReceiptFor: final String id) => journal.revisionSnapshot(id),
    _ => journal.revisions(args! as String),
  };

  Future<void> _saveCollections(Object? args) => args is CollectionRootDelta
      ? collections.saveCollections(args.changed, retainedIds: args.retained)
      : collections.saveCollections(args! as List<CollectionNodeEntity>);

  Future<Object?> invoke(StorageOperation operation, Object? args) async {
    await _prepare(operation);
    switch (operation) {
      case StorageOperation.inspect:
        return await _inspect();
      case StorageOperation.backupExport:
        return BackupCodec.snapshot(_boxes, args! as SettingsEntity);
      case StorageOperation.backupValidate:
        await BackupCodec.read(args! as Uint8List, apply: false);
        return null;
      case StorageOperation.collectionLibraryGet:
        return BackupCodec.decodeLibrary(
          localBox<dynamic>(HiveBoxes.tabsMeta).get(BackupCodec.collectionKey)
              as String?,
        );
      case StorageOperation.collectionLibraryPut:
        await localBox<dynamic>(HiveBoxes.tabsMeta).put(
          BackupCodec.collectionKey,
          BackupCodec.encodeLibrary(args! as CollectionLibrary),
        );
        return null;
      case StorageOperation.libraryGet:
        return EditorLibraryCodec.decode(
          localBox<dynamic>(HiveBoxes.tabsMeta).get('editor_library_v1')
              as String?,
        );
      case StorageOperation.libraryPut:
        await localBox<dynamic>(HiveBoxes.tabsMeta).put(
          'editor_library_v1',
          EditorLibraryCodec.encode(args! as EditorLibrary),
        );
        return null;
      case StorageOperation.backupApply:
        // Restore writes the box directly, possibly only partway.
        collections.invalidateSnapshot();
        return await BackupCodec.read(args! as Uint8List, apply: true);
      case StorageOperation.revisions:
        return await _readRevisions(args);
      case StorageOperation.checkpoint:
        final (config, name) = args! as (HttpRequestConfigEntity, String?);
        await journal.checkpoint(config, name: name);
        return null;
      case StorageOperation.clearRevisions:
        return await journal.clearRevisions(args! as RevisionReceipt);
      case StorageOperation.baseline:
        return await journal.baseline(args! as String);
      case StorageOperation.setBaseline:
        final (id, response) = args! as (String, HttpResponseEntity?);
        await journal.setBaseline(id, response);
        return null;
      case StorageOperation.tabsGet:
        return await tabs.getTabs();
      case StorageOperation.tabsSave:
        await tabs.saveTabs(args! as List<HttpRequestTabEntity>);
        return null;
      case StorageOperation.tabPut:
        await tabs.putTab(args! as HttpRequestTabEntity);
        return null;
      case StorageOperation.tabsDelete:
        await tabs.deleteTabs(args! as List<String>);
        return null;
      case StorageOperation.tabOrder:
        await tabs.saveTabOrder(args! as List<String>);
        return null;
      case StorageOperation.panelsGet:
        return await tabs.getPanels();
      case StorageOperation.panelActive:
        return await tabs.getActivePanelId();
      case StorageOperation.panelPut:
        await _putPanels(args! as List<(String, String, List<String>, String)>);
        return null;
      case StorageOperation.panelsDelete:
        await tabs.deletePanels(args! as List<String>);
        return null;
      case StorageOperation.panelMeta:
        await tabs.savePanelMeta(
          (args! as (List<String>, String)).$1,
          (args as (List<String>, String)).$2,
        );
        return null;
      case StorageOperation.collectionsGet:
        return CollectionsTreeHelper.sort(await collections.getCollections());
      case StorageOperation.collectionsSave:
        await _saveCollections(args);
        return null;
      case StorageOperation.historyAdd:
        await history.addToHistory(
          (args! as (HttpRequestConfigEntity, int)).$1,
          (args as (HttpRequestConfigEntity, int)).$2,
        );
        return null;
      case StorageOperation.historyDelete:
        await history.deleteHistoryEntry(args! as String);
        return null;
      case StorageOperation.historyClear:
        await history.clearHistory(ids: args as Set<String>?);
        return null;
      case StorageOperation.historyRestore:
        await history.restoreHistoryEntries(
          args! as List<HttpRequestConfigEntity>,
        );
        return null;
      case StorageOperation.environmentsGet:
        return await environments.getEnvironments();
      case StorageOperation.environmentPut:
        await environments.putEnvironment(args! as EnvironmentEntity);
        return null;
      case StorageOperation.environmentDelete:
        return await environments.deleteEnvironment(args! as String);
      case StorageOperation.environmentsImport:
        await environments.importEnvironments(args! as List<EnvironmentEntity>);
        return null;
      case StorageOperation.environmentsSave:
        await environments.saveEnvironments(args! as List<EnvironmentEntity>);
        return null;
      case StorageOperation.environmentUpdate:
        final (
          edited,
          previous,
          retrying,
          recoverAddition,
        ) = args!
            as (EnvironmentEntity, EnvironmentEntity, EnvironmentEntity?, bool);
        await environments.updateEnvironment(
          edited,
          previous: previous,
          retrying: retrying,
          recoverAddition: recoverAddition,
        );
        return null;
      case StorageOperation.environmentPatch:
        await environments.applyVariablePatch(
          (args! as (String, ScriptPatch)).$1,
          (args as (String, ScriptPatch)).$2,
        );
        return null;
      case StorageOperation.cookiesGet:
        return cookies.loadAll();
      case StorageOperation.cookiePut:
        await cookies.upsert(args! as NetworkCookie);
        return null;
      case StorageOperation.cookieDelete:
        await cookies.remove(args! as String);
        return null;
      case StorageOperation.cookiesClear:
        await cookies.clearAll();
        return null;
      case StorageOperation.dictionaryGet:
        return dictionary.entries;
      case StorageOperation.dictionaryRecord:
        await dictionary.recordUsage(args! as Map<String, int>);
        return dictionary.entries;
      case StorageOperation.trustCheck:
        return await trust.isTrusted(
          (args! as (String, RequestScripts)).$1,
          (args as (String, RequestScripts)).$2,
        );
      case StorageOperation.trustSave:
        await trust.trust(
          (args! as (String, RequestScripts)).$1,
          (args as (String, RequestScripts)).$2,
        );
        return null;
      case StorageOperation.sessionReady:
        await _session;
        return null;
      case StorageOperation.flush:
        await _flush();
        return null;
      case StorageOperation.close:
        await close();
        return null;
      case StorageOperation.historyWatch:
      case StorageOperation.environmentsWatch:
        throw ArgumentError('Use watch for storage streams');
    }
  }
}
