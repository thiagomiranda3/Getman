// A CONNECT press belongs to a visible tab opening and protocol. Store only
// their identities so edits stay live and neither callbacks nor connection
// events keep an earlier body, response or widget tree alive.
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';

typedef ConnectionActionTarget = ({
  String panelId,
  String tabId,
  Object opening,
  RequestKind kind,
});

ConnectionActionTarget? connectionActionTarget(TabsState state, String tabId) {
  // A split pane can receive a press before it becomes the active side.
  final active = state.activeTab;
  final focused = active?.tabId == tabId;
  if (!focused && state.splitLeftId != tabId && state.splitRightId != tabId) {
    return null;
  }
  final opening = state.openings[tabId];
  final tab = focused ? active : state.tabs.byId(tabId);
  if (opening == null || tab == null) return null;
  return (
    panelId: state.activePanelId,
    tabId: tabId,
    opening: opening,
    kind: tab.config.kind,
  );
}

extension CurrentConnectionAction on ConnectionActionTarget {
  HttpRequestConfigEntity? currentConfig(TabsState state) =>
      this == connectionActionTarget(state, tabId)
      ? state.tabs.byId(tabId)?.config
      : null;

  // Between enqueue and the transport opening, closing the tab or changing
  // protocol still revokes the action. Changing focus or moving the same
  // tab after a deliberate press does not.
  bool Function() canOpen(TabsBloc tabs) =>
      () =>
          !tabs.isClosed &&
          identical(tabs.state.openings[tabId], opening) &&
          tabs.state.findTab(tabId)?.config.kind == kind;
}
