// Move across panels, detach, pin and reorder tabs.
part of 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';

extension _TabMoves on TabsBloc {
  int _pinCount(List<HttpRequestTabEntity> tabs) =>
      tabs.takeWhile((tab) => tab.isPinned).length;

  Future<void> _onTogglePin(ToggleTabPin event, Emitter<TabsState> emit) async {
    final panel = state.panels.firstWhereOrNull(
      (p) => p.tabs.byId(event.tabId) != null,
    );
    if (panel == null) return;
    final tabs = [...panel.tabs];
    final old = tabs.removeAt(tabs.indexWhere((t) => t.tabId == event.tabId));
    final tab = old.copyWith(isPinned: !old.isPinned);
    tabs.insert(_pinCount(tabs), tab);
    final updated = panel.copyWith(tabs: tabs);
    emit(state.withPanel(updated));
    if (tab.playground == null) {
      await _writes.putTab(tab);
    }
    await _writes.putLivePanel(updated);
  }

  /// Reorders within the panel the drag's indices were captured against.
  ///
  /// When the event carries a [ReorderTabs.panelId], the reorder applies to
  /// THAT panel — resolved by id — even if the user switched the active panel
  /// mid-drag (Cmd+Shift+], Cmd+Shift+T reopen). That is the safe semantic:
  /// the indices stay valid for the strip they were captured on, so applying
  /// them there does exactly what the drop visually promised, whereas
  /// applying them to the now-active panel would silently reorder the wrong
  /// panel's tabs (and persist it). A no-op only when the named panel has
  /// vanished — then the indices point at nothing. Null panelId keeps the
  /// legacy active-panel targeting for dispatch sites that can't race a
  /// panel switch.
  Future<void> _onReorderTabs(
    ReorderTabs event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.isEmpty) return;
    final panelId = event.panelId;
    final target = panelId == null ? _activePanel : state.panels.byId(panelId);
    if (target == null) return;
    final tabs = [...target.tabs];
    // A reorder enqueued behind a concurrent shrink (e.g. CLOSE OTHERS) can
    // carry stale indices; bail rather than RangeError. Both indices use
    // after-removal semantics (onReorderItem already adjusted newIndex), so on
    // the post-removal list the valid insert range is 0..length-1.
    if (event.oldIndex < 0 || event.oldIndex >= tabs.length) return;
    if (event.newIndex < 0 || event.newIndex >= tabs.length) return;
    // newIndex is already adjusted for the removed item by the source
    // ReorderableListView.onReorderItem callback — no manual decrement.
    final item = tabs.removeAt(event.oldIndex);
    final boundary = _pinCount(tabs);
    tabs.insert(
      item.isPinned
          ? event.newIndex.clamp(0, boundary)
          : event.newIndex.clamp(boundary, tabs.length),
      item,
    );
    final updated = target.copyWith(tabs: tabs);
    emit(state.withPanel(updated));
    await _writes.putPanel(updated);
  }

  /// Removes [tabId] from its owning panel, fixing the panel's active tab.
  /// The source may empty out (it is left empty, not re-seeded). Returns
  /// (updatedSource, movedTab) or null if the tab isn't found. Persistence of
  /// the source is the caller's job.
  ({PanelEntity source, HttpRequestTabEntity tab, int index})? _detachTab(
    String tabId,
  ) {
    for (final source in state.panels) {
      final removedIdx = source.tabs.indexWhere((t) => t.tabId == tabId);
      if (removedIdx < 0) continue;
      final tab = source.tabs[removedIdx];
      final remaining = [...source.tabs]..removeAt(removedIdx);
      var updated = source.copyWith(tabs: remaining);
      if (source.activeTabId == tabId) {
        updated = updated.copyWith(
          activeTabId: remaining.isEmpty
              ? ''
              : remaining[removedIdx.clamp(0, remaining.length - 1)].tabId,
        );
      }
      return (source: updated, tab: tab, index: removedIdx);
    }
    return null;
  }

  Future<void> _onMoveTabToPanel(
    MoveTabToPanel event,
    Emitter<TabsState> emit,
  ) async {
    final target = state.panels.byId(event.targetPanelId);
    if (target == null) return;
    final detached = _detachTab(event.tabId);
    if (detached == null || detached.source.id == target.id) return;
    final updatedTarget = target.copyWith(
      tabs: [...target.tabs]
        ..insert(
          detached.tab.isPinned ? _pinCount(target.tabs) : target.tabs.length,
          detached.tab,
        ),
      // A previously-empty target has activeTabId '' — the arriving tab
      // becomes its active one (invariant: non-empty panels name an active
      // tab).
      activeTabId: target.tabs.isEmpty
          ? detached.tab.tabId
          : target.activeTabId,
    );

    var panels = replacePanel(state.panels, detached.source);
    panels = replacePanel(panels, updatedTarget);
    emit(
      state.withPanels(panels, state.activePanelId),
    ); // stay on current panel
    await _persistMove(updatedTarget, detached.source);
  }

  Future<void> _onMoveTabToNewPanel(
    MoveTabToNewPanel event,
    Emitter<TabsState> emit,
  ) async {
    final detached = _detachTab(event.tabId);
    if (detached == null) return;
    final newPanel = PanelEntity(
      id: TabsBloc._uuid.v4(),
      name: event.name ?? _nextPanelName(),
      tabs: [detached.tab],
      activeTabId: detached.tab.tabId,
    );
    final panels = [...replacePanel(state.panels, detached.source), newPanel];
    emit(
      state.withPanels(panels, state.activePanelId),
    ); // stay on current panel
    // New panel first — same crash-ordering rationale as _onMoveTabToPanel.
    await _persistMove(newPanel, detached.source);
    await _writes.saveMeta();
  }

  Future<void> _persistMove(PanelEntity target, PanelEntity source) async {
    // Write the destination first. Interruption must not orphan the tab.
    await _writes.putPanel(target);
    await _writes.putLivePanel(source);
  }
}
