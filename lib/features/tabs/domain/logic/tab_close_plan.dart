// One selection rule for the menu's dirty warning and the actual close.
// Preserve original positions so reopen restores tabs in visual order.
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';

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
