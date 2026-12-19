// Only aggregate metadata may leave the storage owner for inspection.
enum StorageCategory {
  environments,
  collections,
  tabsMeta,
  tabs,
  panels,
  requestJournal,
  history,
  cookies,
  bodyFieldDictionary,
  scriptTrust,
  settings,
  pendingRestore,
}

typedef StorageEntry = ({
  StorageCategory category,
  int records,
  bool protected,
  int? bytes,
});

abstract interface class StorageInspector {
  Future<List<StorageEntry>> inspect();
  Future<void> clearHistory();
}
