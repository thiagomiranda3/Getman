// Keep one recoverable draft per environment. Admit each edit immediately
// to the repository's shared queue so a later script or keystroke always
// wins the same key. Never replace the whole list from the UI.
import 'dart:async';

import 'package:getman/core/error/failures.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/domain/logic/environment_edit.dart';
import 'package:getman/features/environments/domain/usecases/environments_usecases.dart';

/// The snackbar holds this only while Undo is available. Each delete attempt
/// records the row actually removed, after earlier scripts in the same queue.
class EnvironmentUndo {
  EnvironmentEntity? _value;
  EnvironmentEntity? _baseline;
  Future<bool>? _attempt;

  Future<EnvironmentEntity?> get removed async {
    // Undo can be pressed during the original deletion or a retry.
    await _attempt;
    return _value;
  }

  void _capture(EnvironmentEntity? stored) {
    final local = _value;
    final previous = _baseline;
    // A pending creation or edit may exist only in the editor.
    if (previous == null || local == null) {
      _value = stored;
    } else if (stored != null) {
      try {
        _value = mergeEnvironmentEdit(
          current: stored,
          previous: previous,
          environment: local,
          retrying: local,
        );
      } on PersistenceFailure {
        // Never restore a stale destination or expose a restricted value.
        _value = stored;
      }
    }
  }
}

class _Edit {
  const new({
    required this.id,
    required this.previous,
    required this.value,
    this.retrying,
    this.recoverAddition = false,
    this.replace = false,
    this.patch,
    this.imported = false,
    this.undo,
  });

  final String id;
  final EnvironmentEntity? previous;
  // A null value represents an explicit deletion, including on retry.
  final EnvironmentEntity? value;
  final EnvironmentEntity? retrying;
  final bool recoverAddition;
  final Map<String, String>? patch;
  final bool replace;
  final bool imported;
  final EnvironmentUndo? undo;
}

// A write may fail after subsequent edits have already entered the queue.
// Advance the baseline by confirmed changes only. Once the queue settles,
// the difference from the latest draft is exactly what needs recovery.
class _Draft {
  new(this.latest)
    : previous = latest.previous,
      addition = latest.previous == null ? latest.value : null;
  _Edit latest;
  EnvironmentEntity? previous;
  // Compare later changes with the original insertion if its reply was
  // lost but a script already found the new row on disk.
  EnvironmentEntity? addition;
  bool get recoverAddition =>
      latest.value != null &&
      (latest.recoverAddition || previous == null && addition != null);
  bool missed = false;
  // A capture can land while a failed deletion hides its row. Undo must
  // show that value even when the repository suppresses an unchanged echo.
  EnvironmentEntity? hidden;
  // The watch can deliver a capture while a pending edit covers the same
  // field. If this write fails, its retry may need no write or watch echo.
  EnvironmentEntity? observed;

  void acknowledge(_Edit saved) {
    // The confirmed change can supersede a snapshot received in flight.
    observed = null;
    if (!missed ||
        saved.replace ||
        saved.imported ||
        saved.previous == null ||
        saved.value == null) {
      previous = saved.value;
      if (saved.value == null) addition = latest.value;
      missed = false;
    } else if (previous != null) {
      previous = mergeEnvironmentEdit(
        current: previous!,
        previous: saved.previous!,
        environment: saved.value!,
      );
    }
  }

  _Edit recovery() => _Edit(
    id: latest.id,
    previous: previous ?? addition,
    value: latest.value,
    retrying: latest.value,
    recoverAddition: recoverAddition,
    undo: latest.undo,
  );
}

class EnvironmentWrites {
  new({
    required this.put,
    required this.delete,
    required this.save,
    required this.onStatusChanged,
  });

  final PutEnvironmentUseCase put;
  final DeleteEnvironmentUseCase delete;
  final SaveEnvironmentsUseCase save;
  final void Function() onStatusChanged;

  final _pending = <String, _Draft>{};
  final _active = <String, Future<void>>{};
  final _failed = <String>{};
  bool get failed => _failed.isNotEmpty;
  bool get writing => _active.isNotEmpty;
  bool get hasFailedSnapshot => _failed.any(
    (id) => !_active.containsKey(id) && _pending[id]?.observed != null,
  );
  Iterable<String> get pendingIds => _pending.keys;

  EnvironmentEntity? edit(
    String id,
    EnvironmentEntity? previous,
    EnvironmentEntity? value, {
    bool replace = false,
    bool restoring = false,
    EnvironmentUndo? undo,
    Map<String, String>? patch,
  }) {
    // Undo may arrive while the delete is in flight. If it failed, restore
    // against the still-live record, preserving any intervening captures.
    final pending = _pending[id];
    if (undo != null) {
      undo
        .._value = previous
        .._baseline = pending?.previous ?? pending?.addition;
    }
    final cancelDelete =
        value != null && pending != null && pending.latest.value == null;
    final old = cancelDelete || _failed.contains(id) && !_active.containsKey(id)
        ? pending
        : null;
    final hidden = old?.hidden;
    final base = old == null ? previous : old.previous ?? old.addition;
    var restored = value;
    if (hidden != null && value != null && base != null) {
      try {
        restored = mergeEnvironmentEdit(
          current: hidden,
          previous: base,
          environment: value,
          retrying: value,
        );
      } on PersistenceFailure {
        restored = hidden;
      }
    }
    final next = _Edit(
      id: id,
      // A completed deletion can race a replacement that the watcher has
      // yet to deliver. Insert only if still missing on the owner's queue.
      previous: restoring && old == null ? restored : base,
      value: restored,
      retrying:
          old?.latest.value ?? (restoring || cancelDelete ? restored : null),
      recoverAddition:
          restoring || cancelDelete || old?.recoverAddition == true,
      undo: undo,
      replace: replace && old == null,
      patch: old == null ? patch : null,
    );
    unawaited(_start([next]));
    return restored;
  }

  Future<bool> import(
    Map<String, EnvironmentEntity> before,
    Map<String, EnvironmentEntity> incoming,
  ) {
    return _start([
      for (final entry in incoming.entries)
        _Edit(
          id: entry.key,
          previous: before[entry.key],
          value: entry.value,
          imported: true,
        ),
    ]);
  }

  void _clear(String id) {
    _pending.remove(id);
    _failed.remove(id);
  }

  Future<bool> _start(List<_Edit> edits) {
    final result = _persist(edits);
    for (final edit in edits) {
      edit.undo?._attempt = result;
      final earlier = _active[edit.id];
      final draft = _pending[edit.id] ??= _Draft(edit);
      if (earlier == null) draft.missed = false;
      draft.latest = edit;
      _active[edit.id] = _confirm(earlier, edit, result);
    }
    return result;
  }

  Future<void> _confirm(
    Future<void>? earlier,
    _Edit sent,
    Future<bool> result,
  ) async {
    if (earlier != null) await earlier;
    final saved = await result;
    final id = sent.id;
    final draft = _pending[id]!;
    final latest = identical(draft.latest, sent);
    if (saved) {
      try {
        draft.acknowledge(sent);
      } on PersistenceFailure {
        draft.missed = true;
      }
    } else if (!latest) {
      draft.missed = true;
    }
    if (!latest) return;
    unawaited(_active.remove(id)); // This acknowledgement is completing.
    final wasFailed = failed;
    // A failed creation can also make subsequent edits fail because the
    // target is missing. Insert only the latest draft in that case.
    final missing = draft.previous == null && sent.value != null;
    if (draft.missed && (saved || missing) && draft.previous != sent.value) {
      unawaited(_start([draft.recovery()]));
    } else if (saved) {
      _clear(id);
    } else {
      _failed.add(id);
    }
    if (failed != wasFailed || hasFailedSnapshot) onStatusChanged();
  }

  Future<bool> _persist(List<_Edit> edits) async {
    try {
      final edit = edits.first;
      final value = edit.value;
      if (edit.imported) {
        await save.import([for (final e in edits) e.value!]);
      } else if (value == null) {
        final removed = await delete(edit.id);
        // A retry can find nothing after the first response was lost.
        // Keep the confirmed UI snapshot available for Undo in that case.
        if (removed != null || !_failed.contains(edit.id)) {
          edit.undo?._capture(removed);
        }
      } else if (edit.patch case final patch?) {
        await put.mergeVariables(edit.id, patch);
      } else {
        await put(
          value,
          previous: edit.replace ? null : edit.previous,
          retrying: edit.retrying,
          recoverAddition: edit.recoverAddition,
        );
      }
      return true;
    } on Object {
      return false;
    }
  }

  /// Apply optimistic fields to a fresh snapshot. A script can change any
  /// other key and can supersede an older failed value of the same key.
  void overlay(
    Map<String, EnvironmentEntity> rows, {
    bool replayFailed = false,
  }) {
    for (final draft in _pending.values.toList()) {
      final edit = draft.latest;
      final id = edit.id;
      final value = edit.value;
      final retry = _failed.contains(id) && !_active.containsKey(id);
      if (replayFailed) {
        final observed = draft.observed;
        if (!retry || observed == null) continue;
        rows[id] = observed;
      }
      final current = rows[id];
      draft.observed = retry || value == null ? null : current;
      final previous = draft.previous ?? draft.addition;
      if (retry && current == null && !draft.recoverAddition) {
        // A committed external deletion takes precedence over a stale draft.
        _clear(id);
        continue;
      }
      if (value == null) {
        draft.hidden = current;
        rows.remove(id);
      } else if (previous == null || current == null) {
        rows[id] = value;
      } else {
        try {
          final merged = rows[id] = mergeEnvironmentEdit(
            current: current,
            previous: previous,
            environment: value,
            retrying: retry ? value : edit.retrying,
          );
          if (retry) {
            // A later script can supersede the only outstanding change.
            if (merged == current) {
              _clear(id);
            } else {
              _pending[id] = _Draft(
                _Edit(id: id, previous: current, value: merged),
              );
            }
          }
        } on PersistenceFailure {
          // A changed secret destination must not be downgraded to a
          // plaintext variable. Keep the authoritative restricted values.
        }
      }
    }
  }

  /// Retry just the unconfirmed rows once. Never replay a stale batch,
  /// apply an old deletion after Undo or run an unconfirmed script.
  void retry() {
    for (final id in _failed) {
      if (_active.containsKey(id)) continue;
      unawaited(_start([_pending[id]!.recovery()]));
    }
  }

  Future<void> drain() async {
    while (writing) {
      await Future.wait(_active.values.toSet());
    }
  }
}
