// Abstract repository for the request-history feature: append (with a size
// limit), per-entry delete, clear-all, undo-restore, and a newest-first
// watch stream. Implemented by HistoryRepositoryImpl.

import 'package:getman/core/domain/entities/request_config_entity.dart';

abstract class HistoryRepository {
  Future<void> addToHistory(HttpRequestConfigEntity config, int limit);

  /// Deletes the entry whose config id equals [id] (instant delete; UNDO
  /// re-inserts via [restoreHistoryEntries]). [id] must be the id of a
  /// STORED history entry (as returned by [watchHistory]), not the
  /// originating tab/request id — addToHistory mints a fresh, row-unique id
  /// for every persisted record, so this deletes exactly one row.
  Future<void> deleteHistoryEntry(String id);

  /// Removes only the rows known at confirmation. A null scope is reserved
  /// for a full storage purge, including entries not yet delivered by watch.
  Future<void> clearHistory({Set<String>? ids});

  /// Re-inserts the newest-first snapshot captured for Undo. Signature
  /// duplicates are skipped so a newer send always wins.
  Future<void> restoreHistoryEntries(List<HttpRequestConfigEntity> entries);

  /// Emits the full newest-first list on subscribe and after every change.
  Stream<List<HttpRequestConfigEntity>> watchHistory();
}
