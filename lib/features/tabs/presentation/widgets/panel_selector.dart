// Tab-strip dropdown for switching/reordering/renaming virtual-desktop
// panels; opens as a manually-managed OverlayEntry (not PopupMenuButton) so
// it can host a ReorderableListView. Double-tapping the button renames the
// active panel; dropping a dragged tab (TabDragData) opens the menu in
// "move to panel" mode.
//
// Gotchas: a real double-tap's second tap often lands on the menu's own
// dismiss barrier, not the button (the barrier now covers it) —
// _handleBarrierTapUp replays that as a double-tap when it falls inside the
// captured _buttonRect within kDoubleTapTimeout (D1). Always _removeMenu()
// before assigning a new _menuEntry, or the old barrier orphans as a
// permanent input soft-lock (D2). DragTarget is typed <TabDragData>, not
// String, so a collection-node drag can't be mistakenly accepted here (D4).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_focus_outline.dart';
import 'package:getman/core/ui/widgets/escape_drag_region.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/panel_close_coordinator.dart';
import 'package:getman/features/tabs/presentation/widgets/panel_rename_coordinator.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_drag_data.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_menu_anchor.dart';
import 'package:getman/features/tabs/presentation/widgets/workspace_reorderable_list.dart';
import 'package:getman/l10n/l10n.dart';

/// The tab-strip dropdown that switches between virtual-desktop panels. Shows
/// the active panel's name (compact icon + short name on phone) and opens a
/// reorderable list of every panel with per-row rename / close affordances plus
/// an "add panel" footer. Double-tapping the button renames the active panel.
///
/// The overlay hosts a [ReorderableListView] for drag-reorder, which a
/// [PopupMenuButton]/`showMenu` can't host — so the list is rendered in a
/// manually-managed [OverlayEntry] (same pattern as the tab hover tooltip).
class PanelSelector extends StatefulWidget {
  const new({super.key});

  @override
  State<PanelSelector> createState() => _PanelSelectorState();
}

class _PanelSelectorState extends State<PanelSelector> {
  OverlayEntry? _menuEntry;

  // A monotonic timer keeps the first tap immediate and invalidates the
  // second one even when no frames have painted while the menu was open.
  Timer? _renameWindow;
  PanelActionOrigin? _lastPanel;

  /// The button's global-coordinate rect, captured when the menu opens. Once
  /// the menu is open its full-screen dismiss barrier physically covers the
  /// button, so a genuine second tap of a double-tap lands on the barrier, not
  /// the button's own `InkWell` — this rect lets the barrier's tap
  /// handler recognize that case (D1).
  Rect? _buttonRect;

  @override
  void dispose() {
    _removeMenu();
    super.dispose();
  }

  /// Single tap toggles the menu; a second tap within [kDoubleTapTimeout]
  /// reinterprets the gesture as a double-tap and renames the active panel.
  ///
  /// This only fires when BOTH taps land on the button itself (e.g. no
  /// overlay barrier has been laid out yet to intercept the second one) — the
  /// common case, where the menu's barrier already covers the button, is
  /// handled by [_handleBarrierTapUp] instead.
  void _handleTap(BuildContext context, PanelActionOrigin active) {
    final tabs = context.read<TabsBloc>();
    if (_lastPanel == active) {
      _removeMenu();
      unawaited(promptPanelRename(context, tabs, active));
      return;
    }
    _toggleMenu(context);
    if (_menuEntry == null) return;
    _lastPanel = active;
    _renameWindow = Timer(kDoubleTapTimeout, () => _lastPanel = null);
  }

  /// The menu's full-screen dismiss barrier receives every tap once the menu
  /// is open — including the second tap of a real double-tap on the button,
  /// which the barrier now physically covers. Reinterpret it as a double-tap
  /// (dismiss + rename) when it lands inside [_buttonRect] within
  /// [kDoubleTapTimeout] of the tap that opened the menu; otherwise this is a
  /// plain dismiss. Either way [_lastPanel] is cleared so a later single tap
  /// on the button is never mistaken for the second half of this gesture (a
  /// fast triple-tap must not open rename).
  void _handleBarrierTapUp(Offset globalPosition) {
    if (!mounted) return;
    final tabs = context.read<TabsBloc>();
    final original = _lastPanel;
    final rename =
        original != null &&
        tabs.state.activePanelId == original.id &&
        (_buttonRect?.contains(globalPosition) ?? false);
    _removeMenu();
    if (rename) unawaited(promptPanelRename(context, tabs, original));
  }

  void _removeMenu() {
    _renameWindow?.cancel();
    _lastPanel = null;
    _menuEntry?.remove();
    _menuEntry?.dispose();
    _menuEntry = null;
    _buttonRect = null;
  }

  void _toggleMenu(BuildContext context) {
    if (_menuEntry != null) {
      _removeMenu();
      return;
    }
    _openMenu(context);
  }

  void _openMenu(BuildContext context, {TabDragData? droppedTab}) {
    final tabsBloc = context.read<TabsBloc>();
    if (droppedTab?.matches(tabsBloc.state) == false) return;
    // Guard against an already-open menu: overwriting `_menuEntry` without
    // removing the old one would orphan its opaque barrier — a permanent
    // input soft-lock (D2).
    _removeMenu();
    final overlay = Overlay.of(context);
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    final buttonBox = context.findRenderObject() as RenderBox?;
    if (overlayBox == null || buttonBox == null) return;

    final layout = context.appLayout;
    final anchor = TabMenuAnchor.fromButton(
      button: buttonBox,
      overlay: overlayBox,
      width: layout.panelMenuWidth,
      gap: layout.panelMenuGap,
    );

    // True (device) global coordinates — compared against the barrier tap's
    // own `globalPosition` in `_handleBarrierTapUp`.
    _buttonRect = buttonBox.localToGlobal(Offset.zero) & buttonBox.size;

    // The button's BuildContext owns the TabsBloc; expose it to the overlay,
    // which lives under the root Navigator (outside this subtree).
    late final OverlayEntry entry;
    bool dismiss() {
      // The previous menu can still receive pointer-up before repaint.
      if (!mounted || !identical(_menuEntry, entry)) return false;
      _removeMenu();
      return true;
    }

    entry = OverlayEntry(
      builder: (_) => _PanelMenu(
        anchor: anchor,
        tabsBloc: tabsBloc,
        appTheme: Theme.of(context),
        onDismiss: dismiss,
        onBarrierTapUp: (point) {
          if (identical(_menuEntry, entry)) _handleBarrierTapUp(point);
        },
        droppedTab: droppedTab,
      ),
    );
    _menuEntry = entry;
    overlay.insert(entry);
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<TabsBloc, TabsState>(
      buildWhen: (p, n) =>
          !identical(p.workspaceOpening, n.workspaceOpening) ||
          p.panels != n.panels ||
          p.activePanelId != n.activePanelId,
      builder: (context, state) {
        final active = state.activePanel;
        if (active == null) return const SizedBox.shrink();
        final origin = state.panelOrigin(active);
        return _SelectorButton(
          activeName: active.name,
          onTap: () => _handleTap(context, origin),
          // When a tab is dropped onto the selector, open the panel menu in
          // "move" mode so the user can pick a target panel.
          onTabDropped: (drop) => _openMenu(context, droppedTab: drop),
        );
      },
    );
  }
}

/// The clickable chip in the tab strip showing the active panel name. Renders
/// compact (icon + short ellipsized name) on phone, full ellipsized name
/// otherwise. Wrapped in a [DragTarget] so a dragged tab (Task 9) can land on
/// it.
class _SelectorButton extends StatelessWidget {
  const new({
    required this.activeName,
    required this.onTap,
    required this.onTabDropped,
  });

  final String activeName;
  final VoidCallback onTap;
  final ValueChanged<TabDragData> onTabDropped;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final compact = context.isPhone;

    // Typed to TabDragData (not a bare String) so a collection-node drag
    // (NodeDragData) neither highlights this target nor gets accepted (D4).
    return DragTarget<TabDragData>(
      onWillAcceptWithDetails: (details) =>
          details.data.matches(context.read<TabsBloc>().state),
      onAcceptWithDetails: (details) => onTabDropped(details.data),
      builder: (context, candidate, rejected) {
        final hovering = candidate.isNotEmpty;
        return InkWell(
          key: const ValueKey('panel_selector_button'),
          borderRadius: BorderRadius.circular(context.appShape.buttonRadius),
          onTap: onTap,
          child: AppFocusOutline(
            color: hovering ? theme.colorScheme.onPrimary : null,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? layout.tabSpacing : layout.inputPadding,
                vertical: layout.inputPaddingVertical / 2,
              ),
              decoration: BoxDecoration(
                color: hovering ? theme.colorScheme.primary : null,
                border: Border.all(
                  color: theme.dividerColor,
                  width: layout.borderThin,
                ),
                borderRadius: BorderRadius.circular(
                  context.appShape.buttonRadius,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.dashboard_customize_outlined,
                    size: layout.iconSize,
                    color: hovering
                        ? theme.colorScheme.onPrimary
                        : theme.colorScheme.onSurface,
                  ),
                  // The compact TabChip already shows the panel name.
                  if (!context.useTabSwitcher) ...[
                    SizedBox(width: layout.tabSpacing),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: layout.panelLabelWidth(narrow: compact),
                      ),
                      child: Text(
                        activeName,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: layout.fontSizeSmall,
                          fontWeight: context.appTypography.titleWeight,
                          color: hovering
                              ? theme.colorScheme.onPrimary
                              : theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                  Icon(
                    Icons.arrow_drop_down,
                    size: layout.smallIconSize,
                    color: hovering
                        ? theme.colorScheme.onPrimary
                        : theme.colorScheme.onSurface,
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

/// The overlay drop-down: a dismiss barrier + an anchored card hosting the
/// reorderable panel list and the add-panel footer. Rebuilds itself off the
/// supplied [tabsBloc] so reorder / rename / close reflect immediately while
/// the overlay stays open.
class _PanelMenu extends StatelessWidget {
  const new({
    required this.anchor,
    required this.tabsBloc,
    required this.appTheme,
    required this.onDismiss,
    required this.onBarrierTapUp,
    this.droppedTab,
  });

  final TabMenuAnchor anchor;
  final TabsBloc tabsBloc;
  final ThemeData appTheme;
  final bool Function() onDismiss;

  /// Called with the tap's global position when the full-screen dismiss
  /// barrier is tapped — lets the selector tell a genuine double-tap-on-button
  /// (barrier now covers it) apart from a plain tap-outside-to-dismiss (D1).
  final ValueChanged<Offset> onBarrierTapUp;

  /// When non-null, every panel row tapping dispatches [MoveTabToPanel] instead
  /// of [SetActivePanel], and the add-footer dispatches [MoveTabToNewPanel].
  final TabDragData? droppedTab;

  @override
  Widget build(BuildContext context) {
    // The overlay is mounted above MaterialApp's Theme; re-inject the captured
    // app theme so the menu reads the same extensions as the tab strip.
    return Theme(
      data: appTheme,
      child: BlocProvider<TabsBloc>.value(
        value: tabsBloc,
        child: Stack(
          children: [
            // Full-screen tap barrier so a click outside closes the menu. Also
            // the landing spot for the second tap of a real double-tap on the
            // button (the barrier now covers it) — routed through
            // `onBarrierTapUp` so the selector can recognize that case (D1).
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) => onBarrierTapUp(details.globalPosition),
              ),
            ),
            anchor.position(
              onDismiss: onDismiss,
              autofocus: true,
              child: _PanelMenuCard(
                onDismiss: onDismiss,
                droppedTab: droppedTab,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PanelMenuCard extends StatelessWidget {
  const new({required this.onDismiss, this.droppedTab});

  final bool Function() onDismiss;
  final TabDragData? droppedTab;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    return Material(
      type: MaterialType.transparency,
      child: Container(
        // This overlay sits above other controls, without a backdrop blur.
        decoration: context.appDecoration.panelBox(
          context,
          color: theme.cardColor.a < 1
              ? theme.dialogTheme.backgroundColor
              : null,
        ),
        constraints: BoxConstraints(maxHeight: layout.quickListMaxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: BlocBuilder<TabsBloc, TabsState>(
                buildWhen: (p, n) =>
                    !identical(p.workspaceOpening, n.workspaceOpening) ||
                    p.panels != n.panels ||
                    p.activePanelId != n.activePanelId,
                builder: (context, state) {
                  // In move mode, exclude the panel that owns the dropped tab:
                  // the bloc rejects same-panel moves (_onMoveTabToPanel), so
                  // the owner row would be a silently-eaten no-op. Mirrors the
                  // other two move UIs (request_tab_chip's MOVE TO PANEL
                  // submenu, tab_switcher_sheet), which both exclude the owner.
                  final tabId = droppedTab?.tabId;
                  final panels = tabId == null
                      ? state.panels
                      : state.panels
                            .where((p) => !p.tabs.any((t) => t.tabId == tabId))
                            .toList();
                  final canClose = state.panels.length > 1;
                  return EscapeDragRegion(
                    child: WorkspaceReorderableList.panels(
                      itemCount: panels.length,
                      // The filtered move menu has no drag handles. Its
                      // indices don't identify rows in the full panel list.
                      panels: tabId == null ? PanelOrder.capture(state) : null,
                      proxyDecorator: (child, index, animation) => Material(
                        color: theme.scaffoldBackgroundColor,
                        elevation: layout.tabDragElevation,
                        child: child,
                      ),
                      itemBuilder: (context, index) {
                        final panel = panels[index];
                        return _PanelRow(
                          key: ValueKey('panel_row_${panel.id}'),
                          index: index,
                          panel: panel,
                          origin: state.panelOrigin(panel),
                          isActive: panel.id == state.activePanelId,
                          canClose: canClose,
                          onDismiss: onDismiss,
                          droppedTab: droppedTab,
                        );
                      },
                    ),
                  );
                },
              ),
            ),
            Divider(height: layout.borderThin, color: theme.dividerColor),
            _AddPanelFooter(onDismiss: onDismiss, droppedTab: droppedTab),
          ],
        ),
      ),
    );
  }
}

/// One row in the panel menu: drag handle + active check + name + tab-count,
/// with rename (pencil) and close (✕) affordances. The ✕ is omitted when only
/// one panel remains (you can't close the last panel).
class _PanelRow extends StatelessWidget {
  const new({
    required this.index,
    required this.panel,
    required this.origin,
    required this.isActive,
    required this.canClose,
    required this.onDismiss,
    this.droppedTab,
    super.key,
  });

  final int index;
  final PanelEntity panel;
  final PanelActionOrigin origin;
  final bool isActive;
  final bool canClose;
  final bool Function() onDismiss;

  /// When non-null, tapping this row dispatches [MoveTabToPanel] instead of
  /// [SetActivePanel].
  final TabDragData? droppedTab;

  void _rename(BuildContext context) {
    final bloc = context.read<TabsBloc>();
    final surface = Navigator.of(context, rootNavigator: true).context;
    if (!onDismiss()) return;
    unawaited(promptPanelRename(surface, bloc, origin));
  }

  void _close(BuildContext context) {
    // The overlay row's context is about to be unmounted by [onDismiss]; the
    // close coordinator awaits across several dialogs and guards each step with
    // `context.mounted`, so it must run against a context that OUTLIVES the
    // overlay (otherwise the dirty-tab paths abort after the first await and
    // the panel is never removed). Capture the root navigator's context — it
    // sits below every bloc/`TabDirtyChecker` provider and stays mounted while
    // the dialogs (pushed on that same root navigator) are open.
    final stableContext = Navigator.of(context, rootNavigator: true).context;
    final panelId = panel.id;
    // Dismiss the overlay first so its barrier doesn't sit over the dialogs.
    if (!onDismiss()) return;
    unawaited(closePanelWithSavePrompt(stableContext, panelId, origin: origin));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    final style = AppFocusOutline.iconStyle(context);
    return InkWell(
      key: ValueKey(origin),
      onTap: () {
        final bloc = context.read<TabsBloc>();
        if (!onDismiss()) return;
        final drop = droppedTab;
        if (drop == null) {
          bloc.add(SetActivePanel(panel.id));
        } else if (drop.matches(bloc.state)) {
          bloc.add(MoveTabToPanel(drop.tabId, panel.id, origin: drop.origin));
        }
      },
      child: AppFocusOutline(
        child: Semantics(
          selected: isActive,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: layout.inputPadding,
              vertical: layout.inputPaddingVertical,
            ),
            child: Row(
              children: [
                // Put the grip before the label so the center always selects.
                // A drop opens a target picker without the source panel.
                // Hide reorder because these indices no longer map to the
                // full panel list.
                if (droppedTab == null)
                  ReorderableDragStartListener(
                    index: index,
                    child: SizedBox.square(
                      dimension: layout.controlHeight,
                      child: Icon(
                        Icons.drag_handle,
                        size: layout.smallIconSize,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (isActive)
                  Icon(
                    Icons.check,
                    size: layout.smallIconSize,
                    color: AppPalette.focusInk(theme.colorScheme),
                  )
                else
                  SizedBox(width: layout.smallIconSize),
                SizedBox(width: layout.tabSpacing),
                Expanded(
                  child: Text(
                    panel.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: layout.fontSizeNormal,
                      fontWeight: isActive
                          ? context.appTypography.titleWeight
                          : context.appTypography.bodyWeight,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                SizedBox(width: layout.tabSpacing),
                Text(
                  '${panel.tabs.length}',
                  style: TextStyle(
                    fontSize: layout.fontSizeSmall,
                    fontWeight: context.appTypography.titleWeight,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                SizedBox(width: layout.tabSpacing),
                IconButton(
                  key: ValueKey('panel_rename_${panel.id}'),
                  style: style,
                  icon: Icon(Icons.edit, size: layout.smallIconSize),
                  tooltip: context.l10n.renameLabel,
                  color: theme.colorScheme.onSurface,
                  visualDensity: VisualDensity.compact,
                  constraints: BoxConstraints.tightFor(
                    width: layout.controlHeight,
                    height: layout.controlHeight,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: () => _rename(context),
                ),
                if (canClose)
                  IconButton(
                    key: ValueKey('panel_close_${panel.id}'),
                    style: style,
                    icon: Icon(Icons.close, size: layout.smallIconSize),
                    tooltip: context.l10n.closePanel,
                    color: theme.colorScheme.error,
                    visualDensity: VisualDensity.compact,
                    constraints: BoxConstraints.tightFor(
                      width: layout.controlHeight,
                      height: layout.controlHeight,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: () => _close(context),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddPanelFooter extends StatelessWidget {
  const new({required this.onDismiss, this.droppedTab});

  final bool Function() onDismiss;

  /// When non-null, tapping dispatches [MoveTabToNewPanel] instead of
  /// [AddPanel].
  final TabDragData? droppedTab;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final tooltip = kIsWeb || context.isPhone
        ? context.l10n.newPanel
        : context.l10n.panelTooltip(
            shortcutHint(AppShortcutAction.newPanel, useMeta: useMetaShortcuts),
          );

    return Tooltip(
      message: tooltip,
      child: InkWell(
        key: const ValueKey('panel_add_button'),
        onTap: () {
          final bloc = context.read<TabsBloc>();
          if (!onDismiss()) return;
          final drop = droppedTab;
          if (drop == null) {
            bloc.add(const AddPanel());
          } else if (drop.matches(bloc.state)) {
            bloc.add(MoveTabToNewPanel(drop.tabId, origin: drop.origin));
          }
        },
        child: AppFocusOutline(
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: layout.inputPadding,
              vertical: layout.inputPaddingVertical,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.add,
                  size: layout.smallIconSize,
                  color: theme.colorScheme.onSurface,
                ),
                SizedBox(width: layout.tabSpacing),
                Text(
                  context.l10n.newPanel,
                  style: TextStyle(
                    fontSize: layout.fontSizeNormal,
                    fontWeight: context.appTypography.titleWeight,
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
