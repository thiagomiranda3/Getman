// Panel lifecycle, selection and ordering.
part of 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';

extension _PanelEvents on TabsBloc {
  /// Returns the first "Panel N" name not in use, optionally ignoring the panel
  /// with [excludeId] (used when a rename-to-empty wants to reclaim the panel's
  /// own slot — e.g. "Panel 1" renamed to "" resets to "Panel 1" rather than
  /// skipping to "Panel 2").
  String _nextPanelName([String? excludeId]) {
    final used = state.panels
        .where((p) => p.id != excludeId)
        .map((p) => p.name)
        .toSet();
    var n = 1;
    while (used.contains('Panel $n')) {
      n++;
    }
    return 'Panel $n';
  }

  Future<void> _onAddPanel(AddPanel event, Emitter<TabsState> emit) async {
    // The initial panel list may be unreadable. Replacing it would hide the
    // existing workspace before a retry could recover it.
    if (state.isLoading || state.panels.isEmpty && state.saveFailed) return;
    final panelId = TabsBloc._uuid.v4();
    // A new panel starts empty (no seeded tab) — it shows the "NO OPEN TABS"
    // placeholder until the user adds a request.
    final panel = PanelEntity(
      id: panelId,
      name: event.name ?? _nextPanelName(),
      tabs: const [],
      activeTabId: '',
    );
    emit(state.withPanels([...state.panels, panel], panelId));
    await _writes.putPanel(panel);
    await _writes.saveMeta();
  }

  Future<void> _onRemovePanel(
    RemovePanel event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.length <= 1) return;
    final idx = state.panels.indexWhere((p) => p.id == event.panelId);
    if (idx == -1) return;
    final removed = state.panels[idx];
    if (event.approval?.matches(removed, openings: state.openings) == false) {
      return;
    }
    for (final tab in removed.tabs) {
      // Every removal is from the front when the whole panel closes.
      _pushClosedTab(tab, removed.id, 0);
      _requests.cancelAndFinish(tab.tabId);
    }
    final newPanels = [...state.panels]..removeAt(idx);
    var activeId = state.activePanelId;
    if (activeId == event.panelId) {
      activeId = newPanels[(idx - 1).clamp(0, newPanels.length - 1)].id;
    }
    emit(state.withPanels(newPanels, activeId));
    await _writes.deleteTabs(removed.tabs.map((t) => t.tabId).toList());
    await _writes.deletePanel(event.panelId);
    await _writes.saveMeta();
  }

  Future<void> _onRenamePanel(
    RenamePanel event,
    Emitter<TabsState> emit,
  ) async {
    final panel = state.panels.byId(event.panelId);
    if (panel == null) return;
    final trimmed = event.name.trim();
    // When the name is blanked, reset to a "Panel N" auto-name. Exclude the
    // panel being renamed from the used-names set so it can reclaim its own
    // slot (e.g. renaming "Panel 1" to "" resets back to "Panel 1").
    final name = trimmed.isEmpty ? _nextPanelName(event.panelId) : trimmed;
    final updated = panel.copyWith(name: name);
    emit(state.withPanel(updated));
    await _writes.putPanel(updated);
  }

  Future<void> _onSetActivePanel(
    SetActivePanel event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.byId(event.panelId) == null) return;
    if (event.panelId == state.activePanelId) return;
    emit(state.withPanels(state.panels, event.panelId));
    await _writes.saveMeta();
  }

  Future<void> _onReorderPanels(
    ReorderPanels event,
    Emitter<TabsState> emit,
  ) async {
    final panels = [...state.panels];
    // A reorder enqueued behind a concurrent RemovePanel can carry stale
    // indices; bail rather than RangeError. after-removal semantics: on the
    // post-removal list the valid insert range is 0..length-1.
    if (event.oldIndex < 0 || event.oldIndex >= panels.length) return;
    if (event.newIndex < 0 || event.newIndex >= panels.length) return;
    // newIndex is already adjusted for the removed item by the source
    // ReorderableListView.onReorderItem callback — no manual decrement.
    final item = panels.removeAt(event.oldIndex);
    panels.insert(event.newIndex, item);
    emit(state.withPanels(panels, state.activePanelId));
    await _writes.saveMeta();
  }
}
