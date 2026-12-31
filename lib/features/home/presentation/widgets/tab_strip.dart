// Desktop tab strip and compact switcher. Group membership changes rebuild
// this strip only. Tab identity stays on each direct reorderable child.
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/environments/presentation/widgets/environment_selector.dart';
import 'package:getman/features/home/presentation/widgets/add_tab_button.dart';
import 'package:getman/features/home/presentation/widgets/main_screen_actions.dart';
import 'package:getman/features/home/presentation/widgets/request_tab_chip.dart';
import 'package:getman/features/home/presentation/widgets/tab_chip.dart';
import 'package:getman/features/home/presentation/widgets/tab_strip_double_click.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/open_tabs_dropdown.dart';
import 'package:getman/features/tabs/presentation/widgets/panel_selector.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_groups.dart';
import 'package:getman/l10n/l10n.dart';

class TabStrip extends StatefulWidget {
  const new({required this.state, required this.includeMenuButton, super.key});
  final TabsState state;
  final bool includeMenuButton;
  @override
  State<TabStrip> createState() => _TabStripState();
}

class _TabStripState extends State<TabStrip> {
  final ScrollController _tabScrollController = ScrollController();

  // Keep manual scrolling intact across unrelated rebuilds. A different
  // panel, group collapse, reorder or viewport width can change the target.
  (String, int, double, double)? _lastTarget;

  @override
  void dispose() {
    _tabScrollController.dispose();
    super.dispose();
  }

  void _ensureActiveTabVisible(
    int activeIndex,
    List<HttpRequestTabEntity> tabs,
    EditorLibrary? library,
    double tabWidth,
    double viewportWidth,
  ) {
    if (activeIndex < 0 || activeIndex >= tabs.length) {
      _lastTarget = null;
      return;
    }
    // The Expanded label fills tabMaxWidth. Collapsed siblings are zero
    // width, so the selected tab's logical index is not its display index.
    var visibleIndex = activeIndex;
    if (library != null && library.collapsed.isNotEmpty) {
      for (var i = 0; i < activeIndex; i++) {
        if (library.collapsed.contains(library.groups[tabs[i].tabId])) {
          visibleIndex--;
        }
      }
    }
    final target = (
      tabs[activeIndex].tabId,
      visibleIndex,
      tabWidth,
      viewportWidth,
    );
    if (_lastTarget == target) return;
    _lastTarget = target;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_tabScrollController.hasClients ||
          _lastTarget != target) {
        return;
      }
      final position = _tabScrollController.position;
      final targetStart = visibleIndex * tabWidth;
      final targetEnd = targetStart + tabWidth;
      final viewStart = position.pixels;
      final viewEnd = viewStart + position.viewportDimension;

      double? dest;
      if (targetStart < viewStart) {
        dest = targetStart;
      } else if (targetEnd > viewEnd) {
        dest = targetEnd - position.viewportDimension;
      }
      if (dest == null) return;

      _tabScrollController.animateTo(
        dest.clamp(position.minScrollExtent, position.maxScrollExtent),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  void _handleTabBarPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (!mounted || !_tabScrollController.hasClients) return;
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

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final state = widget.state;
    final tabs = state.tabs;
    if (context.useTabSwitcher) _lastTarget = null;
    // EditorLibrary.copyWith preserves these references on snippet edits.
    context.select<EditorLibraryCubit?, Record>((cubit) {
      final data = cubit?.state.data;
      return (data?.groups, data?.colors, data?.collapsed);
    });
    final data = context.read<EditorLibraryCubit?>()?.state.data;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (data != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: GroupRow(data, tabs),
          ),
        _frame(
          context,
          Row(
            children: [
              if (widget.includeMenuButton)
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
                    ? const TabChip(onRequestClose: confirmTabClose)
                    // Double-click on the strip's empty area = the "+" button
                    // (Postman parity). Chip clicks are excluded via
                    // TabChipHitTarget below.
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          _ensureActiveTabVisible(
                            state.activeIndex,
                            tabs,
                            data,
                            layout.tabMaxWidth,
                            constraints.maxWidth,
                          );
                          return _draggableTabs(context, data);
                        },
                      ),
              ),
              if (state.isSplit)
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
                padding: EdgeInsets.symmetric(
                  horizontal: layout.tabSpacing,
                  vertical: layout.tabSpacing / 2,
                ),
                child: const PanelSelector(),
              ),
              Padding(
                padding: EdgeInsets.only(
                  top: layout.tabSpacing / 2,
                  bottom: layout.tabSpacing / 2,
                  right: layout.controlSpacing,
                ),
                child: const EnvironmentSelector(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _frame(BuildContext context, Widget controls) {
    // Preserve the last focused editor when switching tabs or dismissing
    // the tab and panel search overlays with Escape.
    final child = TextFieldTapRegion(child: controls);
    final frame = context.appDecoration.navigationSurface;
    if (frame != null) return frame(context, NavigationSurface.requests, child);
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Container(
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
      child: child,
    );
  }

  Widget _draggableTabs(BuildContext context, EditorLibrary? data) {
    final theme = Theme.of(context);
    final tabs = widget.state.tabs;
    final panelId = widget.state.activePanelId;
    return TabStripDoubleClickDetector(
      onNewTab: () => context.read<TabsBloc>().add(const AddTab()),
      child: Listener(
        onPointerSignal: _handleTabBarPointerSignal,
        child: Scrollbar(
          controller: _tabScrollController,
          thumbVisibility: true,
          // Pin the scrollbar to the bottom of
          // the strip so it never paints over the tabs' top.
          scrollbarOrientation: ScrollbarOrientation.bottom,
          thickness: context.appLayout.tabScrollThickness,
          radius: Radius.circular(context.appLayout.tabScrollThickness / 2),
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
            onReorderItem: (oldIndex, newIndex) => context.read<TabsBloc>().add(
              ReorderTabs(oldIndex, newIndex, panelId: panelId),
            ),
            proxyDecorator: (child, index, animation) => Material(
              color: theme.scaffoldBackgroundColor,
              elevation: context.appLayout.tabDragElevation,
              child: child,
            ),
            itemBuilder: (context, index) => _chip(context, index, data),
          ),
        ),
      ),
    );
  }

  Widget _chip(BuildContext context, int index, EditorLibrary? data) {
    final layout = context.appLayout;
    final activeIndex = widget.state.activeIndex;
    final tabs = widget.state.tabs;
    final tab = tabs[index];
    final group = data?.groups[tab.tabId];
    if (group != null &&
        data!.collapsed.contains(group) &&
        activeIndex != index) {
      return SizedBox.shrink(key: ValueKey('hidden_${tab.tabId}'));
    }
    return TabChipHitTarget(
      key: ValueKey('tab_${tab.tabId}'),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: group == null
              ? null
              : Border(
                  top: BorderSide(
                    width: layout.borderThick,
                    color: tabColor(context, data!, group),
                  ),
                ),
        ),
        child: RequestTabChip(
          tabId: tab.tabId,
          index: index,
          isActive: activeIndex == index,
          onTap: () => context.read<TabsBloc>().add(SetActiveIndex(index)),
          onClose: () => confirmTabClose(context, tab.tabId),
        ),
      ),
    );
  }
}
