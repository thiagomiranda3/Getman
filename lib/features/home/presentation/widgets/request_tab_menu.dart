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
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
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
  final origin = tabs.state.actionOrigin(tab);
  final url = tab.config.url;
  final s = context.l10n;
  final saved = context
      .read<CollectionsBloc>()
      .state
      .configById[tab.collectionNodeId];
  final split = tabs.state.isSplit;
  final revert = tabRevertAction(context, tab, saved);

  void afterDismiss(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted && tabs.state.showsTabAction(tabId, origin)) action();
    });
  }

  _showMenu(context, position, tabId, origin, [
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
      () => tabs.add(ToggleTabPin(tabId, origin: origin)),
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
      unawaited(copyAppText(context, url, confirmation: s.urlCopied));
    }),
    if (revert != null)
      _item(
        context,
        Icons.settings_backup_restore,
        s.revertChanges,
        () => afterDismiss(revert),
        key: const ValueKey('tab_context_revert'),
      ),
    if (tabs.state.panels.length > 1)
      _item(
        context,
        Icons.drive_file_move_outline,
        s.movePanel,
        () => afterDismiss(() => _moveMenu(context, position, tabId, origin)),
        key: const ValueKey('tab_context_move_to_panel'),
      ),
  ]);
}

List<PopupMenuEntry<VoidCallback>> _closeActions(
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
  final dirty = context.read<TabDirtyChecker>();
  final workspace = collections.state.workspaceOpening;
  final saved = collections.state.configById;
  // Even without a pending write, an edit or a new tab can already be
  // queued ahead of the close. Keep only the reviewed request identities.
  final reviewed = {
    for (final tab in panel.tabs)
      if (!tab.isPinned && !dirty(tab: tab, savedConfigs: saved))
        tabs.openRevision(tab),
  };
  if (reviewed.isEmpty) return;
  final close = CloseSavedTabs(
    panelId: panel.id,
    savedConfigs: saved,
    selection: (tabId: panel.activeTabId, visit: tabs.state.selectionRevision),
    readConfirmed: () {
      if (collections.isClosed) return const {};
      final current = collections.state;
      final sameWorkspace = identical(current.workspaceOpening, workspace);
      final remaining = collections.unconfirmedRequestIds;
      return {
        for (final target in reviewed)
          if (target.nodeId == null ||
              sameWorkspace &&
                  !remaining.contains(target.nodeId) &&
                  current.configById[target.nodeId] == saved[target.nodeId])
            target,
      };
    },
  );
  final pending = collections.unconfirmedRequestIds;
  final ids = {
    for (final target in reviewed)
      if (pending.contains(target.nodeId)) target.nodeId!,
  };
  if (ids.isNotEmpty) await collections.confirmRequestSaves(ids);
  if (!tabs.isClosed && !collections.isClosed) tabs.add(close);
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

void _moveMenu(
  BuildContext context,
  Offset position,
  String id,
  TabActionOrigin origin,
) {
  final tabs = context.read<TabsBloc>();
  _showMenu(context, position, id, origin, [
    for (final panel in tabs.state.panels)
      if (panel.tabs.byId(id) == null)
        _item(
          context,
          Icons.dashboard_customize_outlined,
          panel.name.toUpperCase(),
          () => tabs.add(MoveTabToPanel(id, panel.id, origin: origin)),
          key: ValueKey('tab_move_to_panel_${panel.id}'),
        ),
    _item(
      context,
      Icons.add,
      context.l10n.newPanelMenu,
      () => tabs.add(MoveTabToNewPanel(id, origin: origin)),
      key: const ValueKey('tab_move_to_new_panel'),
    ),
  ]);
}

PopupMenuItem<VoidCallback> _item(
  BuildContext context,
  IconData icon,
  String label,
  VoidCallback onTap, {
  Key? key,
  bool enabled = true,
}) => PopupMenuItem<VoidCallback>(
  key: key,
  enabled: enabled,
  value: onTap,
  child: actionMenuLabel(context, label, icon, enabled: enabled),
);

void _showMenu(
  BuildContext context,
  Offset position,
  String id,
  TabActionOrigin origin,
  List<PopupMenuEntry<VoidCallback>> items,
) {
  final tabs = context.read<TabsBloc>();
  final theme = Theme.of(context);
  final layout = context.appLayout;
  final selection = showMenu<VoidCallback>(
    context: context,
    position: actionMenuPosition(context, position),
    color: theme.colorScheme.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(context.appShape.panelRadius),
      side: BorderSide(color: theme.dividerColor, width: layout.borderThick),
    ),
    elevation: 0,
    items: items,
  );
  // The route outlives the chip that opened it. Only run the selected
  // callback if it still belongs to the painted button.
  unawaited(
    selection.then((action) {
      if (context.mounted &&
          action != null &&
          tabs.state.showsTabAction(id, origin)) {
        action();
      }
    }),
  );
}
