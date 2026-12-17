// Projection invariants when an async response arrives in another panel.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';

void main() {
  HttpRequestTabEntity tab(String id) => HttpRequestTabEntity(
    tabId: id,
    config: HttpRequestConfigEntity(id: id),
  );
  final first = PanelEntity(
    id: 'a',
    name: 'First',
    tabs: [tab('left'), tab('right')],
    activeTabId: 'right',
  );
  final other = PanelEntity(
    id: 'b',
    name: 'Other',
    tabs: [tab('hidden')],
    activeTabId: 'hidden',
  );
  final split = const TabsState()
      .withPanels([first, other], first.id)
      .copyWith(splitLeftId: 'left', splitRightId: 'right');

  test('a background edit preserves the active list and split', () {
    final sending = other.tabs.single.copyWith(isSending: true);
    final result = split.withTab(sending);
    expect(result.tabs, same(split.tabs));
    expect(result.activePanel, same(first));
    expect(result.activeTab?.tabId, 'right');
    expect(result.splitLeftId, 'left');
    expect(result.splitRightId, 'right');
    expect(result.findTab('hidden'), same(sending));
    expect(other.tabs.single.isSending, isFalse);
    expect(result.withTab(tab('gone')), same(result));
  });

  test(
    'an active edit updates both views without changing the selected side',
    () {
      final updated = first.tabs.first.copyWith(isPinned: true);
      final result = split.withTab(updated);
      expect(result.tabs, same(result.activePanel!.tabs));
      expect(result.tabs.first, same(updated));
      expect(result.panels.last, same(other));
      expect(result.activeIndex, 1);
      expect(result.splitRightId, 'right');
      expect(result.withPanel(other, activate: true).isSplit, isFalse);
    },
  );
}
