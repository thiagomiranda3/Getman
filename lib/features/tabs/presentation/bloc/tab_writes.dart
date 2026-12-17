// Debounced edits and immediate structural writes. Always resolve panel
// snapshots after awaiting another write, so a reorder cannot be lost.
import 'dart:async';
import 'dart:developer';

import 'package:collection/collection.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/utils/perf_trace.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_persistence.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';

class TabWrites {
  TabWrites(this._repository, this._current);
  final TabsPersistence _repository;
  final TabsState Function() _current;
  TabsState get _state => _current();

  /// Tabs edited since the last flush. The debounce timer persists only these
  /// (via `putTab`), never the whole list — full rewrites serialize every
  /// cached response body on the UI isolate (see persistence_limits.dart).
  final Set<String> _dirtyTabIds = {};
  Timer? _debounceTimer;
  static const _saveDebounce = Duration(seconds: 10);

  void schedule(String id) {
    _dirtyTabIds.add(id);
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_saveDebounce, flush);
  }

  Future<void> deleteTabs(List<String> ids) {
    _dirtyTabIds.removeAll(ids);
    return _guardWrite(() => _repository.deleteTabs(ids));
  }

  Future<void> deletePanel(String id) =>
      _guardWrite(() => _repository.deletePanels([id]));
  Future<void> putTab(HttpRequestTabEntity tab) =>
      _guardWrite(() => _repository.putTab(tab));

  /// Persist every dirty tab still alive in [_state] via `putTab`. Iterates a
  /// snapshot and removes each id just before its write: an edit landing
  /// mid-flush re-dirties the id (instead of being swallowed by a wholesale
  /// clear), and a failed write re-adds it so the next debounce retries.
  Future<void> flush() async {
    if (_dirtyTabIds.isEmpty) return;
    final pending = _dirtyTabIds.toList(growable: false);
    for (final id in pending) {
      _dirtyTabIds.remove(id);
      final tab = _state.findTab(id);
      if (tab == null || tab.playground != null) continue;
      try {
        await traceAsync('tabs.putTab', () => _repository.putTab(tab));
      } on PersistenceFailure catch (f) {
        _dirtyTabIds.add(id);
        log('Tab save failed: ${f.message}', name: 'TabsBloc');
      }
    }
  }

  /// Run a structural write (putTab/deleteTabs/putPanel/...). UI state is
  /// already emitted and must never be blocked or reverted by a failed write —
  /// failures are logged, matching the debounce path.
  Future<void> _guardWrite(Future<void> Function() write) async {
    try {
      await write();
    } on PersistenceFailure catch (f) {
      log('Tab save failed: ${f.message}', name: 'TabsBloc');
    }
  }

  Future<void> close() async {
    _debounceTimer?.cancel();
    await flush();
    for (final p in _state.panels) {
      await putPanel(p);
    }
    await saveMeta();
  }

  Future<void> putPanel(PanelEntity panel) {
    if (!panel.tabs.any((t) => t.playground != null)) {
      return _guardWrite(() => _repository.putPanel(panel));
    }
    final tabs = panel.tabs.where((t) => t.playground == null).toList();
    final active = tabs.byId(panel.activeTabId) ?? tabs.firstOrNull;
    return _guardWrite(
      () => _repository.putPanel(
        panel.copyWith(tabs: tabs, activeTabId: active?.tabId ?? ''),
      ),
    );
  }

  /// Persist the LIVE version of [snapshot]'s panel, resolved from [_state] at
  /// write time (falling back to [snapshot] if the panel vanished meanwhile).
  ///
  /// Required for any panel persist that runs AFTER an await: while the prior
  /// write was in flight (putTab can be slow — it serializes cached response
  /// bodies), a concurrent handler such as SetActiveIndex may have emitted AND
  /// persisted a newer version of the same panel; writing the pre-await
  /// snapshot afterwards would clobber it on disk.
  Future<void> putLivePanel(PanelEntity snapshot) =>
      putPanel(_state.panels.byId(snapshot.id) ?? snapshot);

  Future<void> saveMeta() => _guardWrite(
    () => _repository.savePanelMeta(
      _state.panels.map((p) => p.id).toList(),
      _state.activePanelId,
    ),
  );
}
