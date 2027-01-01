// Compact-phone modal bottom sheet replacing the horizontal tab strip: a
// panel chip row plus a reorderable list of open tabs (method badge, title,
// close, move-to-panel, drag handle).
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/escape_drag_region.dart';
import 'package:getman/core/ui/widgets/horizontal_wheel_scroll.dart';
import 'package:getman/core/ui/widgets/method_badge.dart';
import 'package:getman/core/ui/widgets/pane_empty_state.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/panel_close_coordinator.dart';
import 'package:getman/features/tabs/presentation/widgets/panel_rename_coordinator.dart';
import 'package:getman/features/tabs/presentation/widgets/workspace_reorderable_list.dart';
import 'package:getman/l10n/l10n.dart';

/// Full-height modal bottom sheet that replaces the horizontal tab strip on
/// compact-phone viewports. Each open tab is a row with method badge, title,
/// close button, and drag handle for reorder. Tap a row to switch tabs.
class TabSwitcherSheet extends StatelessWidget {
  const new({required this.onRequestClose, super.key});
  final Future<bool> Function(String tabId) onRequestClose;

  static Future<void> show(
    BuildContext context, {
    required Future<bool> Function(String tabId) onRequestClose,
  }) {
    final tabsBloc = context.read<TabsBloc>();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(context.appShape.sheetRadius),
        ),
      ),
      builder: (sheetContext) => BlocProvider.value(
        value: tabsBloc,
        child: TabSwitcherSheet(onRequestClose: onRequestClose),
      ),
    );
  }

  Future<void> _close(
    BuildContext context,
    TabsState shown,
    HttpRequestTabEntity tab,
  ) async {
    final tabs = context.read<TabsBloc>();
    final id = tab.tabId;
    if (!identical(shown.openings[id], tabs.state.openings[id])) return;
    final removal = RemoveTab(
      id,
      approvedConfig: tab.config,
      approvedRevision: tabs.openRevision(tab),
    );
    bool current() {
      final live = tabs.state.findTab(id);
      return live != null &&
          removal.matches(shown.activePanelId, live, tabs.openRevision(live));
    }

    if (!current() || !await onRequestClose(id)) return;
    if (context.mounted && !tabs.isClosed && current()) tabs.add(removal);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    return BlocBuilder<TabsBloc, TabsState>(
      // The sheet renders panels + tab list; rebuild when any of these change.
      buildWhen: (prev, next) =>
          !identical(prev.workspaceOpening, next.workspaceOpening) ||
          !identical(prev.openings, next.openings) ||
          prev.tabs != next.tabs ||
          prev.activeIndex != next.activeIndex ||
          prev.panels != next.panels ||
          prev.activePanelId != next.activePanelId,
      builder: (context, state) {
        final tabs = state.tabs;
        final activeIndex = state.activeIndex;
        final panels = state.panels;

        return _SheetSurface(
          child: context.appDecoration.frost(
            context,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(context.appShape.sheetRadius),
            ),
            child: Container(
              decoration: BoxDecoration(
                color: theme.scaffoldBackgroundColor,
                border: Border(
                  top: BorderSide(
                    color: theme.dividerColor,
                    width: layout.borderThick,
                  ),
                ),
              ),
              child: Column(
                children: [
                  _Header(count: tabs.length),
                  _PanelRow(
                    panels: panels.map(state.panelOrigin).toList(),
                    activePanelId: state.activePanelId,
                  ),
                  Expanded(
                    child: tabs.isEmpty
                        ? PaneEmptyState(
                            icon: Icons.tab_outlined,
                            title: context.l10n.noOpenTabs,
                          )
                        : EscapeDragRegion(
                            key: ValueKey(
                              'switcher_drag_${state.activePanelId}',
                            ),
                            child: WorkspaceReorderableList.tabs(
                              panelId: state.activePanelId,
                              padding: EdgeInsets.all(layout.pagePadding / 2),
                              key: ValueKey(state.activePanelId),
                              itemCount: tabs.length,
                              itemBuilder: (_, index) {
                                final tab = tabs[index];
                                final origin = state.actionOrigin(tab);
                                return _TabRow(
                                  origin: origin,
                                  key: ValueKey('switcher_${tab.tabId}'),
                                  tab: tab,
                                  index: index,
                                  isActive: index == activeIndex,
                                  panels: panels,
                                  onTap: () {
                                    final bloc = context.read<TabsBloc>();
                                    if (!bloc.state.showsTabAction(
                                      tab.tabId,
                                      origin,
                                    )) {
                                      return;
                                    }
                                    bloc.add(
                                      ActivateTab(
                                        tab.tabId,
                                        opening: origin.opening,
                                      ),
                                    );
                                    Navigator.of(context).pop();
                                  },
                                  onClose: () {
                                    final bloc = context.read<TabsBloc>();
                                    if (bloc.state.showsTabAction(
                                      tab.tabId,
                                      origin,
                                    )) {
                                      unawaited(_close(context, state, tab));
                                    }
                                  },
                                );
                              },
                            ),
                          ),
                  ),
                  _Footer(
                    onNewTab: () {
                      context.read<TabsBloc>().add(const AddTab());
                      Navigator.of(context).pop();
                    },
                    onDismiss: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// The bottom sheet stays open after a panel confirmation. A notice on
// the workspace scaffold would be hidden behind the sheet's modal barrier.
class _SheetSurface extends StatelessWidget {
  const new({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    heightFactor: 0.85,
    child: ScaffoldMessenger(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // The rename dialog owns its keyboard. Keep the sheet underneath
        // at its original height even while the keyboard animates in.
        resizeToAvoidBottomInset: false,
        body: child,
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const new({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: layout.inputPadding,
        vertical: layout.headerPaddingVertical,
      ),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: theme.dividerColor,
            width: layout.borderThick,
          ),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: layout.sheetHandleWidth,
            height: layout.sheetHandleHeight,
            decoration: BoxDecoration(
              color: theme.dividerColor.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(layout.sheetHandleHeight / 2),
            ),
          ),
          SizedBox(width: layout.inputPadding),
          Expanded(
            child: Text(
              context.l10n.tabsCount(count),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: layout.headerFontSize,
                fontWeight: context.appTypography.displayWeight,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Horizontally scrollable row of panel chips, shown above the tab list.
class _PanelRow extends StatefulWidget {
  const new({required this.panels, required this.activePanelId});
  final List<PanelActionOrigin> panels;
  final String activePanelId;

  @override
  State<_PanelRow> createState() => _PanelRowState();
}

class _PanelRowState extends State<_PanelRow> {
  // Stable per-panel keys keep keyboard focus on the label when selection
  // moves and let the sheet reveal just the newly active chip.
  final _targets = <String, GlobalKey>{};
  final _scroll = ScrollController();
  Timer? _renameWindow;
  PanelActionOrigin? _lastPanel;
  TapUpDetails? _lastTap;
  TapUpDetails? _tapUp;

  void _clearTap() {
    _renameWindow?.cancel();
    _lastPanel = null;
    _lastTap = null;
    _tapUp = null;
  }

  @override
  void dispose() {
    _clearTap();
    _scroll.dispose();
    super.dispose();
  }

  // InkWell.onDoubleTap delays activation of every single tap. Observe
  // completed pointer taps instead. Keyboard and semantic activations never
  // supply onTapUp, so repeating them cannot open an edit dialog.
  void _select(PanelActionOrigin panel) {
    final tap = _tapUp;
    final last = _lastTap;
    final rename =
        tap != null &&
        last != null &&
        tap.kind == last.kind &&
        _lastPanel == panel &&
        (tap.globalPosition - last.globalPosition).distance <= kDoubleTapSlop;
    _clearTap();
    if (rename) {
      _rename(panel);
      return;
    }
    if (tap != null) {
      _lastPanel = panel;
      _lastTap = tap;
      _renameWindow = Timer(kDoubleTapTimeout, _clearTap);
    }
    context.read<TabsBloc>().add(SetActivePanel(panel.id));
  }

  void _rename(PanelActionOrigin panel) {
    _clearTap();
    final tabs = context.read<TabsBloc>();
    unawaited(promptPanelRename(context, tabs, panel));
  }

  @override
  void initState() {
    super.initState();
    _revealSelection();
  }

  @override
  void didUpdateWidget(_PanelRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.panels != widget.panels) {
      final ids = widget.panels.map((p) => p.id).toSet();
      _targets.removeWhere((id, _) => !ids.contains(id));
    }
    if (oldWidget.activePanelId != widget.activePanelId) {
      if (_lastPanel?.id != widget.activePanelId) _clearTap();
      _revealSelection();
    }
  }

  // Opening the sheet or creating a panel can put the active chip offstage.
  // Other edits must leave the user's horizontal scroll position alone.
  void _revealSelection() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _targets[widget.activePanelId]?.currentContext;
      if (target != null) {
        // Reveal only the clipped edge. Centering an already visible chip
        // can hide the neighboring panel's name while leaving its × visible.
        for (final policy in const [
          ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ]) {
          Scrollable.ensureVisible(target, alignmentPolicy: policy);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: theme.dividerColor,
            width: layout.borderThin,
          ),
        ),
      ),
      child: HorizontalWheelScroll(
        controller: _scroll,
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(
            horizontal: layout.pagePadding / 2,
            vertical: layout.inputPaddingVertical,
          ),
          child: Row(
            children: [
              for (final panel in widget.panels)
                Padding(
                  key: _targets.putIfAbsent(panel.id, GlobalKey.new),
                  padding: EdgeInsets.only(right: layout.tabSpacing),
                  child: _PanelChip(
                    key: ValueKey('panel_chip_${panel.id}'),
                    panel: panel,
                    onTapUp: (tap) => _tapUp = tap,
                    onTap: () => _select(panel),
                    onRename: () => _rename(panel),
                    onTapCancel: _clearTap,
                    canClose: widget.panels.length > 1,
                    isActive: panel.id == widget.activePanelId,
                  ),
                ),
              const _AddPanelChip(key: ValueKey('sheet_add_panel')),
            ],
          ),
        ),
      ),
    );
  }
}

/// A single panel chip inside the panel row.
class _PanelChip extends StatelessWidget {
  const new({
    required this.panel,
    required this.isActive,
    required this.canClose,
    required this.onTapUp,
    required this.onTap,
    required this.onRename,
    required this.onTapCancel,
    super.key,
  });
  final PanelActionOrigin panel;
  final bool canClose;
  final bool isActive;

  final GestureTapUpCallback onTapUp;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onTapCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    final foreground = isActive
        ? theme.colorScheme.onPrimary
        : theme.colorScheme.onSurface;
    final background = isActive
        ? theme.colorScheme.primary
        : theme.colorScheme.surface;

    final extent = layout.panelChipActionExtent;
    final target = BoxConstraints.tightFor(width: extent, height: extent);
    final radius = BorderRadius.circular(context.appShape.panelRadius);
    return Material(
      key: ValueKey(panel),
      color: background,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: theme.dividerColor, width: layout.borderThin),
        borderRadius: radius,
      ),
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Place the two actions on opposite sides. Even a one-letter
            // name has a dedicated selection target at the chip's center.
            IconButton(
              icon: Icon(Icons.edit, size: layout.smallIconSize),
              onPressed: onRename,
              tooltip: context.l10n.rename,
              padding: EdgeInsets.zero,
              constraints: target,
              color: foreground,
            ),
            // Traverse the label first, before its editing actions.
            FocusTraversalOrder(
              order: const NumericFocusOrder(0),
              child: Semantics(
                selected: isActive,
                child: InkWell(
                  onTapUp: onTapUp,
                  onTap: onTap,
                  onTapCancel: onTapCancel,
                  borderRadius: radius,
                  child: Container(
                    constraints: BoxConstraints(
                      minHeight: extent,
                      minWidth: extent + layout.controlSpacing * 2,
                      maxWidth: layout.panelChipLabelWidth,
                    ),
                    padding: EdgeInsets.symmetric(
                      horizontal: layout.controlSpacing,
                    ),
                    child: Align(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Tooltip(
                        message: panel.name,
                        excludeFromSemantics: true,
                        child: Text(
                          panel.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: layout.fontSizeNormal,
                            fontWeight: context.appTypography.titleWeight,
                            color: foreground,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (canClose)
              IconButton(
                key: ValueKey('sheet_close_panel_${panel.id}'),
                icon: Icon(Icons.close, size: layout.smallIconSize),
                onPressed: () =>
                    closePanelWithSavePrompt(context, panel.id, origin: panel),
                tooltip: context.l10n.closePanel,
                padding: EdgeInsets.zero,
                constraints: target,
                color: foreground,
              ),
          ],
        ),
      ),
    );
  }
}

/// The trailing "+ New panel" chip in the panel row.
class _AddPanelChip extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Material(
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: theme.dividerColor, width: layout.borderThin),
        borderRadius: BorderRadius.circular(context.appShape.panelRadius),
      ),
      child: InkWell(
        onTap: () => context.read<TabsBloc>().add(const AddPanel()),
        borderRadius: BorderRadius.circular(context.appShape.panelRadius),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: layout.controlSpacing),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: layout.panelChipActionExtent,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.add,
                  size: layout.smallIconSize,
                  color: theme.colorScheme.onSurface,
                ),
                SizedBox(width: layout.tabSpacing),
                Text(
                  context.l10n.newPanelTitle,
                  style: TextStyle(
                    fontSize: layout.fontSizeNormal,
                    fontWeight: context.appTypography.bodyWeight,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabRow extends StatelessWidget {
  const new({
    required this.tab,
    required this.origin,
    required this.index,
    required this.isActive,
    required this.onTap,
    required this.onClose,
    required this.panels,
    super.key,
  });
  final HttpRequestTabEntity tab;
  final TabActionOrigin origin;
  final int index;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback onClose;
  final List<PanelEntity> panels;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final title = tab.titleWithFallback(context.l10n.newRequest);
    // Only show the move popup when there are 2+ panels (one to move from, one
    // to move to). With a single panel there is nowhere to move to.
    final hasMultiplePanels = panels.length > 1;

    final colors = theme.colorScheme;
    final radius = BorderRadius.circular(context.appShape.panelRadius);
    final label = Expanded(
      child: Tooltip(
        message: title,
        excludeFromSemantics: true,
        child: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: layout.fontSizeNormal,
            fontWeight: context.appTypography.titleWeight,
            color: colors.onSurface,
          ),
        ),
      ),
    );
    final drag = ReorderableDragStartListener(
      index: index,
      child: SizedBox.square(
        dimension: context.touchTargetMin,
        child: Icon(
          Icons.drag_handle,
          size: layout.iconSize,
          color: colors.onSurfaceVariant,
        ),
      ),
    );
    final actions = [
      IconButton(
        icon: Icon(
          tab.isPinned ? Icons.push_pin : Icons.push_pin_outlined,
          size: layout.smallIconSize,
        ),
        color: tab.isPinned ? colors.primary : colors.onSurface,
        tooltip: tab.isPinned ? context.l10n.unpinTab : context.l10n.pinTab,
        onPressed: () {
          final bloc = context.read<TabsBloc>();
          if (!bloc.state.showsTabAction(tab.tabId, origin)) return;
          bloc.add(ToggleTabPin(tab.tabId, origin: origin));
        },
      ),
      if (hasMultiplePanels)
        _MoveToPanelButton(tab: tab, panels: panels, origin: origin),
      IconButton(
        icon: Icon(Icons.close, size: layout.iconSize),
        color: colors.onSurface,
        onPressed: onClose,
        tooltip: context.l10n.close,
      ),
    ];
    final narrow = context.useTabSwitcher;
    final badge = MethodBadge(method: tab.config.method, small: narrow);
    return Padding(
      padding: EdgeInsets.only(bottom: layout.tabSpacing),
      child: Semantics(
        // Keep the outer reorder key stable but retire pending button taps.
        key: ValueKey(origin),
        selected: isActive,
        child: Material(
          // Badge colors are calibrated against surface in every theme.
          color: colors.surface,
          shape: RoundedRectangleBorder(
            side: BorderSide(
              color: isActive ? colors.primary : theme.dividerColor,
              width: isActive ? layout.borderThick : layout.borderThin,
            ),
            borderRadius: radius,
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: layout.controlSpacing,
                vertical: narrow
                    ? layout.tabSpacing / 2
                    : layout.controlSpacing,
              ),
              child: narrow
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(children: [label, drag]),
                        Row(
                          children: [
                            Expanded(
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: badge,
                                ),
                              ),
                            ),
                            ...actions,
                          ],
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        badge,
                        SizedBox(width: layout.controlSpacing),
                        label,
                        ...actions,
                        drag,
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Popup menu button for moving a tab to another panel.
class _MoveToPanelButton extends StatelessWidget {
  const new({required this.tab, required this.panels, required this.origin});
  final HttpRequestTabEntity tab;
  final TabActionOrigin origin;
  final List<PanelEntity> panels;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final iconColor = theme.colorScheme.onSurface;

    return PopupMenuButton<_MoveTarget>(
      key: ValueKey('tab_move_panel_${tab.tabId}'),
      icon: Icon(Icons.open_with, size: layout.iconSize, color: iconColor),
      tooltip: context.l10n.movePanel,
      onSelected: (target) {
        final bloc = context.read<TabsBloc>();
        if (!bloc.state.showsTabAction(tab.tabId, origin)) return;
        if (target.newPanel) {
          bloc.add(MoveTabToNewPanel(tab.tabId, origin: origin));
        } else {
          bloc.add(MoveTabToPanel(tab.tabId, target.panelId!, origin: origin));
        }
      },
      itemBuilder: (context) {
        // Exclude the panel that currently owns this tab so the user cannot
        // "move" a tab to its own panel (mirrors the desktop context submenu).
        final ownerPanelId = panels
            .where((p) => p.tabs.any((t) => t.tabId == tab.tabId))
            .map((p) => p.id)
            .firstOrNull;
        final otherPanels = panels.where((p) => p.id != ownerPanelId).toList();
        return [
          for (final panel in otherPanels)
            PopupMenuItem<_MoveTarget>(
              key: ValueKey('tab_move_to_panel_${panel.id}'),
              value: _MoveTarget(panelId: panel.id),
              child: Text(panel.name),
            ),
          PopupMenuItem<_MoveTarget>(
            key: ValueKey('tab_move_to_new_panel_${tab.tabId}'),
            value: const _MoveTarget(newPanel: true),
            child: Text(context.l10n.newPanelTitle),
          ),
        ];
      },
    );
  }
}

/// Simple value class to discriminate between "move to existing panel" and
/// "move to a brand-new panel" inside the popup menu.
class _MoveTarget {
  const new({this.panelId, this.newPanel = false});
  final String? panelId;
  final bool newPanel;
}

class _Footer extends StatelessWidget {
  const new({required this.onNewTab, required this.onDismiss});
  final VoidCallback onNewTab;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Container(
      padding: EdgeInsets.all(layout.pagePadding / 2),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: theme.dividerColor, width: layout.borderThick),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: context.appDecoration.wrapInteractive(
              child: ElevatedButton.icon(
                onPressed: onNewTab,
                icon: Icon(Icons.add, size: layout.iconSize),
                label: Text(context.l10n.newTabTitle),
              ),
            ),
          ),
          SizedBox(width: layout.controlSpacing),
          context.appDecoration.wrapInteractive(
            child: OutlinedButton(
              onPressed: onDismiss,
              child: Text(context.l10n.close),
            ),
          ),
        ],
      ),
    );
  }
}
