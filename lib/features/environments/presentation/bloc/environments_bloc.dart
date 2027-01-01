// Environment editing and recovery. A committed snapshot can refresh script
// variables without discarding pending local fields. Failed reads keep the
// last usable snapshot and are retried independently of keyed writes.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/domain/logic/environment_edit.dart';
import 'package:getman/features/environments/domain/usecases/environments_usecases.dart';
import 'package:getman/features/environments/presentation/bloc/environment_writes.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';

class _SaveCheckpoint extends EnvironmentsEvent {
  const new([this.ready]);
  final Completer<void>? ready;
  @override
  List<Object?> get props => [ready];
}

class _WatchInterrupted extends EnvironmentsEvent {
  const new(this.generation);
  final int generation;
  @override
  List<Object?> get props => [generation];
}

class EnvironmentsBloc extends Bloc<EnvironmentsEvent, EnvironmentsState> {
  new({
    required this._getEnvironmentsUseCase,
    required SaveEnvironmentsUseCase saveEnvironmentsUseCase,
    required PutEnvironmentUseCase putEnvironmentUseCase,
    required DeleteEnvironmentUseCase deleteEnvironmentUseCase,
    this._watchEnvironmentsUseCase,
    List<EnvironmentEntity> initialEnvironments = const [],
  }) : super(EnvironmentsState(environments: initialEnvironments)) {
    _writes = EnvironmentWrites(
      put: putEnvironmentUseCase,
      delete: deleteEnvironmentUseCase,
      save: saveEnvironmentsUseCase,
      onStatusChanged: () {
        if (!isClosed) add(const _SaveCheckpoint());
      },
    );
    on<_SaveCheckpoint>((event, emit) {
      if (_writes.hasFailedSnapshot) {
        final rows = _keyed(state.environments);
        _writes.overlay(rows, replayFailed: true);
        emit(
          state.copyWith(
            environments: _sorted(rows),
            saveFailed: _writes.failed,
          ),
        );
      } else if (state.saveFailed != _writes.failed) {
        emit(state.copyWith(saveFailed: _writes.failed));
      }
      event.ready?.complete();
    });
    on<LoadEnvironments>((_, emit) {
      return _loading ??= _load(emit).whenComplete(() => _loading = null);
    });
    on<AddEnvironment>((e, emit) {
      final id = e.environment.id;
      if (e.restoring && _find(id) != null) return;
      _set(emit, id, e.environment, restoring: e.restoring);
    });
    on<UpdateEnvironment>(_onUpdate);
    on<MergeEnvironmentVariables>(_onMergeVariables);
    on<DeleteEnvironment>((e, emit) {
      if (_find(e.id) == null) return;
      _set(emit, e.id, null, undo: e.undo);
    });
    on<ImportEnvironments>(_onImport);
    on<EnvironmentsChanged>((event, emit) {
      _snapshot++;
      _watchFailed = false;
      _showSnapshot(emit, _keyed(event.environments));
    });
    on<_WatchInterrupted>((event, emit) {
      if (_generation != event.generation) return;
      _watchFailed = true;
      emit(state.copyWith(loadFailed: true));
    });
    _subscribe();
  }

  final GetEnvironmentsUseCase _getEnvironmentsUseCase;
  final WatchEnvironmentsUseCase? _watchEnvironmentsUseCase;
  late final EnvironmentWrites _writes;
  StreamSubscription<List<EnvironmentEntity>>? _subscription;
  int _generation = 0;
  int _snapshot = 0;
  bool _watchFailed = false;
  bool _closing = false;
  Future<void>? _loading;
  Set<String>? _editedDuringRead;

  void _subscribe() {
    final watch = _watchEnvironmentsUseCase;
    if (watch == null || _closing) return;
    final generation = ++_generation;
    void interrupted() {
      if (!_closing && generation == _generation) {
        add(_WatchInterrupted(generation));
      }
    }

    try {
      _subscription = watch().listen(
        (environments) {
          if (!_closing && generation == _generation) {
            add(EnvironmentsChanged(environments));
          }
        },
        onError: (Object _) => interrupted(),
        onDone: interrupted,
      );
    } on Object {
      interrupted();
    }
  }

  Future<void> _load(Emitter<EnvironmentsState> emit) async {
    final version = _snapshot;
    final touched = _editedDuringRead = {..._writes.pendingIds};
    emit(state.copyWith(isLoading: true));
    try {
      if (_watchFailed) {
        _generation++;
        await _subscription?.cancel();
        _watchFailed = false;
        _subscribe();
      }
      final rows = _keyed(await _getEnvironmentsUseCase());
      if (emit.isDone) return;
      // A watch notification supersedes a read started before it. Likewise,
      // an older read must not roll back a completed edit or delete.
      if (version == _snapshot) {
        // Overlay still-pending edits against storage below. Only successful
        // writes since the read started can supply newer committed rows.
        touched
          ..removeAll(_writes.pendingIds)
          ..forEach(rows.remove);
        for (final row in state.environments) {
          if (touched.contains(row.id)) rows[row.id] = row;
        }
        _showSnapshot(emit, rows);
      } else {
        emit(state.copyWith(isLoading: false));
      }
    } on Object {
      if (!emit.isDone) {
        emit(
          state.copyWith(
            isLoading: false,
            loadFailed: version == _snapshot || _watchFailed,
          ),
        );
      }
    } finally {
      _editedDuringRead = null;
    }
  }

  void _showSnapshot(
    Emitter<EnvironmentsState> emit,
    Map<String, EnvironmentEntity> rows,
  ) {
    _writes.overlay(rows);
    emit(
      state.copyWith(
        environments: _sorted(rows),
        isLoading: false,
        loadFailed: _watchFailed,
        saveFailed: _writes.failed,
      ),
    );
  }

  void _onUpdate(UpdateEnvironment event, Emitter<EnvironmentsState> emit) {
    final value = event.environment;
    final current = _find(value.id);
    if (current == null) return;
    final previous = event.previous;
    if (previous == null || identical(previous, current)) {
      _set(emit, value.id, value, replace: previous == null);
      return;
    }
    try {
      final merged = mergeEnvironmentEdit(
        current: current,
        previous: previous,
        environment: value,
      );
      _set(emit, value.id, merged);
    } on PersistenceFailure {
      // A stale draft cannot override a newer secret destination.
      emit(state.copyWith(loadFailed: true));
    }
  }

  void _onMergeVariables(
    MergeEnvironmentVariables event,
    Emitter<EnvironmentsState> emit,
  ) {
    final current = _find(event.environmentId);
    if (current == null ||
        event.variables.isEmpty ||
        event.variables.keys.any(current.restricted.containsKey)) {
      return;
    }
    final merged = current.copyWith(
      variables: {...current.variables, ...event.variables},
    );
    _set(emit, current.id, merged, patch: event.variables);
  }

  void _set(
    Emitter<EnvironmentsState> emit,
    String id,
    EnvironmentEntity? value, {
    bool replace = false,
    bool restoring = false,
    EnvironmentUndo? undo,
    Map<String, String>? patch,
  }) {
    final rows = _keyed(state.environments);
    _editedDuringRead?.add(id);
    final next = _writes.edit(
      id,
      rows[id],
      value,
      replace: replace,
      restoring: restoring,
      undo: undo,
      patch: patch,
    );
    if (next == null) {
      rows.remove(id);
    } else {
      rows[id] = next;
    }
    emit(state.copyWith(environments: _sorted(rows)));
  }

  Future<void> _onImport(
    ImportEnvironments event,
    Emitter<EnvironmentsState> emit,
  ) async {
    if (event.environments.isEmpty || event.canApply?.call() == false) {
      event.saved?.complete(false);
      return;
    }
    final rows = _keyed(state.environments);
    final incoming = _keyed(event.environments);
    _editedDuringRead?.addAll(incoming.keys);
    final write = _writes.import(rows, incoming);
    emit(state.copyWith(environments: _sorted(rows..addAll(incoming))));
    final saved = await write;
    // Publish the retry state before reporting failure. This checkpoint
    // consumes only queued edits and never initiates another write.
    if (!saved && event.saved != null) await _checkpoint();
    event.saved?.complete(saved);
  }

  EnvironmentEntity? _find(String id) =>
      state.environments.firstWhereOrNull((e) => e.id == id);

  static Map<String, EnvironmentEntity> _keyed(List<EnvironmentEntity> rows) =>
      {for (final row in rows) row.id: row};

  static List<EnvironmentEntity> _sorted(Map<String, EnvironmentEntity> rows) =>
      rows.values.toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  Future<void> _checkpoint() async {
    if (isClosed) return;
    final ready = Completer<void>();
    add(_SaveCheckpoint(ready));
    await ready.future;
  }

  /// Read a failed source again, then drain the latest writes, including
  /// edits that arrived while a different save was in progress.
  // Persistence boundary for hide, exit, backup, recovery and update.
  // ignore: avoid_public_bloc_methods
  Future<void> flushPendingSaves() async {
    await _checkpoint();
    if (state.loadFailed && _loading == null && !isClosed) {
      add(const LoadEnvironments());
      await _checkpoint();
    }
    await _loading;
    _writes.retry();
    do {
      await _writes.drain();
      await _checkpoint();
    } while (_writes.writing);
    if (state.loadFailed || _writes.failed) {
      throw const PersistenceFailure('Environments unavailable');
    }
  }

  @override
  Future<void> close() async {
    _closing = true;
    await _subscription?.cancel();
    await super.close();
    _writes.retry();
    await _writes.drain();
  }
}
