// TabsBloc state: all panels plus a derived view (tabs/activeIndex) of the
// active panel. Structural changes recompute the projection. Editors read
// state.tabs/state.activeIndex unchanged regardless of panel structure.
import 'package:equatable/equatable.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';

class TabsState extends Equatable {
  const new({
    this.panels = const [],
    this.activePanelId = '',
    this.tabs = const [],
    this.activeIndex = 0,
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

  PanelEntity? get activePanel => panels.byId(activePanelId);

  @override
  List<Object?> get props => [
    panels,
    activePanelId,
    tabs,
    activeIndex,
    isLoading,
    saveFailed,
    splitLeftId,
    splitRightId,
  ];

  TabsState copyWith({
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
    return TabsState(
      splitLeftId: clearSplit ? null : splitLeftId ?? this.splitLeftId,
      splitRightId: clearSplit ? null : splitRightId ?? this.splitRightId,
      panels: panels ?? this.panels,
      activePanelId: activePanelId ?? this.activePanelId,
      tabs: tabs ?? this.tabs,
      activeIndex: activeIndex ?? this.activeIndex,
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

  /// Recompute the derived active-panel view (tabs/activeIndex) from panels.
  TabsState withPanels(
    List<PanelEntity> panels,
    String activePanelId, {
    bool? isLoading,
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
    return TabsState(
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
