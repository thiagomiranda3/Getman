// Open, select and duplicate requests by stable id.
part of 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';

extension _TabLifecycle on TabsBloc {
  PanelEntity? _linkedPanel(
    String? nodeId, {
    required HttpRequestConfigEntity? matching,
    bool allowEdited = false,
  }) {
    if (nodeId == null) return null;
    PanelEntity? edited;
    for (final panel in state.panels) {
      for (final tab in panel.tabs) {
        if (tab.collectionNodeId != nodeId) continue;
        if (matching == null || matching == tab.config) {
          return panel.copyWith(activeTabId: tab.tabId);
        }
        // Opening a collection keeps an existing edit if it is the only
        // version. Reopening a closed draft needs an exact match instead.
        if (allowEdited) edited ??= panel.copyWith(activeTabId: tab.tabId);
      }
    }
    return edited;
  }

  Future<void> _activateLinked(
    PanelEntity panel,
    Emitter<TabsState> emit,
  ) async {
    emit(state.withPanel(panel, activate: true));
    await _writes.putPanel(panel);
    await _writes.saveMeta();
  }

  Future<void> _onAddTab(AddTab event, Emitter<TabsState> emit) async {
    if (state.panels.isEmpty) return;
    final existing = _linkedPanel(
      event.collectionNodeId,
      matching: event.config,
      allowEdited: true,
    );
    if (existing != null) return await _activateLinked(existing, emit);

    final newTab = HttpRequestTabEntity(
      tabId: TabsBloc._uuid.v4(),
      config: event.config ?? HttpRequestConfigEntity(id: TabsBloc._uuid.v4()),
      collectionNodeId: event.collectionNodeId,
      collectionName: event.collectionName,
      response: event.response,
      viewedHistoryEntryId: event.historyEntryId,
    );
    final active = _activePanel;
    final updated = active.copyWith(
      tabs: [...active.tabs, newTab],
      activeTabId: newTab.tabId,
    );
    emit(state.withPanel(updated));
    await _writes.putTab(newTab);
    await _writes.putLivePanel(updated);
  }

  Future<void> _onActivateTab(
    ActivateTab event,
    Emitter<TabsState> emit,
  ) async {
    if (event.opening != null &&
        !identical(state.openings[event.tabId], event.opening)) {
      return;
    }
    final panel = state.panels.firstWhereOrNull(
      (p) => p.tabs.byId(event.tabId) != null,
    );
    if (panel == null ||
        (panel.id == state.activePanelId && panel.activeTabId == event.tabId)) {
      return;
    }
    final updated = panel.copyWith(activeTabId: event.tabId);
    final switched = panel.id != state.activePanelId;
    emit(state.withPanel(updated, activate: true));
    await _writes.putPanel(updated);
    if (switched) await _writes.saveMeta();
  }

  void _onSplit(SetSplitView event, Emitter<TabsState> emit) {
    final id = event.tabId;
    if (id == null) {
      emit(state.copyWith(clearSplit: true));
      return;
    }
    if (state.tabs.length < 2 || state.tabs.byId(id) == null) return;
    final active = state.tabs[state.activeIndex].tabId;
    final right = active == id
        ? state.tabs[(state.activeIndex + 1) % state.tabs.length].tabId
        : id;
    emit(state.copyWith(splitLeftId: active, splitRightId: right));
  }

  Future<void> _onSetActiveIndex(
    SetActiveIndex event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.isEmpty) return;
    final active = _activePanel;
    if (event.index < 0 || event.index >= active.tabs.length) return;
    final updated = active.copyWith(
      activeTabId: active.tabs[event.index].tabId,
    );
    emit(state.withPanel(updated));
    await _writes.putPanel(updated);
  }

  Future<void> _onDuplicateTab(
    DuplicateTab event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.isEmpty) return;
    final active = _activePanel;
    final index = active.tabs.indexWhere((t) => t.tabId == event.tabId);
    if (index == -1) return;
    // A fresh config id too: local script approvals are keyed by config id, so
    // a duplicate sharing the original's id would silently alias its rules
    // (editing/deleting one would affect both).
    final original = active.tabs[index];
    final dup = HttpRequestTabEntity(
      tabId: TabsBloc._uuid.v4(),
      config: original.config.withId(TabsBloc._uuid.v4()),
      // A duplicate of a temporary editor retains its real source, even
      // after the intermediate Playground closes. Only Save promotes it.
      playground: original.playground,
    );
    final tabs = [...active.tabs]
      ..insert(
        (index + 1).clamp(_pinCount(active.tabs), active.tabs.length),
        dup,
      );
    final updated = active.copyWith(tabs: tabs, activeTabId: dup.tabId);
    emit(state.withPanel(updated));
    if (dup.playground != null) return;
    await _writes.putTab(dup);
    await _writes.putLivePanel(updated);
  }
}
