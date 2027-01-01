// Tab context menu, including confirmation and the move-to-panel submenu.
// Popups are built on demand against the live tab and collection baseline.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/action_menu_item.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/request_time_machine.dart';
import 'package:getman/features/tabs/presentation/widgets/revert_tab_button.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_close_review.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_groups.dart';
import 'package:getman/l10n/l10n.dart';

void showRequestTabMenu(
  BuildContext context,
  Offset position,
  String tabId,
  VoidCallback close,
) {
  final tabs = context.read<TabsBloc>();
  final tab = tabs.state.tabs.byId(tabId);
  if (tab == null) return;
  final s = context.l10n;
  final saved = context
      .read<CollectionsBloc>()
      .state
      .configById[tab.collectionNodeId];
  final split = tabs.state.isSplit;

  void afterDismiss(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) action();
    });
  }

  _showMenu(context, position, [
    ..._closeActions(context, tabId, close),
    const PopupMenuDivider(),
    if (tab.playground == null) ...[
      if (context.read<EditorLibraryCubit?>() != null)
        _item(
          context,
          Icons.folder_copy_outlined,
          s.workGroups,
          () => unawaited(showTabGroups(context, tabId)),
        ),
      _item(
        context,
        Icons.science_outlined,
        s.playground,
        () => tabs.add(StartPlayground(tabId)),
      ),
      _item(
        context,
        Icons.history,
        s.timeMachine,
        () => unawaited(RequestTimeMachine.show(context, tabId)),
      ),
    ],
    _item(
      context,
      Icons.push_pin_outlined,
      tab.isPinned ? s.unpinTab : s.pinTab,
      () => tabs.add(ToggleTabPin(tabId)),
    ),
    if (!context.isPhone && tabs.state.tabs.length > 1)
      _item(
        context,
        Icons.vertical_split_outlined,
        split ? s.closeSplit : s.splitView,
        () => tabs.add(SetSplitView(tabs.state.isSplit ? null : tabId)),
      ),
    _item(context, Icons.copy, s.duplicate, () {
      tabs.add(DuplicateTab(tabId));
      showAppSnackBar(context, s.duplicated, routine: true);
    }),
    _item(context, Icons.link, s.copyUrl, () {
      unawaited(
        copyAppText(context, tab.config.url, confirmation: s.urlCopied),
      );
    }),
    if (saved != null && saved != tab.config)
      _item(
        context,
        Icons.settings_backup_restore,
        s.revertChanges,
        () => afterDismiss(() => confirmTabRevert(context, tabId, saved)),
        key: const ValueKey('tab_context_revert'),
      ),
    if (tabs.state.panels.length > 1)
      _item(
        context,
        Icons.drive_file_move_outline,
        s.movePanel,
        () => afterDismiss(() => _moveMenu(context, position, tabId)),
        key: const ValueKey('tab_context_move_to_panel'),
      ),
  ]);
}

List<PopupMenuEntry<void>> _closeActions(
  BuildContext context,
  String id,
  VoidCallback close,
) {
  final s = context.l10n;
  final tabs = context.read<TabsBloc>();
  return [
    _item(context, Icons.close, s.close, close),
    _item(
      context,
      Icons.tab_unselected,
      s.closeOthers,
      () => _bulkClose(context, CloseOtherTabs(id)),
    ),
    _item(
      context,
      Icons.keyboard_double_arrow_left,
      s.closeLeft,
      () => _bulkClose(context, CloseTabsToTheLeft(id)),
    ),
    _item(
      context,
      Icons.keyboard_double_arrow_right,
      s.closeRight,
      () => _bulkClose(context, CloseTabsToTheRight(id)),
    ),
    _item(
      context,
      Icons.done_all,
      s.closeSaved,
      () => unawaited(_closeSavedTabs(context)),
      key: const ValueKey('tab_context_close_saved'),
    ),
    _item(
      context,
      Icons.restore_page_outlined,
      s.reopen,
      () => tabs.add(const ReopenClosedTab()),
      key: const ValueKey('tab_context_reopen_closed'),
      enabled: tabs.canReopenClosedTab,
    ),
  ];
}

Future<void> _closeSavedTabs(BuildContext context) async {
  final tabs = context.read<TabsBloc>();
  final panel = tabs.state.activePanel;
  if (panel == null) return;
  final collections = context.read<CollectionsBloc>();
  final saved = collections.state.configById;
  final pending = collections.unconfirmedRequestIds;
  final ids = {
    for (final tab in panel.tabs)
      if (!tab.isPinned &&
          pending.contains(tab.collectionNodeId) &&
          saved[tab.collectionNodeId] == tab.config)
        tab.collectionNodeId!,
  };
  if (ids.isEmpty) {
    tabs.add(CloseSavedTabs(panelId: panel.id, savedConfigs: saved));
    return;
  }
  // Keep failures open alongside dirty tabs. A later selection or newly
  // opened editor was never a target of this command.
  await collections.confirmRequestSaves(ids);
  if (tabs.isClosed || collections.isClosed) return;
  final remaining = collections.unconfirmedRequestIds;
  final current = collections.state.configById;
  final selected = tabs.state.activeTab?.tabId;
  final keep = selected == panel.activeTabId ? null : selected;
  tabs.add(
    CloseSavedTabs(
      panelId: panel.id,
      savedConfigs: saved,
      approvedConfigs: {
        for (final tab in panel.tabs)
          if (!tab.isPinned &&
              tab.tabId != keep &&
              !remaining.contains(tab.collectionNodeId) &&
              current[tab.collectionNodeId] == saved[tab.collectionNodeId])
            tab.tabId: tab.config,
      },
    ),
  );
}

void _bulkClose(BuildContext context, CloseRelatedTabs event) {
  final tabsBloc = context.read<TabsBloc>();
  final panel = tabsBloc.state.activePanel;
  if (panel == null || panel.tabs.byId(event.tabId) == null) return;
  final review = TabCloseReview(context, panel, group: event);
  Future<void> close() async {
    if (await review.canClose() && !tabsBloc.isClosed) {
      tabsBloc.add(event.approved(review.plan));
    }
  }

  final dirtyCount = review.dirtyCount;
  if (dirtyCount == 0) {
    unawaited(close());
    return;
  }
  // showMenu closes this menu's route before onTap returns; defer to the
  // next frame so the dialog opens after the menu route is fully dismissed
  // (same pattern as the MOVE TO PANEL submenu below).
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    unawaited(
      ConfirmDialog.show(
        context,
        title: context.l10n.unsaved,
        message: dirtyCount == 1
            ? context.l10n.dirtyTab
            : context.l10n.dirtyTabs(dirtyCount),
        confirmLabel: context.l10n.closeAnyway,
        onConfirm: () => unawaited(close()),
      ),
    );
  });
}

void _moveMenu(BuildContext context, Offset position, String id) {
  final tabs = context.read<TabsBloc>();
  _showMenu(context, position, [
    for (final panel in tabs.state.panels)
      if (panel.tabs.byId(id) == null)
        _item(
          context,
          Icons.dashboard_customize_outlined,
          panel.name.toUpperCase(),
          () => tabs.add(MoveTabToPanel(id, panel.id)),
          key: ValueKey('tab_move_to_panel_${panel.id}'),
        ),
    _item(
      context,
      Icons.add,
      context.l10n.newPanelMenu,
      () => tabs.add(MoveTabToNewPanel(id)),
      key: const ValueKey('tab_move_to_new_panel'),
    ),
  ]);
}

PopupMenuItem<void> _item(
  BuildContext context,
  IconData icon,
  String label,
  VoidCallback onTap, {
  Key? key,
  bool enabled = true,
}) => PopupMenuItem<void>(
  key: key,
  enabled: enabled,
  onTap: onTap,
  child: actionMenuLabel(context, label, icon, enabled: enabled),
);

void _showMenu(
  BuildContext context,
  Offset position,
  List<PopupMenuEntry<void>> items,
) {
  final theme = Theme.of(context);
  final layout = context.appLayout;
  unawaited(
    showMenu<void>(
      context: context,
      position: actionMenuPosition(context, position),
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(context.appShape.panelRadius),
        side: BorderSide(color: theme.dividerColor, width: layout.borderThick),
      ),
      elevation: 0,

      items: items,
    ),
  );
}
