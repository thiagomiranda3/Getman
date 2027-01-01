// An open menu or held button still belongs to the response on which the
// action started. Avoid comparing large bodies or retaining whole tabs.
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';

typedef ResponseActionTarget = ({
  String tabId,
  Object? opening,
  String? entry,
  ObjectKey response,
});

ResponseActionTarget responseActionTarget(TabsState state, String tabId) {
  final tab = state.tabs.byId(tabId);
  return (
    tabId: tabId,
    opening: state.openings[tabId],
    entry: tab?.viewedHistoryEntryId ?? tab?.responseHistory.firstOrNull?.id,
    response: ObjectKey(tab?.response),
  );
}

extension CurrentResponseAction on ResponseActionTarget {
  HttpResponseEntity? get value => response.value as HttpResponseEntity?;

  // A press can reach a visible split pane before it gains focus.
  bool isCurrent(TabsState state) =>
      (state.activeTab?.tabId == tabId ||
          state.splitLeftId == tabId ||
          state.splitRightId == tabId) &&
      this == responseActionTarget(state, tabId);
}
