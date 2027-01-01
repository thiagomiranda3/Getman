// Panel lifecycle, selection and ordering.
part of 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';

extension _PanelEvents on TabsBloc {
  /// Choose the first available name in the current language. A blank
  /// rename can reuse its own slot, so ignore [excludeId] in that case.
  String _nextPanelName([String? excludeId]) {
    final used = state.panels
        .where((p) => p.id != excludeId)
        .map((p) => p.name)
        .toSet();
    var n = 1;
    var candidate = _panelName(n);
    while (used.contains(candidate)) {
      candidate = _panelName(++n);
    }
    return candidate;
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
    final idx = state.panels.indexWhere((p) => p.id == event.panelId);
    if (idx == -1 || state.panels.length <= 1 || state.isLoading) {
      event.accepted?.complete(false);
      return;
    }
    final removed = state.panels[idx];
    if (event.origin != null && event.origin != state.panelOrigin(removed) ||
        event.approval?.matches(removed, openings: state.openings) == false) {
      event.accepted?.complete(false);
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
    event.accepted?.complete(true);
    await _writes.deleteTabs(removed.tabs.map((t) => t.tabId).toList());
    await _writes.deletePanel(event.panelId);
    await _writes.saveMeta();
  }

  Future<void> _onRenamePanel(
    RenamePanel event,
    Emitter<TabsState> emit,
  ) async {
    final panel = state.panels.byId(event.panelId);
    if (panel == null ||
        state.isLoading ||
        event.origin != null && event.origin != state.panelOrigin(panel) ||
        event.current?.call() == false) {
      event.accepted?.complete(false);
      return;
    }
    final trimmed = event.name.trim();
    final name = trimmed.isEmpty ? _nextPanelName(event.panelId) : trimmed;
    final updated = panel.copyWith(name: name);
    emit(state.withPanel(updated));
    event.accepted?.complete(true);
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
    if (!event.appliesTo(state, state.panels.length)) {
      event.accepted?.complete(false);
      return;
    }
    final panels = [...state.panels];
    // newIndex is already adjusted for the removed item by the source
    // ReorderableListView.onReorderItem callback — no manual decrement.
    final item = panels.removeAt(event.oldIndex);
    panels.insert(event.newIndex, item);
    emit(state.withPanels(panels, state.activePanelId));
    event.accepted?.complete(true);
    await _writes.saveMeta();
  }
}
