// Shell shortcuts live below the Navigator, outside modal routes. Always
// read the latest active tab when invoking an action, including two chords
// in the same frame. RequestView can override Save when it owns focus.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/navigation/url_focus_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/command_palette/presentation/widgets/command_palette.dart';
import 'package:getman/features/environments/presentation/widgets/quick_env_switcher.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/home/presentation/widgets/shortcuts_help_dialog.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/features/tabs/presentation/widgets/save_all_coordinator.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_groups.dart';
import 'package:getman/l10n/l10n.dart';

Future<bool> confirmTabClose(BuildContext context, String tabId) async {
  final tabs = context.read<TabsBloc>();
  final tab = tabs.state.tabs.byId(tabId);
  if (tab == null) return false;
  final revision = tabs.openRevision(tab);
  final collections = context.read<CollectionsBloc>();
  final id = tab.collectionNodeId;
  final dirty = context.read<TabDirtyChecker>()(
    tab: tab,
    savedConfigs: collections.state.configById,
  );
  bool unchanged() {
    final live = tabs.state.findTab(tabId);
    return live != null &&
        live.config == tab.config &&
        tabs.openRevision(live) == revision;
  }

  if (!dirty) {
    if (id == null || !collections.unconfirmedRequestIds.contains(id)) {
      return true;
    }
    // A failure during close leaves the tab open. A fresh explicit close
    // can still discard it via the usual unsaved-changes confirmation.
    if (!collections.state.saveFailed) {
      return await collections.confirmRequestSaves({id}) &&
          unchanged() &&
          collections.state.configById[id] == tab.config;
    }
  }
  var confirmed = false;
  await ConfirmDialog.show(
    context,
    title: context.l10n.unsaved,
    message: context.l10n.closeWarning,
    confirmLabel: context.l10n.closeAnyway,
    onConfirm: () => confirmed = true,
  );
  return confirmed && unchanged();
}

class MainScreenActions extends StatefulWidget {
  const new({required this.child, super.key});
  final Widget child;
  @override
  State<MainScreenActions> createState() => _MainScreenActionsState();
}

class _MainScreenActionsState extends State<MainScreenActions> {
  final _quick = QuickSwitcher();
  final FocusNode _mainFocusNode = FocusNode();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _mainFocusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _quick.dispose();
    _mainFocusNode.dispose();
    super.dispose();
  }

  TabsBloc get _tabs => context.read<TabsBloc>();

  Future<void> _closeActive() async {
    final tabs = _tabs;
    final tab = tabs.state.activeTab;
    if (tab == null) return;
    final removal = RemoveTab(
      tab.tabId,
      approvedConfig: tab.config,
      approvedRevision: tabs.openRevision(tab),
    );
    if (await confirmTabClose(context, tab.tabId) &&
        mounted &&
        !tabs.isClosed &&
        identical(tabs, _tabs)) {
      tabs.add(removal);
    }
  }

  void _reopen() {
    if (_tabs.canReopenClosedTab) {
      _tabs.add(const ReopenClosedTab());
    } else {
      showAppSnackBar(context, context.l10n.nothingToReopen, routine: true);
    }
  }

  void _cyclePanel(int direction) {
    final s = _tabs.state;
    if (s.panels.length < 2) return;
    final i = s.panels.indexWhere((p) => p.id == s.activePanelId);
    _jumpPanel((i + direction) % s.panels.length);
  }

  void _jumpPanel(int index) {
    final panels = _tabs.state.panels;
    if (index >= 0 && index < panels.length) {
      _tabs.add(SetActivePanel(panels[index].id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final actions = <Type, Action<Intent>>{};
    void bind<T extends Intent>(void Function(T) run) {
      actions[T] = CallbackAction<T>(
        onInvoke: (intent) {
          run(intent);
          return null;
        },
      );
    }

    bind<NewTabIntent>((_) => _tabs.add(const AddTab()));
    bind<CloseTabIntent>((_) => unawaited(_closeActive()));
    bind<ReopenClosedTabIntent>((_) => _reopen());
    bind<SaveAllTabsIntent>((_) => saveAllTabs(context));
    bind<SaveRequestIntent>((_) {
      final tab = _tabs.state.activeTab;
      if (tab != null) saveFromShell(context, tab);
    });
    bind<SendRequestIntent>((_) {
      final tab = _tabs.state.activeTab;
      if (tab != null) dispatchPreflight(context, tab.tabId);
    });
    bind<FocusUrlIntent>((_) {
      final tab = _tabs.state.activeTab;
      if (tab != null) context.read<UrlFocusRegistry>().focus(tab.tabId);
    });
    bind<NextTabIntent>((_) => _quick.step(context, 1));
    bind<PrevTabIntent>((_) => _quick.step(context, -1));
    bind<JumpToTabIntent>((intent) => _tabs.add(SetActiveIndex(intent.index)));
    bind<NewPanelIntent>((_) => _tabs.add(const AddPanel()));
    bind<NextPanelIntent>((_) => _cyclePanel(1));
    bind<PrevPanelIntent>((_) => _cyclePanel(-1));
    bind<JumpToPanelIntent>((intent) => _jumpPanel(intent.panelIndex));
    bind<CommandPaletteIntent>(
      (_) => unawaited(CommandPalette.show(_mainFocusNode.context ?? context)),
    );
    bind<SwitchEnvironmentIntent>(
      (_) => unawaited(QuickEnvSwitcher.show(context)),
    );
    bind<ShowShortcutsIntent>(
      (_) => unawaited(ShortcutsHelpDialog.show(context)),
    );
    return Actions(
      actions: actions,
      child: Focus(focusNode: _mainFocusNode, child: widget.child),
    );
  }
}
