// Close, bulk close and reopen using one in-memory stack.
part of 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';

extension _TabClosing on TabsBloc {
  /// Pure dirtiness check for CloseSavedTabs (same class the widgets read via
  /// RepositoryProvider — const, no state).
  static const TabDirtyChecker _dirtyChecker = TabDirtyChecker();

  /// Push a just-closed tab (with its stored strip position). Dirty tabs
  /// closed via DISCARD arrive with their dirty content — pushed as-is; that
  /// is the point. isSending is sanitized: no request survives the close.
  void _pushClosedTab(
    HttpRequestTabEntity tab,
    String panelId,
    int stripIndex,
  ) {
    _lastEdit.remove(tab.tabId);
    _recent.remove(tab.tabId);
    if (tab.playground != null) return;
    _closedTabs.add((
      tab: tab.isSending ? tab.copyWith(isSending: false) : tab,
      panelId: panelId,
      stripIndex: stripIndex,
    ));
    if (_closedTabs.length > TabsBloc._closedTabsMax) {
      _closedTabs.removeAt(0);
    }
  }

  Future<void> _onRemoveTab(RemoveTab event, Emitter<TabsState> emit) async {
    final detached = _detachTab(event.tabId);
    if (detached == null) return;
    _requests.cancelAndFinish(event.tabId);
    final updated = detached.source;
    _pushClosedTab(detached.tab, updated.id, detached.index);
    emit(state.withPanel(updated));
    await _writes.deleteTabs([event.tabId]);
    await _writes.putLivePanel(updated);
  }

  Future<void> _onCloseRelated(
    CloseRelatedTabs event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.isEmpty) return;
    final panel = _activePanel;
    final ids = event.targets(panel.tabs);
    if (ids.isEmpty &&
        (event is! CloseOtherTabs || panel.tabs.byId(event.tabId) == null)) {
      return;
    }
    await _closeTabs(panel, ids, emit, anchor: event);
  }

  Future<void> _onCloseSavedTabs(
    CloseSavedTabs event,
    Emitter<TabsState> emit,
  ) async {
    final panel = state.panels.byId(event.panelId);
    if (panel == null) return;
    final ids = {
      for (final tab in panel.tabs)
        if (!tab.isPinned &&
            !_dirtyChecker(tab: tab, savedConfigs: event.savedConfigs))
          tab.tabId,
    };
    if (ids.isNotEmpty) await _closeTabs(panel, ids, emit);
  }

  Future<void> _closeTabs(
    PanelEntity panel,
    Set<String> ids,
    Emitter<TabsState> emit, {
    CloseRelatedTabs? anchor,
  }) async {
    final kept = <HttpRequestTabEntity>[];
    for (final (index, tab) in panel.tabs.indexed) {
      if (ids.contains(tab.tabId)) {
        _pushClosedTab(tab, panel.id, index);
        _requests.cancelAndFinish(tab.tabId);
      } else {
        kept.add(tab);
      }
    }
    // Close Others always activates the anchor. Directional closes preserve a
    // surviving selection, and Close Saved can leave the panel empty.
    final active = switch (anchor) {
      CloseOtherTabs() => anchor.tabId,
      _ when !ids.contains(panel.activeTabId) => panel.activeTabId,
      CloseTabsToTheRight() => kept.last.tabId,
      CloseTabsToTheLeft() => anchor.tabId,
      null => kept.firstOrNull?.tabId ?? '',
    };
    if (ids.isEmpty && active == panel.activeTabId) return;
    final updated = panel.copyWith(tabs: kept, activeTabId: active);
    emit(state.withPanel(updated));
    if (ids.isNotEmpty) {
      await _writes.deleteTabs(ids.toList());
    }
    await _writes.putLivePanel(updated);
  }

  /// Pop the reopen stack: restore into the original panel if it still
  /// exists, else the active panel; clamp the stored index; make it the
  /// active tab AND activate the owning panel (a reopen the user can't see
  /// isn't a reopen). Linked-node dedup mirrors _onAddTab. Empty stack is a
  /// bloc no-op — the dispatcher (MainScreen action / menu enablement)
  /// handles the "Nothing to reopen" surface; no Flutter imports here.
  Future<void> _onReopenClosedTab(
    ReopenClosedTab event,
    Emitter<TabsState> emit,
  ) async {
    if (_closedTabs.isEmpty || state.panels.isEmpty) return;
    final record = _closedTabs.removeLast();

    // A discarded version with distinct edits must be reopened separately.
    final existing = _linkedPanel(
      record.tab.collectionNodeId,
      matching: record.tab.config,
    );
    if (existing != null) return await _activateLinked(existing, emit);

    final target = state.panels.byId(record.panelId) ?? _activePanel;
    final boundary = _pinCount(target.tabs);
    final index = record.tab.isPinned
        ? record.stripIndex.clamp(0, boundary)
        : record.stripIndex.clamp(boundary, target.tabs.length);
    final tabs = [...target.tabs]..insert(index, record.tab);
    final updated = target.copyWith(tabs: tabs, activeTabId: record.tab.tabId);
    emit(state.withPanel(updated, activate: true));
    await _writes.putTab(record.tab);
    await _writes.putLivePanel(updated);
    await _writes.saveMeta();
  }
}
