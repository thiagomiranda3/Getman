// App shell: split-pane (side menu + tab strip + content) on desktop, drawer
// nav on compact layouts. Hosts every tab/panel keyboard Action — including
// NewTabIntent, moved here from the root Actions in main.dart (see the D8
// comment below) — plus the dialog-openers CommandPaletteIntent /
// SwitchEnvironmentIntent, EXCEPT BeautifyJsonIntent (it needs RequestView's
// body editor). SaveRequestIntent is hosted BOTH here (fallback when focus is
// outside the RequestView subtree — K2) and in RequestView, whose nearer
// handler wins while focus is inside the tab. Also hosts
// ReopenClosedTabIntent (checks TabsBloc.canReopenClosedTab, showing a
// 'Nothing to reopen' snackbar on an empty stack) and SaveAllTabsIntent
// (delegates to the saveAllTabs coordinator). Index-reading intents live-read
// TabsBloc state at press time — never the builder snapshot (K4).
// This class sits below MaterialApp + the router's
// Navigator, which dialog-opening actions need for showDialog to find
// MaterialLocalizations, and which keeps every shortcut here correctly dead
// while a modal dialog is up. `_buildTabBar` IS the desktop/tablet tab strip
// (each chip is a RequestTabChip); `TabChip` is the compact-layout stand-in.
// Also renders the auto-update gate (UpdateGate) as a Stack overlay.

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/navigation/url_focus_registry.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/ui/widgets/splitter.dart';
import 'package:getman/core/utils/request_variable_resolver.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/command_palette/presentation/widgets/command_palette.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/widgets/environment_selector.dart';
import 'package:getman/features/environments/presentation/widgets/quick_env_switcher.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/home/presentation/widgets/add_tab_button.dart';
import 'package:getman/features/home/presentation/widgets/empty_tabs_placeholder.dart';
import 'package:getman/features/home/presentation/widgets/request_tab_chip.dart';
import 'package:getman/features/home/presentation/widgets/shortcuts_help_dialog.dart';
import 'package:getman/features/home/presentation/widgets/side_menu.dart';
import 'package:getman/features/home/presentation/widgets/tab_chip.dart';
import 'package:getman/features/home/presentation/widgets/tab_content_stack.dart';
import 'package:getman/features/home/presentation/widgets/tab_strip_double_click.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_server_dialog.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/open_tabs_dropdown.dart';
import 'package:getman/features/tabs/presentation/widgets/panel_selector.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/features/tabs/presentation/widgets/save_all_coordinator.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_groups.dart';
import 'package:getman/features/updates/presentation/update_gate.dart';
import 'package:getman/l10n/l10n.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  double? _localSideMenuWidth;
  final _quick = QuickSwitcher();
  final FocusNode _mainFocusNode = FocusNode();
  final ScrollController _tabScrollController = ScrollController();

  /// The tab id last scrolled into view. Keyed on identity (not the bare
  /// index) so switching to a different panel whose active index happens to
  /// equal the previous panel's still scrolls — a different tab, same
  /// position, must not be treated as "no change" (D7).
  String? _lastActiveTabId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _mainFocusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _quick.dispose();
    _mainFocusNode.dispose();
    _tabScrollController.dispose();
    super.dispose();
  }

  void _ensureActiveTabVisible(
    int activeIndex,
    List<HttpRequestTabEntity> tabs,
    AppLayout layout,
  ) {
    if (activeIndex < 0 || activeIndex >= tabs.length) return;
    final activeTabId = tabs[activeIndex].tabId;
    if (activeTabId == _lastActiveTabId) return;
    _lastActiveTabId = activeTabId;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_tabScrollController.hasClients) return;
      final position = _tabScrollController.position;
      // Tab widths are variable (min 80/120, max 150/250). An average lets us
      // animate approximately into view without per-tab measurement.
      final avgTabWidth = layout.isCompact ? 115.0 : 185.0;
      final targetStart = activeIndex * avgTabWidth;
      final targetEnd = targetStart + avgTabWidth;
      final viewStart = position.pixels;
      final viewEnd = viewStart + position.viewportDimension;

      double? dest;
      if (targetStart < viewStart) {
        dest = targetStart;
      } else if (targetEnd > viewEnd) {
        dest = targetEnd - position.viewportDimension;
      }
      if (dest == null) return;
      unawaited(
        _tabScrollController.animateTo(
          dest.clamp(position.minScrollExtent, position.maxScrollExtent),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  void _handleTabBarPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (!_tabScrollController.hasClients) return;
    // Mouse-wheel delta is usually purely vertical on desktop; trackpads
    // already emit horizontal components. Combine both so a plain wheel
    // also scrolls the horizontal tab strip.
    final delta = event.scrollDelta.dx.abs() > event.scrollDelta.dy.abs()
        ? event.scrollDelta.dx
        : event.scrollDelta.dy;
    if (delta == 0) return;
    final position = _tabScrollController.position;
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    _tabScrollController.jumpTo(target);
  }

  bool _isTabDirty(BuildContext context, String tabId) {
    final tab = context.read<TabsBloc>().state.tabs.byId(tabId);
    if (tab == null) return false;
    return context.read<TabDirtyChecker>()(
      tab: tab,
      savedConfigs: context.read<CollectionsBloc>().state.configById,
    );
  }

  Future<bool> _requestCloseConfirmation(
    BuildContext context,
    String tabId,
  ) async {
    final tab = context.read<TabsBloc>().state.tabs.byId(tabId);
    if (tab == null) return false;
    if (!_isTabDirty(context, tabId)) return true;

    final result = await showResponsiveDialog<bool>(
      context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        return ResponsiveDialogScaffold(
          title: Text(context.l10n.unsaved),
          content: Text(
            context.l10n.closeWarning,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(context.l10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(
                context.l10n.closeAnyway,
                style: TextStyle(
                  color: theme.colorScheme.error,
                  fontWeight: dialogContext.appTypography.titleWeight,
                ),
              ),
            ),
          ],
        );
      },
    );
    return result ?? false;
  }

  Future<void> _confirmAndClose(BuildContext context, String tabId) async {
    final tabsBloc = context.read<TabsBloc>();
    final confirmed = await _requestCloseConfirmation(context, tabId);
    if (!confirmed || !mounted) return;
    tabsBloc.add(RemoveTab(tabId));
  }

  /// Shell-level Cmd/Ctrl+S (K2): saves the active tab when focus is outside
  /// the RequestView subtree. Mirrors [planSaveAllTabs]'s single-tab
  /// semantics exactly — dirty-check via [TabDirtyChecker] first, then dirty
  /// + linked + node-still-exists → one [UpdateNodeRequest]; the snackbar
  /// texts ride [saveAllSnackBarMessage] so both save paths stay in sync.
  ///
  /// A dirty UNLINKED tab (or a stale link whose node was deleted) needs the
  /// SAVE TO COLLECTION name prompt, which is RequestView's flow (it also
  /// links the tab to the new node) — so instead of silently doing nothing we
  /// point the user at the request with an informational snackbar.
  void _saveActiveTabFromShell(BuildContext context) {
    // Live-read, same rule as the other intents (K4): the builder snapshot
    // can be one frame stale.
    final tabsState = context.read<TabsBloc>().state;
    if (tabsState.activeIndex < 0 ||
        tabsState.activeIndex >= tabsState.tabs.length) {
      return; // no tab in sight — nothing a save could target
    }
    final tab = tabsState.tabs[tabsState.activeIndex];

    final collectionsBloc = context.read<CollectionsBloc>();
    final savedConfigs = collectionsBloc.state.configById;
    final isDirty = context.read<TabDirtyChecker>()(
      tab: tab,
      savedConfigs: savedConfigs,
    );
    if (!isDirty) {
      // Clean → ignored, exactly like planSaveAllTabs ('Nothing to save').
      showAppSnackBar(
        context,
        saveAllSnackBarMessage(savedCount: 0, skippedCount: 0),
      );
      return;
    }
    final nodeId = tab.collectionNodeId;
    if (nodeId == null || !savedConfigs.containsKey(nodeId)) {
      showAppSnackBar(context, context.l10n.focusFirst);
      return;
    }
    collectionsBloc.add(UpdateNodeRequest(nodeId, tab.config.copyWith()));
    showAppSnackBar(
      context,
      saveAllSnackBarMessage(savedCount: 1, skippedCount: 0),
    );
  }

  /// True when the shell must re-layout: loading flips, the active tab moves,
  /// or the set/order of tabs changes. Per-tab content (titles, dirty stars)
  /// rebuilds inside [RequestTabChip] / [TabChip] with their own narrow
  /// selectors.
  static bool _shellNeedsRebuild(TabsState prev, TabsState next) {
    if (prev.isLoading != next.isLoading) return true;
    if (prev.splitLeftId != next.splitLeftId ||
        prev.splitRightId != next.splitRightId) {
      return true;
    }
    if (prev.activeIndex != next.activeIndex) return true;
    if (prev.tabs.length != next.tabs.length) return true;
    for (var i = 0; i < prev.tabs.length; i++) {
      if (prev.tabs[i].tabId != next.tabs[i].tabId) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (prev, next) =>
          prev.settings.sideMenuWidth != next.settings.sideMenuWidth ||
          prev.settings.tabSplitRatio != next.settings.tabSplitRatio,
      builder: (context, settingsState) {
        final settings = settingsState.settings;
        final currentSideMenuWidth =
            _localSideMenuWidth ?? settings.sideMenuWidth;

        return BlocBuilder<TabsBloc, TabsState>(
          buildWhen: _shellNeedsRebuild,
          builder: (context, tabsState) {
            final activeIndex = tabsState.activeIndex;
            final tabs = tabsState.tabs;
            final library = context.watch<EditorLibraryCubit?>();
            final zen = library?.state.zen ?? false;
            final useDrawer =
                context.useDrawerNav ||
                (tabsState.isSplit &&
                    MediaQuery.sizeOf(context).width -
                            currentSideMenuWidth -
                            context.appLayout.splitterGrabSize <=
                        kPhoneMax);

            return Actions(
              actions: <Type, Action<Intent>>{
                // NewTabIntent lives here — not at the root Actions in
                // main.dart — for the same reason CloseTabIntent etc. do:
                // MainScreen sits BELOW the router, so a dialog pushed on the
                // root Navigator is a sibling route, not a descendant of this
                // Actions. A root-level NewTabIntent used to be reachable
                // from a focused field INSIDE any dialog (the settings
                // dialog, the command palette's search box, ...) since the
                // root Actions sits ABOVE MaterialApp/the Navigator — Cmd/
                // Ctrl+N would silently stack a new tab behind the modal
                // barrier (D8).
                NewTabIntent: CallbackAction<NewTabIntent>(
                  onInvoke: (_) {
                    context.read<TabsBloc>().add(const AddTab());
                    return null;
                  },
                ),
                // Dialog-opening shortcuts live here (not at the root Actions
                // in main.dart): showDialog needs a context below MaterialApp +
                // the router's Navigator, both of which MainScreen sits under.
                CommandPaletteIntent: CallbackAction<CommandPaletteIntent>(
                  onInvoke: (_) {
                    unawaited(
                      CommandPalette.show(_mainFocusNode.context ?? context),
                    );
                    return null;
                  },
                ),
                SwitchEnvironmentIntent:
                    CallbackAction<SwitchEnvironmentIntent>(
                      onInvoke: (_) {
                        unawaited(QuickEnvSwitcher.show(context));
                        return null;
                      },
                    ),
                // Cmd/Ctrl+/ cheat sheet — OPEN half only. The CLOSE half
                // lives inside ShortcutsHelpDialog: while it is up this
                // Actions is an unreachable sibling route (D8), but the root
                // Shortcuts map still fires the intent and the dialog's own
                // Actions pops it, so the same chord toggles.
                ShowShortcutsIntent: CallbackAction<ShowShortcutsIntent>(
                  onInvoke: (_) {
                    unawaited(ShortcutsHelpDialog.show(context));
                    return null;
                  },
                ),
                CloseTabIntent: CallbackAction<CloseTabIntent>(
                  onInvoke: (_) {
                    // Live-read, same rule as SendRequestIntent below: the
                    // builder snapshot is one frame stale, so a Ctrl+Tab +
                    // Cmd/Ctrl+W chord inside one frame would close the tab
                    // the user just LEFT (K4).
                    final s = context.read<TabsBloc>().state;
                    if (s.activeIndex < 0 || s.activeIndex >= s.tabs.length) {
                      return null;
                    }
                    unawaited(
                      _confirmAndClose(context, s.tabs[s.activeIndex].tabId),
                    );
                    return null;
                  },
                ),
                ReopenClosedTabIntent: CallbackAction<ReopenClosedTabIntent>(
                  onInvoke: (_) {
                    final tabsBloc = context.read<TabsBloc>();
                    // The dispatcher checks the stack so TabsBloc never needs
                    // a Flutter/snackbar dependency for the empty case.
                    if (!tabsBloc.canReopenClosedTab) {
                      showAppSnackBar(context, context.l10n.nothingToReopen);
                      return null;
                    }
                    tabsBloc.add(const ReopenClosedTab());
                    return null;
                  },
                ),
                SaveAllTabsIntent: CallbackAction<SaveAllTabsIntent>(
                  onInvoke: (_) {
                    saveAllTabs(context);
                    return null;
                  },
                ),
                // Cmd/Ctrl+S fallback for when focus sits OUTSIDE the
                // RequestView subtree (HISTORY search box, collections
                // filter field, ...) — without this entry the chord is dead
                // there while Cmd+Enter/Cmd+W still work (K2). Actions
                // dispatch picks the NEAREST enclosing handler, so
                // RequestView's richer SaveRequestIntent action (which can
                // open the save-to-collection dialog) still wins whenever
                // focus is inside the tab.
                //
                // BeautifyJsonIntent deliberately has NO entry here: beautify
                // formats the request-body editor's
                // CodeLineEditingController, which only RequestView owns — a
                // shell-level handler would have no editor text to format.
                SaveRequestIntent: CallbackAction<SaveRequestIntent>(
                  onInvoke: (_) {
                    _saveActiveTabFromShell(context);
                    return null;
                  },
                ),
                SendRequestIntent: CallbackAction<SendRequestIntent>(
                  onInvoke: (_) {
                    // Read the CURRENT tab at press time, not the builder
                    // snapshot: _shellNeedsRebuild deliberately skips
                    // content-only emissions, so the captured `tabs` can hold
                    // a stale collectionNodeId (set by a save — the send
                    // would then drop collection-scoped variables) or a stale
                    // isSending (deading the shortcut). Same live-read rule
                    // as url_bar's _sendEvent.
                    final tabsState = context.read<TabsBloc>().state;
                    final liveTabs = tabsState.tabs;
                    final liveIndex = tabsState.activeIndex;
                    if (liveIndex >= 0 &&
                        liveIndex < liveTabs.length &&
                        !liveTabs[liveIndex].isSending) {
                      final settings = context
                          .read<SettingsBloc>()
                          .state
                          .settings;
                      final variables = RequestVariableResolver.snapshotFor(
                        environments: context
                            .read<EnvironmentsBloc>()
                            .state
                            .environments,
                        activeEnvironmentId: settings.activeEnvironmentId,
                        collections: context
                            .read<CollectionsBloc>()
                            .state
                            .collections,
                        collectionNodeId: liveTabs[liveIndex].variableNodeId,
                      );
                      dispatchPreflight(
                        context,
                        SendRequest(
                          tabId: liveTabs[liveIndex].tabId,
                          variables: variables,
                          responseHistoryLimit: settings.responseHistoryLimit,
                          saveLargeResponsesInHistory:
                              settings.saveLargeResponsesInHistory,
                        ),
                      );
                    }
                    return null;
                  },
                ),
                NextTabIntent: CallbackAction<NextTabIntent>(
                  onInvoke: (_) {
                    _quick.step(context, 1);
                    return null;
                  },
                ),
                PrevTabIntent: CallbackAction<PrevTabIntent>(
                  onInvoke: (_) {
                    _quick.step(context, -1);
                    return null;
                  },
                ),
                JumpToTabIntent: CallbackAction<JumpToTabIntent>(
                  // SetActiveIndex rejects out-of-range indices, so Cmd+5 with
                  // three tabs open is a safe no-op.
                  onInvoke: (intent) {
                    context.read<TabsBloc>().add(SetActiveIndex(intent.index));
                    return null;
                  },
                ),
                FocusUrlIntent: CallbackAction<FocusUrlIntent>(
                  onInvoke: (_) {
                    // Live-read (K4): a stale snapshot would focus the URL
                    // bar of the tab the user just switched away from.
                    final s = context.read<TabsBloc>().state;
                    if (s.activeIndex < 0 || s.activeIndex >= s.tabs.length) {
                      return null;
                    }
                    context.read<UrlFocusRegistry>().focus(
                      s.tabs[s.activeIndex].tabId,
                    );
                    return null;
                  },
                ),
                NewPanelIntent: CallbackAction<NewPanelIntent>(
                  onInvoke: (_) {
                    context.read<TabsBloc>().add(const AddPanel());
                    return null;
                  },
                ),
                NextPanelIntent: CallbackAction<NextPanelIntent>(
                  onInvoke: (_) {
                    final s = context.read<TabsBloc>().state;
                    if (s.panels.length < 2) return null;
                    final i = s.panels.indexWhere(
                      (p) => p.id == s.activePanelId,
                    );
                    final next = s.panels[(i + 1) % s.panels.length];
                    context.read<TabsBloc>().add(SetActivePanel(next.id));
                    return null;
                  },
                ),
                PrevPanelIntent: CallbackAction<PrevPanelIntent>(
                  onInvoke: (_) {
                    final s = context.read<TabsBloc>().state;
                    if (s.panels.length < 2) return null;
                    final i = s.panels.indexWhere(
                      (p) => p.id == s.activePanelId,
                    );
                    final prev =
                        s.panels[(i - 1 + s.panels.length) % s.panels.length];
                    context.read<TabsBloc>().add(SetActivePanel(prev.id));
                    return null;
                  },
                ),
                JumpToPanelIntent: CallbackAction<JumpToPanelIntent>(
                  onInvoke: (intent) {
                    final s = context.read<TabsBloc>().state;
                    if (intent.panelIndex < s.panels.length) {
                      context.read<TabsBloc>().add(
                        SetActivePanel(s.panels[intent.panelIndex].id),
                      );
                    }
                    return null;
                  },
                ),
              },
              child: Focus(
                focusNode: _mainFocusNode,
                child: Scaffold(
                  drawer: useDrawer && !zen
                      ? const Drawer(child: SideMenu())
                      : null,
                  body: Column(
                    children: [
                      AgentBanner(key: agentShellKey),
                      Expanded(
                        child: Stack(
                          children: [
                            if (zen)
                              Column(
                                children: [
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton.icon(
                                      onPressed: library!.toggleZen,
                                      icon: const Icon(Icons.fullscreen_exit),
                                      label: Text(context.l10n.workExitZen),
                                    ),
                                  ),
                                  Expanded(
                                    child: _buildContent(
                                      context,
                                      theme,
                                      tabsState,
                                      activeIndex,
                                      tabs,
                                    ),
                                  ),
                                ],
                              )
                            else if (useDrawer)
                              _buildDrawerShell(
                                context,
                                theme,
                                tabsState,
                                activeIndex,
                                tabs,
                              )
                            else
                              _buildSplitShell(
                                context,
                                theme,
                                tabsState,
                                activeIndex,
                                tabs,
                                currentSideMenuWidth,
                              ),
                            const UpdateGate(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDrawerShell(
    BuildContext context,
    ThemeData theme,
    TabsState tabsState,
    int activeIndex,
    List<HttpRequestTabEntity> tabs,
  ) {
    return Column(
      children: [
        _buildTabBar(
          context,
          activeIndex,
          tabs,
          panelId: tabsState.activePanelId,
          includeMenuButton: true,
        ),
        Expanded(
          child: _buildContent(context, theme, tabsState, activeIndex, tabs),
        ),
      ],
    );
  }

  Widget _buildSplitShell(
    BuildContext context,
    ThemeData theme,
    TabsState tabsState,
    int activeIndex,
    List<HttpRequestTabEntity> tabs,
    double currentSideMenuWidth,
  ) {
    final layout = context.appLayout;
    return Row(
      children: [
        Container(
          width: currentSideMenuWidth,
          decoration: BoxDecoration(
            border: Border(
              right: BorderSide(
                color: theme.dividerColor,
                width: layout.borderThick,
              ),
            ),
          ),
          child: const SideMenu(),
        ),
        Splitter(
          isVertical: false,
          onUpdate: (delta) {
            setState(() {
              _localSideMenuWidth = (currentSideMenuWidth + delta).clamp(
                200.0,
                600.0,
              );
            });
          },
          onEnd: () {
            final committed = _localSideMenuWidth;
            if (committed == null) return;
            context.read<SettingsBloc>().add(UpdateSideMenuWidth(committed));
            setState(() => _localSideMenuWidth = null);
          },
        ),
        Expanded(
          child: Column(
            children: [
              _buildTabBar(
                context,
                activeIndex,
                tabs,
                panelId: tabsState.activePanelId,
                includeMenuButton: false,
              ),
              Expanded(
                child: _buildContent(
                  context,
                  theme,
                  tabsState,
                  activeIndex,
                  tabs,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildContent(
    BuildContext context,
    ThemeData theme,
    TabsState tabsState,
    int activeIndex,
    List<HttpRequestTabEntity> tabs,
  ) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      transitionBuilder: (child, animation) =>
          FadeTransition(opacity: animation, child: child),
      child: tabsState.isLoading
          ? const Center(
              key: ValueKey('loading'),
              child: CircularProgressIndicator(),
            )
          : tabs.isEmpty
          ? const EmptyTabsPlaceholder(key: ValueKey('empty'))
          : TabContentStack(
              key: const ValueKey('tabs'),
              splitLeftId: tabsState.splitLeftId,
              tabSplitRatio: context
                  .read<SettingsBloc>()
                  .state
                  .settings
                  .tabSplitRatio,
              onSplitResize: (ratio) =>
                  context.read<SettingsBloc>().add(UpdateTabSplitRatio(ratio)),
              splitRightId: tabsState.splitRightId,
              onActivate: (id) => context.read<TabsBloc>().add(ActivateTab(id)),
              tabs: tabs,
              activeIndex: activeIndex,
            ),
    );
  }

  Widget _buildTabBar(
    BuildContext context,
    int activeIndex,
    List<HttpRequestTabEntity> tabs, {
    required String panelId,
    required bool includeMenuButton,
  }) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    _ensureActiveTabVisible(activeIndex, tabs, layout);

    final data = context.read<EditorLibraryCubit?>()?.state.data;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (data != null) GroupRow(data, tabs),
        Container(
          height: layout.tabBarHeight,
          decoration: BoxDecoration(
            color: theme.scaffoldBackgroundColor,
            border: Border(
              bottom: BorderSide(
                color: theme.dividerColor,
                width: layout.borderThick,
              ),
            ),
          ),
          child: Row(
            children: [
              if (includeMenuButton)
                Builder(
                  builder: (scaffoldContext) =>
                      context.appDecoration.wrapInteractive(
                        child: IconButton(
                          icon: Icon(Icons.menu, size: layout.iconSize),
                          tooltip: context.l10n.openMenu,
                          onPressed: () =>
                              Scaffold.of(scaffoldContext).openDrawer(),
                        ),
                      ),
                ),
              Expanded(
                child: context.useTabSwitcher
                    ? TabChip(onRequestClose: _requestCloseConfirmation)
                    // Double-click on the strip's empty area = the "+" button
                    // (Postman parity). Chip clicks are excluded via
                    // TabChipHitTarget below.
                    : TabStripDoubleClickDetector(
                        onNewTab: () =>
                            context.read<TabsBloc>().add(const AddTab()),
                        child: Listener(
                          onPointerSignal: _handleTabBarPointerSignal,
                          child: Scrollbar(
                            controller: _tabScrollController,
                            thumbVisibility: true,
                            // Pin the scrollbar to the bottom of
                            // the strip so it never paints over the tabs' top.
                            scrollbarOrientation: ScrollbarOrientation.bottom,
                            thickness: 4,
                            radius: const Radius.circular(2),
                            child: ReorderableListView.builder(
                              scrollController: _tabScrollController,
                              scrollDirection: Axis.horizontal,
                              itemCount: tabs.length,
                              buildDefaultDragHandles: false,
                              // panelId pins the reorder to the strip actually
                              // dragged (the builder snapshot's panel — it IS
                              // this strip): a mid-drag panel switch,
                              // reopen-tab) must not apply these indices to
                              // whichever panel is active at drop time.
                              onReorderItem: (oldIndex, newIndex) =>
                                  context.read<TabsBloc>().add(
                                    ReorderTabs(
                                      oldIndex,
                                      newIndex,
                                      panelId: panelId,
                                    ),
                                  ),
                              proxyDecorator: (child, index, animation) =>
                                  Material(
                                    color: theme.scaffoldBackgroundColor,
                                    elevation: 4,
                                    child: child,
                                  ),
                              itemBuilder: (context, index) {
                                final tab = tabs[index];
                                final group = data?.groups[tab.tabId];
                                if (group != null &&
                                    data!.collapsed.contains(group) &&
                                    activeIndex != index) {
                                  return SizedBox.shrink(
                                    key: ValueKey('hidden_${tab.tabId}'),
                                  );
                                }
                                return _ChipEntrance(
                                  key: ValueKey('tab_${tab.tabId}'),
                                  child: TabChipHitTarget(
                                    child: DecoratedBox(
                                      position: DecorationPosition.foreground,
                                      decoration: BoxDecoration(
                                        border: group == null
                                            ? null
                                            : Border(
                                                top: BorderSide(
                                                  width: layout.borderThick,
                                                  color: tabColor(
                                                    context,
                                                    data!,
                                                    group,
                                                  ),
                                                ),
                                              ),
                                      ),
                                      child: RequestTabChip(
                                        tabId: tab.tabId,
                                        index: index,
                                        isActive: activeIndex == index,
                                        onTap: () =>
                                            context.read<TabsBloc>().add(
                                              SetActiveIndex(index),
                                            ),
                                        onClose: () =>
                                            _requestCloseConfirmation(
                                              context,
                                              tab.tabId,
                                            ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
              ),
              if (context.read<TabsBloc>().state.isSplit)
                IconButton(
                  tooltip: context.l10n.closeSplit,
                  icon: const Icon(Icons.close_fullscreen),
                  onPressed: () =>
                      context.read<TabsBloc>().add(const SetSplitView(null)),
                ),
              const AddTabButton(),
              // D1: open-tabs list — desktop/tablet only; compact-phone keeps the
              // TabSwitcherSheet.
              if (!context.useTabSwitcher) const OpenTabsDropdown(),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: layout.tabSpacing),
                child: const PanelSelector(),
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: layout.tabSpacing),
                child: const EnvironmentSelector(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Keyed pass-through for a tab chip. The [key] MUST be the chip's [ValueKey]
/// so [ReorderableListView] preserves per-tab identity (its direct children
/// need keys).
class _ChipEntrance extends StatelessWidget {
  const _ChipEntrance({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
