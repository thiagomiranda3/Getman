// Share the menu's target selection with the close handler. A confirmation
// covers only the reviewed requests, regardless of response or focus changes.
import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';

class TabClosePlan extends Equatable {
  new(
    PanelEntity panel, {
    Set<String>? targets,
    Map<String, Object> openings = const {},
  }) : panelId = panel.id,
       _owners = Map.unmodifiable({
         for (final tab in panel.tabs)
           if (targets == null || targets.contains(tab.tabId))
             tab.tabId: (
               nodeId: tab.collectionNodeId,
               revision: tab.requestRevision,
               opening: openings[tab.tabId],
             ),
       }),
       requests = Map.unmodifiable({
         for (final tab in panel.tabs)
           if (targets == null || targets.contains(tab.tabId))
             tab.tabId: tab.config,
       });

  const new _(this.panelId, this.requests, this._owners);

  /// Saving a copy replaces only its local identity. Never approve any
  /// changes to the reviewed request data or to another tab in the panel.
  TabClosePlan withCopyId(String tabId, String configId, {String? nodeId}) {
    final previous = _owners[tabId]!;
    return TabClosePlan._(
      panelId,
      Map.unmodifiable({...requests, tabId: requests[tabId]!.withId(configId)}),
      Map.unmodifiable({
        ..._owners,
        tabId: (
          nodeId: nodeId ?? previous.nodeId,
          revision: previous.revision,
          opening: previous.opening,
        ),
      }),
    );
  }

  final String panelId;
  final Map<String, HttpRequestConfigEntity> requests;
  final Map<String, ({String? nodeId, int revision, Object? opening})> _owners;

  /// Recalculate the target ids at the point of use. A reorder is harmless
  /// unless it changes who falls on the selected side of the anchor.
  bool matches(
    PanelEntity panel, {
    Set<String>? targets,
    Map<String, Object> openings = const {},
  }) {
    if (panel.id != panelId ||
        (targets?.length ?? panel.tabs.length) != requests.length) {
      return false;
    }
    for (final tab in panel.tabs) {
      if (targets != null && !targets.contains(tab.tabId)) continue;
      final owner = _owners[tab.tabId];
      if (owner == null ||
          owner.nodeId != tab.collectionNodeId ||
          owner.revision != tab.requestRevision ||
          owner.opening != null && owner.opening != openings[tab.tabId] ||
          requests[tab.tabId] != tab.config) {
        return false;
      }
    }
    return true;
  }

  @override
  List<Object?> get props => [panelId, requests, _owners];
}

enum TabCloseScope { others, left, right }

Set<String> relatedTabIds(
  List<HttpRequestTabEntity> tabs,
  String tabId,
  TabCloseScope scope,
) {
  final anchor = tabs.indexWhere((t) => t.tabId == tabId);
  if (anchor < 0) return const {};
  return {
    for (final (index, tab) in tabs.indexed)
      if (!tab.isPinned &&
          switch (scope) {
            TabCloseScope.others => index != anchor,
            TabCloseScope.left => index < anchor,
            TabCloseScope.right => index > anchor,
          })
        tab.tabId,
  };
}
