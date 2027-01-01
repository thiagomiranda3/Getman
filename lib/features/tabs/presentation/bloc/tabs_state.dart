// TabsBloc state: all panels plus a derived view (tabs/activeIndex) of the
// active panel. Structural changes recompute the projection. Editors read
// state.tabs/state.activeIndex unchanged regardless of panel structure.
import 'dart:collection';

import 'package:equatable/equatable.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';

// A request edit survives focus and response changes. Saving as a new
// request can change its identity without advancing the revision.
typedef RequestDraft = ({
  String panelId,
  String tabId,
  String requestId,
  int revision,
  int visit,
});

// What a tab control meant when it was painted. Keep only the action
// identity, never the response, history or a previous TabsState.
typedef TabActionOrigin = ({String panelId, Object? opening, bool pinned});

// A panel can be empty. Bind a name or close prompt to its own workspace
// opening without keeping the panel's tabs or depending on the selection.
typedef PanelActionOrigin = ({String id, String name, Object opening});

class TabsState extends Equatable {
  const new({
    this.panels = const [],
    this.activePanelId = '',
    this.tabs = const [],
    this.activeIndex = 0,
    this.selectionRevision = 0,
    this.workspaceOpening = const Object(),
    this.openings = const {},
    this.isLoading = false,
    this.saveFailed = false,
    this.splitLeftId,
    this.splitRightId,
  });

  /// All panels, in display order. Invariant: non-empty once loaded.
  final List<PanelEntity> panels;

  /// Id of the active panel (its tabs are surfaced as [tabs]/[activeIndex]).
  final String activePanelId;

  /// The ACTIVE panel's tabs — refreshed on structural changes so widgets
  /// (and their buildWhen selectors) keep reading `state.tabs` unchanged.
  final List<HttpRequestTabEntity> tabs;

  /// Index of the active panel's active tab within [tabs].
  final int activeIndex;

  /// A selection is continuous across response updates and tab reorders.
  /// Leaving and returning to the same tab starts a different visit.
  final int selectionRevision;

  /// Renewed on a successful load, even if every panel is empty and has
  /// exactly the same id. Ordinary panel and tab edits keep this identity.
  final Object workspaceOpening;

  /// One session-only token per live tab. A close and reopen can restore
  /// exactly the same tab id and request revision but never this identity.
  final Map<String, Object> openings;

  final bool isLoading;

  /// A local read or write failed. Clear only after a successful retry.
  final bool saveFailed;

  /// Even an empty workspace has a panel after a successful read.
  bool get workspaceUnread => panels.isEmpty && saveFailed;

  final String? splitLeftId;
  final String? splitRightId;
  bool get isSplit => splitRightId != null;

  HttpRequestTabEntity? get activeTab =>
      activeIndex >= 0 && activeIndex < tabs.length ? tabs[activeIndex] : null;

  RequestDraft? get activeDraft {
    final tab = activeTab;
    if (tab == null) return null;
    return (
      panelId: activePanelId,
      tabId: tab.tabId,
      requestId: tab.config.id,
      revision: tab.requestRevision,
      visit: selectionRevision,
    );
  }

  PanelEntity? get activePanel => panels.byId(activePanelId);

  PanelActionOrigin panelOrigin(PanelEntity panel) =>
      (id: panel.id, name: panel.name, opening: workspaceOpening);

  bool showsPanelAction(PanelActionOrigin origin) =>
      !isLoading &&
      identical(workspaceOpening, origin.opening) &&
      panels.byId(origin.id)?.name == origin.name;

  TabActionOrigin actionOrigin(HttpRequestTabEntity tab) => (
    panelId: activePanelId,
    opening: openings[tab.tabId],
    pinned: tab.isPinned,
  );

  bool showsTabAction(String tabId, TabActionOrigin origin) =>
      activePanelId == origin.panelId &&
      identical(openings[tabId], origin.opening) &&
      tabs.byId(tabId)?.isPinned == origin.pinned;

  @override
  List<Object?> get props => [
    panels,
    activePanelId,
    tabs,
    activeIndex,
    selectionRevision,
    workspaceOpening,
    openings,
    isLoading,
    saveFailed,
    splitLeftId,
    splitRightId,
  ];

  TabsState copyWith({
    Object? workspaceOpening,
    Map<String, Object>? openings,
    List<PanelEntity>? panels,
    String? activePanelId,
    List<HttpRequestTabEntity>? tabs,
    int? activeIndex,
    bool? isLoading,
    bool? saveFailed,
    String? splitLeftId,
    String? splitRightId,
    bool clearSplit = false,
  }) {
    final nextTabs = tabs ?? this.tabs;
    final nextIndex = activeIndex ?? this.activeIndex;
    final nextPanel = activePanelId ?? this.activePanelId;
    final nextId = nextIndex >= 0 && nextIndex < nextTabs.length
        ? nextTabs[nextIndex].tabId
        : null;
    final stays = nextPanel == this.activePanelId && nextId == activeTab?.tabId;
    return TabsState(
      workspaceOpening: workspaceOpening ?? this.workspaceOpening,
      openings: openings ?? this.openings,
      selectionRevision: stays ? selectionRevision : selectionRevision + 1,
      splitLeftId: clearSplit ? null : splitLeftId ?? this.splitLeftId,
      splitRightId: clearSplit ? null : splitRightId ?? this.splitRightId,
      panels: panels ?? this.panels,
      activePanelId: nextPanel,
      tabs: nextTabs,
      activeIndex: nextIndex,
      isLoading: isLoading ?? this.isLoading,
      saveFailed: saveFailed ?? this.saveFailed,
    );
  }
}

/// All structural changes refresh the active panel projection and split.
extension TabTransitions on TabsState {
  HttpRequestTabEntity? findTab(String id) {
    for (final panel in panels) {
      final tab = panel.tabs.byId(id);
      if (tab != null) return tab;
    }
    return null;
  }

  TabsState withPanel(PanelEntity panel, {bool activate = false}) {
    final updated = replacePanel(panels, panel);
    return withPanels(updated, activate ? panel.id : activePanelId);
  }

  TabsState withTab(
    HttpRequestTabEntity replacement, {
    bool relinking = false,
  }) {
    for (final (panelIndex, panel) in panels.indexed) {
      final i = panel.tabs.indexWhere((t) => t.tabId == replacement.tabId);
      if (i < 0) continue;
      final tabs = [...panel.tabs];
      // Resolve against the live revision. Several queued edits can share
      // the same initial tab snapshot.
      final before = tabs[i];
      // A copy has its own journal and trust ID, but unchanged request data.
      tabs[i] = relinking || before.config == replacement.config
          ? replacement
          : replacement.copyWith(requestRevision: before.requestRevision + 1);
      final updated = [...panels];
      updated[panelIndex] = panel.copyWith(tabs: tabs);
      // A content edit cannot change order, active index, or split membership.
      return copyWith(
        panels: updated,
        tabs: panel.id == activePanelId ? tabs : this.tabs,
      );
    }
    return this;
  }

  /// Normal transitions add or remove tabs, or move the same tabs. Only
  /// [reload] replaces a workspace, even if its ids and counts are equal.
  /// Focus, reorder and move need only panel lengths, never a tab scan.
  Map<String, Object> _openingsFor(List<PanelEntity> next, bool reload) {
    if (!reload &&
        next.fold<int>(0, (sum, p) => sum + p.tabs.length) == openings.length) {
      return openings;
    }
    return UnmodifiableMapView({
      for (final panel in next)
        for (final tab in panel.tabs)
          tab.tabId: reload ? Object() : openings[tab.tabId] ?? Object(),
    });
  }

  /// Recompute the derived active-panel view (tabs/activeIndex) from panels.
  TabsState withPanels(
    List<PanelEntity> panels,
    String activePanelId, {
    bool? isLoading,
    bool reload = false,
  }) {
    final active =
        panels.byId(activePanelId) ?? (panels.isNotEmpty ? panels.first : null);
    final tabs = active?.tabs ?? const <HttpRequestTabEntity>[];
    final idx = active == null
        ? 0
        : tabs.indexWhere((t) => t.tabId == active.activeTabId);
    // Selecting another tab replaces only the focused side. Closing or
    // moving either member collapses the split without closing its sibling.
    var left = splitLeftId;
    var right = splitRightId;
    if (left == null ||
        right == null ||
        tabs.byId(left) == null ||
        tabs.byId(right) == null) {
      left = right = null;
    } else if (active?.activeTabId != left && active?.activeTabId != right) {
      if (activePanel?.activeTabId == right) {
        right = active?.activeTabId;
      } else {
        left = active?.activeTabId;
      }
    }
    return copyWith(
      workspaceOpening: reload ? Object() : workspaceOpening,
      openings: _openingsFor(panels, reload),
      clearSplit: left == null,
      splitLeftId: left,
      splitRightId: right,
      panels: panels,
      activePanelId: active?.id ?? '',
      tabs: tabs,
      activeIndex: idx < 0 ? 0 : idx,
      isLoading: isLoading ?? this.isLoading,
      saveFailed: saveFailed,
    );
  }
}

List<PanelEntity> replacePanel(
  List<PanelEntity> panels,
  PanelEntity replacement,
) {
  final i = panels.indexWhere((p) => p.id == replacement.id);
  if (i == -1) return panels;
  final copy = [...panels];
  copy[i] = replacement;
  return copy;
}
