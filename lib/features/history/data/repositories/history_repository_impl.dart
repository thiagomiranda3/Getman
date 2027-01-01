// HistoryRepository impl over HistoryLocalDataSource. watchHistory() debounces
// the data source's raw Box.watch() events (replace/add and optional trim)
// within an 80ms coalescing window so subscribers see one
// re-read + emission per burst, not one per mutation; the emitted list is
// ordered by a stable mergeSort on sentAt descending (nulls/legacy rows
// last), with the reversed data-source order acting as the
// tie-break for entries with equal or missing timestamps. addToHistory mints
// a FRESH id per stored row — never the source entity's id — because a tab
// edited-and-resent N times shares one tabId across all N sends, and every
// history row must be independently addressable so deleteHistoryEntry/
// deleteFromHistory (id-keyed) targets exactly one row. A scoped clear keeps
// newer sends. restoreHistoryEntries is the exception to the fresh-id rule —
// it deliberately keeps the captured entity's id verbatim (no re-mint) so an
// UNDO reinserts the exact record that was deleted, not a new identity.

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/error/guard.dart';
import 'package:getman/features/history/data/datasources/history_local_data_source.dart';
import 'package:getman/features/history/data/models/request_config_model.dart';
import 'package:getman/features/history/domain/repositories/history_repository.dart';
import 'package:uuid/uuid.dart';

class HistoryRepositoryImpl implements HistoryRepository {
  new(this.localDataSource, {DateTime Function()? now})
    : _now = now ?? DateTime.now;
  final HistoryLocalDataSource localDataSource;

  /// Injectable clock so tests can pin the sentAt stamp.
  final DateTime Function() _now;

  /// One `addToHistory` can fire several watch events as the box replaces
  /// or adds an entry and trims older rows. Coalescing within this window
  /// turns that burst into a single full re-read + emission.
  static const Duration _coalesceWindow = Duration(milliseconds: 80);

  Future<List<HttpRequestConfigEntity>> _read() => guardPersistence(() async {
    final models = await localDataSource.getHistory();
    // Newest first. Reverse logical insertion order breaks ties. A
    // STABLE mergeSort by sentAt then overlays chronological order so
    // restored entries (appended at the box tail by an UNDO) land back at
    // their original slot. Legacy records without sentAt sink below all
    // dated ones (they group under the EARLIER day header).
    final entities = models.reversed.map((m) => m.toEntity()).toList();
    mergeSort<HttpRequestConfigEntity>(entities, compare: _bySentAtDesc);
    return entities;
  });

  static int _bySentAtDesc(
    HttpRequestConfigEntity a,
    HttpRequestConfigEntity b,
  ) {
    final at = a.sentAt;
    final bt = b.sentAt;
    if (at == null && bt == null) return 0;
    if (at == null) return 1;
    if (bt == null) return -1;
    return bt.compareTo(at);
  }

  @override
  Future<void> addToHistory(HttpRequestConfigEntity config, int limit) =>
      guardPersistence(() async {
        await localDataSource.addToHistory(
          // Mint a fresh id — do NOT keep config.id. History rows must have
          // ids unique across the box: config.id is the TAB's id, and the
          // same tab can be edited-and-resent many times, which would give
          // every resulting row the same id and break id-keyed delete (it
          // would hit whichever row iteration reaches first, not necessarily
          // the intended one). Dedup stays signature-based and is untouched
          // by this — id was already excluded from ==/hashCode.
          // Also stamp the send time here (the data layer owns wall-clock
          // concerns). Dedup ignores sentAt by design, so a re-send of the
          // same request refreshes the stamp.
          HttpRequestConfig.fromEntity(config)
            ..id = const Uuid().v4()
            ..sentAt = _now(),
          limit,
        );
      });

  @override
  Future<void> deleteHistoryEntry(String id) =>
      guardPersistence(() => localDataSource.deleteFromHistory(id));

  @override
  Future<void> clearHistory({Set<String>? ids}) =>
      guardPersistence(() => localDataSource.clearHistory(ids: ids));

  @override
  Future<void> restoreHistoryEntries(List<HttpRequestConfigEntity> entries) =>
      guardPersistence(() async {
        // fromEntity preserves the snapshot's sentAt AND id verbatim —
        // restore must NOT re-stamp (the undone entry would jump to the top
        // as "just sent") and must NOT re-mint the id (unlike addToHistory,
        // an UNDO has to reinsert the exact deleted record, not a new one).
        // The list is newest first. Append oldest first so the reverse
        // read preserves the order of legacy rows and tied timestamps.
        await localDataSource.restoreToHistory(
          entries.reversed.map(HttpRequestConfig.fromEntity).toList(),
        );
      });

  @override
  Stream<List<HttpRequestConfigEntity>> watchHistory() {
    StreamSubscription<void>? sub;
    Timer? debounce;
    var revision = 0;
    late StreamController<List<HttpRequestConfigEntity>> controller;

    void failed(Object _) {
      // A failed stream supersedes any read started before the failure.
      revision++;
      debounce?.cancel();
      if (!controller.isClosed) {
        controller.addError(const PersistenceFailure('History unavailable'));
      }
    }

    Future<void> push() async {
      final read = ++revision;
      try {
        final list = await _read();
        if (read == revision && !controller.isClosed) controller.add(list);
      } on Object catch (error) {
        if (read == revision) failed(error);
      }
    }

    controller = StreamController<List<HttpRequestConfigEntity>>(
      onListen: () {
        try {
          sub = localDataSource.watch().listen(
            (_) {
              revision++;
              debounce?.cancel();
              debounce = Timer(_coalesceWindow, push);
            },
            onError: failed,
            onDone: () {
              revision++;
              debounce?.cancel();
              unawaited(controller.close());
            },
          );
          unawaited(push());
        } on Object catch (error) {
          failed(error);
        }
      },
      onCancel: () async {
        revision++;
        debounce?.cancel();
        try {
          await sub?.cancel();
        } finally {
          if (!controller.isClosed) await controller.close();
        }
      },
    );
    return controller.stream;
  }
}
