// Debounced edits and immediate structural writes. Retry by identity against
// live state, never by replaying a stale request, deletion or panel snapshot.
// Explicit flushes wait for writes and report failure to exit/update/backup.
import 'dart:async';
import 'dart:developer';

import 'package:collection/collection.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/utils/perf_trace.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_persistence.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';

enum _Kind { tab, panel, meta }

typedef _Key = (_Kind, String);

class TabWrites {
  new(this._repository, this._current, {this.onFailureChanged});
  final TabsPersistence _repository;
  final TabsState Function() _current;
  final void Function(bool)? onFailureChanged;
  TabsState get _state => _current();

  // Keep no request bodies alive between writes. An old completion is ignored
  // once another operation has taken responsibility for the same identity.
  final _latest = <_Key, Object>{};
  final _failed = <_Key>{};
  final _active = <Future<void>>{};
  final _dirtyTabIds = <String>{};
  // Keep moves linked until acknowledged. A rename, close or another move
  // during a failed write must never commit just one side of the transfer.
  // Each panel points to its current group. A failed group leaves unrelated
  // moves free to commit independently.
  final _moveByPanel = <String, Set<String>>{};
  Future<void>? _draining;
  Timer? _debounceTimer;
  static const _saveDebounce = Duration(seconds: 10);

  void schedule(String id) {
    _dirtyTabIds.add(id);
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_saveDebounce, _backgroundFlush);
  }

  Future<void> _backgroundFlush() async {
    try {
      await flush();
    } on PersistenceFailure {
      // The persistent notice already offers retry. Another edit also retries.
    }
  }

  Future<void> deleteTabs(List<String> ids) {
    _dirtyTabIds.removeAll(ids);
    return _guardWrite([
      for (final id in ids) (_Kind.tab, id),
    ], () => _repository.deleteTabs(ids));
  }

  Future<void> deletePanel(String id) {
    if (_moveByPanel[id] case final move?) return _writeMove(move);
    return _guardWrite([
      (_Kind.panel, id),
    ], () => _repository.deletePanels([id]));
  }

  Future<void> putTab(HttpRequestTabEntity tab) => _guardWrite([
    (_Kind.tab, tab.tabId),
  ], () => traceAsync('tabs.putTab', () => _repository.putTab(tab)));

  /// A manual retry, backup or exit may overlap a timer or another flush.
  /// Share that work and observe the same outcome. Do not spin on a bad disk.
  Future<void> flush() => _draining ??= _drain().whenComplete(() {
    _draining = null;
  });

  Future<void> _drain() async {
    _debounceTimer?.cancel();
    await _waitForWrites();
    final retriedMoves = Set<Set<String>>.identity();
    for (final key in _failed.toList()) {
      if (!_failed.contains(key) || _latest.containsKey(key)) continue;
      final (kind, id) = key;
      switch (kind) {
        case _Kind.tab:
          _dirtyTabIds.remove(id);
          final tab = _state.findTab(id);
          if (tab == null || tab.playground != null) {
            await deleteTabs([id]);
          } else {
            await putTab(tab);
          }
        case _Kind.panel:
          if (_moveByPanel[id] case final move?) {
            if (retriedMoves.add(move)) await _writeMove(move);
            continue;
          }
          final panel = _state.panels.byId(id);
          if (panel == null) {
            await deletePanel(id);
          } else {
            await putPanel(panel);
          }
        case _Kind.meta:
          await saveMeta();
      }
    }
    do {
      // Remove one id just before its write. A mid-write edit re-dirties it
      // and a concurrent close can still remove another pending id.
      while (_dirtyTabIds.isNotEmpty) {
        final id = _dirtyTabIds.first;
        _dirtyTabIds.remove(id);
        final tab = _state.findTab(id);
        if (tab != null && tab.playground == null) await putTab(tab);
      }
      await _waitForWrites();
    } while (_dirtyTabIds.isNotEmpty || _active.isNotEmpty);
    if (_failed.isNotEmpty) {
      throw const PersistenceFailure('Could not save the request workspace.');
    }
  }

  Future<void> _waitForWrites() async {
    while (_active.isNotEmpty) {
      await Future.wait(_active.toList());
    }
  }

  Future<void> _guardWrite(List<_Key> keys, Future<void> Function() write) {
    late final Future<void> operation;
    operation = _attempt(keys, write).whenComplete(() {
      _active.remove(operation);
    });
    _active.add(operation);
    return operation;
  }

  Future<void> _attempt(List<_Key> keys, Future<void> Function() write) async {
    final token = Object();
    for (final key in keys) {
      _latest[key] = token;
    }
    var failed = false;
    try {
      await write();
    } on PersistenceFailure {
      failed = true;
      log('Workspace save failed', name: 'TabsBloc');
    } finally {
      final hadFailure = _failed.isNotEmpty;
      for (final key in keys) {
        if (_latest[key] != token) continue;
        _latest.remove(key);
        if (failed) {
          _failed.add(key);
        } else {
          _failed.remove(key);
          if (key.$1 == _Kind.panel) _moveByPanel.remove(key.$2);
        }
      }
      if (hadFailure != _failed.isNotEmpty) {
        onFailureChanged?.call(_failed.isNotEmpty);
      }
    }
  }

  Future<void> close() async {
    _debounceTimer?.cancel();
    await _backgroundFlush();
    // A failed or unfinished initial read must never overwrite the panel list.
    if (_state.panels.isEmpty) return;
    for (final p in _state.panels) {
      // A still-failing move already got its retry in the flush.
      if (!_moveByPanel.containsKey(p.id)) await putLivePanel(p);
    }
    await saveMeta();
  }

  PanelEntity _persistentPanel(PanelEntity panel) {
    if (!panel.tabs.any((t) => t.playground != null)) return panel;
    final tabs = panel.tabs.where((t) => t.playground == null).toList();
    final active = tabs.byId(panel.activeTabId) ?? tabs.firstOrNull;
    return panel.copyWith(tabs: tabs, activeTabId: active?.tabId ?? '');
  }

  Future<void> putPanel(PanelEntity panel) {
    if (_moveByPanel[panel.id] case final move?) return _writeMove(move);
    return _guardWrite([
      (_Kind.panel, panel.id),
    ], () => _repository.putPanel(_persistentPanel(panel)));
  }

  Future<void> moveTab(String targetId, String sourceId) {
    final move = {
      targetId,
      sourceId,
      ...?_moveByPanel[targetId],
      ...?_moveByPanel[sourceId],
    };
    for (final id in move) {
      _moveByPanel[id] = move;
    }
    return _writeMove(move);
  }

  Future<void> _writeMove(Set<String> move) {
    final live = <PanelEntity>[];
    final removed = <String>[];
    for (final id in move) {
      final panel = _state.panels.byId(id);
      if (panel == null) {
        removed.add(id);
      } else {
        live.add(_persistentPanel(panel));
      }
    }
    return _guardWrite([for (final id in move) (_Kind.panel, id)], () async {
      if (live.isNotEmpty) await _repository.putPanels(live);
      // A source closed after a failed move can still be the sole owner.
      if (removed.isNotEmpty) await _repository.deletePanels(removed);
    });
  }

  /// A second handler may have reordered or deleted this panel while a
  /// preceding tab write was in flight. Only the current panel is eligible.
  Future<void> putLivePanel(PanelEntity snapshot) async {
    final live = _state.panels.byId(snapshot.id);
    if (live != null) await putPanel(live);
  }

  Future<void> saveMeta() => _guardWrite(
    [(_Kind.meta, '')],
    () => _repository.savePanelMeta(
      _state.panels.map((p) => p.id).toList(),
      _state.activePanelId,
    ),
  );
}
