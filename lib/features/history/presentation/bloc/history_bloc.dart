// Watch delivers newest-first snapshots. Hide pending deletions on top of
// the latest snapshot, so a failed write can reveal its rows without losing
// concurrent sends or resurrecting rows another operation already deleted.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/history/domain/usecases/history_usecases.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';

class _WatchFailed extends HistoryEvent {
  const new();
}

class HistoryBloc extends Bloc<HistoryEvent, HistoryState> {
  new({
    required this._watchHistoryUseCase,
    required this._deleteHistoryEntryUseCase,
    required this._clearHistoryUseCase,
    required this._restoreHistoryEntriesUseCase,
  }) : super(const HistoryState(isLoading: true)) {
    on<HistoryUpdated>((event, emit) {
      _snapshot = event.history;
      emit(
        state.copyWith(
          history: _visible(),
          isLoading: false,
          watchFailed: false,
        ),
      );
    });
    on<HistoryWriteFailed>((_, emit) {
      emit(state.copyWith(writeUnconfirmed: true));
    });
    on<DismissHistoryNotice>((_, emit) {
      emit(state.copyWith(writeUnconfirmed: false));
    });
    on<_WatchFailed>((event, emit) {
      emit(state.copyWith(isLoading: false, watchFailed: true));
    });
    on<RetryHistory>(_onRetry);
    on<HistoryChange>(_onChange);
    _watch();
  }

  final WatchHistoryUseCase _watchHistoryUseCase;
  final DeleteHistoryEntryUseCase _deleteHistoryEntryUseCase;
  final ClearHistoryUseCase _clearHistoryUseCase;
  final RestoreHistoryEntriesUseCase _restoreHistoryEntriesUseCase;

  StreamSubscription<List<HttpRequestConfigEntity>>? _subscription;
  List<HttpRequestConfigEntity>? _snapshot;
  final _pending = <String>{};
  bool _closing = false;

  void _watch() {
    void failed() {
      if (!_closing) add(const _WatchFailed());
    }

    try {
      _subscription = _watchHistoryUseCase().listen(
        (history) {
          if (!_closing) add(HistoryUpdated(history));
        },
        onError: (Object _) => failed(),
        onDone: failed,
      );
    } on Object {
      failed();
    }
  }

  void _onRetry(RetryHistory event, Emitter<HistoryState> emit) {
    if (!state.watchFailed || state.isLoading || _closing) return;
    emit(state.copyWith(isLoading: true));
    // cancel() stops delivery synchronously. A broken subscription may take
    // longer to release resources, which should not block a fresh snapshot.
    unawaited(_detach());
    _watch();
  }

  Future<void> _detach() async {
    try {
      final cleanup = _subscription?.cancel();
      _subscription = null;
      await cleanup;
    } on Object {
      // A disconnected storage owner can also fail during cleanup.
    }
  }

  @override
  Future<void> close() async {
    _closing = true;
    await _detach();
    return await super.close();
  }

  List<HttpRequestConfigEntity> _visible() {
    final current = _snapshot ?? state.history;
    if (_pending.isEmpty) return current;
    return current.where((entry) => !_pending.contains(entry.id)).toList();
  }

  Future<void> _onChange(
    HistoryChange event,
    Emitter<HistoryState> emit,
  ) async {
    var result = HistoryResult.skipped;
    try {
      if (_closing) return;
      switch (event) {
        case DeleteHistoryEntry(:final id):
          result = await _remove(emit, {
            id,
          }, (_) => _deleteHistoryEntryUseCase(id));
        case ClearHistory(:final ids):
          result = await _remove(
            emit,
            ids,
            (scope) => _clearHistoryUseCase(ids: scope),
          );
        case RestoreHistoryEntries(:final entries):
          // The watch owns ordering and signature deduplication.
          await _restoreHistoryEntriesUseCase(entries);
          result = HistoryResult.saved;
      }
    } on Object {
      // Never relay paths or request contents in the result or logs.
      result = HistoryResult.failed;
    } finally {
      event.completion?.complete(result);
    }
  }

  Future<HistoryResult> _remove(
    Emitter<HistoryState> emit,
    Set<String>? scope,
    Future<void> Function(Set<String>) write,
  ) async {
    if (state.watchFailed || state.isLoading) return HistoryResult.skipped;
    final ids = {
      for (final row in state.history)
        if (scope == null || scope.contains(row.id)) row.id,
    };
    if (ids.isEmpty) return HistoryResult.skipped;
    _snapshot ??= state.history;
    _pending.addAll(ids);
    emit(state.copyWith(history: _visible()));
    try {
      await write(ids);
      _snapshot = _snapshot!.where((row) => !ids.contains(row.id)).toList();
      return HistoryResult.saved;
    } finally {
      _pending.removeAll(ids);
      if (!emit.isDone) emit(state.copyWith(history: _visible()));
    }
  }
}
