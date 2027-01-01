// Responsive workspace shell. Shortcuts and focus outlive layout changes.
// Sidebar drags, tab groups and split resizing have separate rebuild scopes.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/splitter.dart';
import 'package:getman/features/home/presentation/widgets/empty_tabs_placeholder.dart';
import 'package:getman/features/home/presentation/widgets/exit_flush_guard.dart';
import 'package:getman/features/home/presentation/widgets/main_screen_actions.dart';
import 'package:getman/features/home/presentation/widgets/side_menu.dart';
import 'package:getman/features/home/presentation/widgets/tab_content_stack.dart';
import 'package:getman/features/home/presentation/widgets/tab_strip.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_server_dialog.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/live_tabs_builder.dart';
import 'package:getman/features/updates/presentation/update_gate.dart';
import 'package:getman/l10n/l10n.dart';

class MainScreen extends StatelessWidget {
  const new({super.key});
  @override
  Widget build(BuildContext context) => const MainScreenActions(
    // The messenger paints on the outermost scaffold in this route. Keeping
    // the drawer inside its body puts Undo above the drawer barrier, below
    // dialogs and above the keyboard, without replacing the notice on close.
    child: Scaffold(
      primary: false,
      backgroundColor: Colors.transparent,
      body: _Workspace(),
    ),
  );
}

class _Workspace extends StatefulWidget {
  const new();
  @override
  State<_Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<_Workspace> {
  double? _localSideMenuWidth;
  final _menuSession = SideMenuSession();

  // Themes may insert or remove several wrappers around the sidebar. Move
  // the existing subtree so its tab, search and folder expansion survive.
  final GlobalKey _sidebarKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final width = context.select<SettingsBloc, double>(
      (b) => b.state.settings.sideMenuWidth,
    );
    final currentWidth = _localSideMenuWidth ?? width;
    final split = context.select<TabsBloc, bool>((b) => b.state.isSplit);
    final zen = context.select<EditorLibraryCubit?, bool>(
      (c) => c?.state.zen ?? false,
    );
    final useDrawer =
        context.useDrawerNav ||
        (split &&
            MediaQuery.sizeOf(context).width -
                    currentWidth -
                    context.appLayout.splitterGrabSize <=
                kPhoneMax);
    return Scaffold(
      drawer: useDrawer && !zen
          ? Drawer(
              child: context.appDecoration.frost(
                context,
                borderRadius: BorderRadius.zero,
                child: SideMenu(session: _menuSession),
              ),
            )
          : null,
      body: Column(
        children: [
          AgentBanner(key: agentShellKey),
          const SaveFailureNotice(),
          Expanded(
            child: Stack(
              children: [
                // Keep the editor in the same Row across drawer transitions.
                // Replacing its parent disposes text selections and open menus.
                Row(
                  children: [
                    if (!zen && !useDrawer) ..._sidebar(currentWidth),
                    Expanded(
                      child: _Editors(zen: zen, drawer: useDrawer),
                    ),
                  ],
                ),
                const UpdateGate(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _sidebar(double currentSideMenuWidth) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final frame = context.appDecoration.navigationSurface;
    final menu = SideMenu(key: _sidebarKey, session: _menuSession);
    return [
      Container(
        width: currentSideMenuWidth,
        decoration: frame != null
            ? null
            : BoxDecoration(
                border: Border(
                  right: BorderSide(
                    color: theme.dividerColor,
                    width: layout.borderThick,
                  ),
                ),
              ),
        child: frame?.call(context, NavigationSurface.sidebar, menu) ?? menu,
      ),
      Splitter(
        isVertical: false,
        semanticLabel: context.l10n.resizeSidebar,
        onCancel: () => setState(() => _localSideMenuWidth = null),
        onUpdate: (delta) {
          setState(() {
            final width = _localSideMenuWidth ?? currentSideMenuWidth;
            _localSideMenuWidth = (width + delta).clamp(
              layout.sidebarMinWidth,
              layout.sidebarMaxWidth,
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
    ];
  }
}

class _Editors extends StatelessWidget {
  const new({required this.zen, required this.drawer});
  final bool zen;
  final bool drawer;

  /// True when the shell must re-layout: loading flips, the active tab moves,
  /// or the set/order of tabs changes. Per-tab content (titles, dirty stars)
  /// rebuilds inside each tab chip with their own narrow
  /// selectors.
  static bool _shellNeedsRebuild(TabsState prev, TabsState next) {
    if (prev.activePanelId != next.activePanelId) return true;
    if (prev.isLoading != next.isLoading) return true;
    if (prev.workspaceUnread != next.workspaceUnread) return true;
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
  Widget build(BuildContext context) => LiveTabsBuilder(
    buildWhen: _shellNeedsRebuild,
    builder: (context, state) => Column(
      children: [
        if (zen)
          const _ExitZen()
        else if (state.workspaceUnread) ...[
          // Creating a panel before recovery could replace the stored layout.
          if (drawer)
            const Align(
              alignment: AlignmentDirectional.centerStart,
              child: DrawerButton(),
            ),
        ] else
          // Keep toolbar controls together in reading order. Otherwise
          // resizing can move the editor past the environment selector in
          // the accessibility tree, blurring Chrome's active text input.
          Semantics(
            container: true,
            explicitChildNodes: true,
            child: TabStrip(state: state, includeMenuButton: drawer),
          ),
        Expanded(child: Builder(builder: _tabContent)),
      ],
    ),
  );

  // A split resize rebuilds just the stack. Read the current layout here
  // instead of keeping the last workspace in a widget field or closure.
  Widget _tabContent(BuildContext context) {
    final tabsState = context.read<TabsBloc>().state;
    final ratio = context.select<SettingsBloc, double>(
      (b) => b.state.settings.tabSplitRatio,
    );
    // Show the active editor on the first usable frame. A cross-fade here
    // kept both loading and editor subtrees alive and hid the first frame.
    return tabsState.isLoading
        ? const Center(
            key: ValueKey('loading'),
            child: CircularProgressIndicator(),
          )
        : tabsState.tabs.isEmpty
        ? const EmptyTabsPlaceholder(key: ValueKey('empty'))
        : TabContentStack(
            key: const ValueKey('tabs'),
            splitLeftId: tabsState.splitLeftId,
            tabSplitRatio: ratio,
            onSplitResize: (ratio) =>
                context.read<SettingsBloc>().add(UpdateTabSplitRatio(ratio)),
            splitRightId: tabsState.splitRightId,
            onActivate: (id) => context.read<TabsBloc>().add(ActivateTab(id)),
            tabs: tabsState.tabs,
            activeIndex: tabsState.activeIndex,
          );
  }
}

class _ExitZen extends StatelessWidget {
  const new();
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(
      top: context.appLayout.tabSpacing,
      right: context.appLayout.inputPadding,
    ),
    child: Align(
      alignment: Alignment.centerRight,
      child: TextButton.icon(
        onPressed: context.read<EditorLibraryCubit>().toggleZen,
        icon: const Icon(Icons.fullscreen_exit),
        label: Text(context.l10n.workExitZen),
      ),
    ),
  );
}
