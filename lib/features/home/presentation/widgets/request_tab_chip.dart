// One tab chip in the desktop/tablet tab strip: title + dirty marker + close
// button, drag-reorderable and long-press-draggable onto the panel selector.
// The hover card follows the tab via a route-local portal. Right-click (or
// two-finger tap) opens a context menu with CLOSE / CLOSE OTHERS / CLOSE TO
// THE LEFT|RIGHT (each gated behind an unsaved-changes confirm when any
// affected tab is dirty) / CLOSE SAVED TABS (bulk-closes non-dirty tabs onto
// the reopen stack, never prompts) / REOPEN CLOSED TAB (disabled when the
// stack is empty) / DUPLICATE / COPY URL / REVERT CHANGES (dirty linked tabs
// only, confirms before discarding) / MOVE TO PANEL.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/action_menu_item.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/home/presentation/widgets/request_tab_menu.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/live_tabs_builder.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_drag_data.dart';
import 'package:getman/l10n/l10n.dart';

/// Delay before the hover tooltip appears, so a quick pass across the tab
/// strip doesn't flash it. Durations aren't part of the theme extensions; this
/// matches the other hardcoded Durations already in this file.
const Duration _tabTooltipDelay = Duration(milliseconds: 500);

// Pointer and tooltip callbacks can outlive several sends.
typedef _TabLabel = ({String tabId, String url, String? title});

_TabLabel _label(HttpRequestTabEntity tab) => (
  tabId: tab.tabId,
  url: tab.config.url,
  title: tab.collectionName ?? (tab.config.url.isEmpty ? null : tab.config.url),
);

class RequestTabChip extends StatefulWidget {
  const new({
    required this.tabId,
    required this.index,
    required this.isActive,
    required this.onTap,
    required this.onClose,
    super.key,
  });
  final String tabId;
  final int index;
  final bool isActive;
  final VoidCallback onTap;
  final Future<bool> Function() onClose;

  @override
  State<RequestTabChip> createState() => _RequestTabChipState();
}

class _RequestTabChipState extends State<RequestTabChip>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _sizeController;
  late final Animation<double> _sizeAnimation;
  bool _isClosing = false;
  bool _isHovered = false;
  bool _isFocused = false;
  final _tooltip = OverlayPortalController();
  Timer? _tooltipTimer;
  int? _tooltipView;
  bool _awaitingHover = false;

  @override
  void initState() {
    super.initState();
    _sizeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _sizeAnimation = CurvedAnimation(
      parent: _sizeController,
      curve: Curves.easeOutCubic,
    );
    // A zero-width first layout makes the horizontal sliver construct
    // every restored tab to fill its viewport. Animate only on close.
    _sizeController.value = 1;
  }

  @override
  void dispose() {
    _hideTooltip();
    _sizeController.dispose();
    super.dispose();
  }

  bool _closeRequestInFlight = false;

  Future<void> _handleClose() async {
    // Set synchronously: _isClosing only flips after the (possibly dialog-
    // showing) onClose await, so a double-click would otherwise pass the
    // guard twice and stack two confirm dialogs.
    if (_isClosing || _closeRequestInFlight) return;
    final tabs = context.read<TabsBloc>();
    final id = widget.tabId;
    final original = tabs.state.tabs.byId(id);
    if (original == null) return;
    final reviewed = tabs.openRevision(original);
    final animate = !MediaQuery.disableAnimationsOf(context);
    _hideTooltip();
    _closeRequestInFlight = true;
    try {
      final confirmed = await widget.onClose();
      if (!confirmed) return;
      _isClosing = true;
    } finally {
      _closeRequestInFlight = false;
    }
    if (animate && mounted) {
      try {
        await _sizeController.reverse().orCancel;
      } on TickerCanceled {
        // A scroll or panel switch recycled the chip after confirmation.
        // The close still belongs to this tab, independent of its position.
      }
    }
    if (tabs.isClosed) return;
    // Check the approved version in event order, even with motion disabled.
    final accepted = Completer<bool>();
    tabs.add(
      RemoveTab(
        id,
        approvedConfig: original.config,
        approvedRevision: reviewed,
        accepted: accepted,
      ),
    );
    if (!await accepted.future && mounted) {
      _isClosing = false;
      _sizeController.value = 1;
    }
  }

  KeyEventResult _dismissTooltip(KeyEvent event) {
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.escape ||
            event.logicalKey == LogicalKeyboardKey.tab)) {
      // Ctrl+Tab opens its preview without pushing a new route.
      _hideTooltip();
    }
    // The focused control or switcher still owns the key.
    return KeyEventResult.ignored;
  }

  void _scheduleTooltip() {
    _hideTooltip();
    if (_isClosing || _closeRequestInFlight) return;
    final binding = WidgetsBinding.instance;
    final state = binding.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    // Observe only the active hover, including its quiet delay.
    _tooltipView = View.of(context).viewId;
    binding.addObserver(this);
    FocusManager.instance
      ..addEarlyKeyEventHandler(_dismissTooltip)
      ..addListener(_hideTooltip);
    _tooltipTimer = Timer(_tabTooltipDelay, _tooltip.show);
  }

  void _hideTooltip() {
    _awaitingHover = false;
    if (_tooltipView == null) return;
    _tooltipView = null;
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance
      ..removeEarlyKeyEventHandler(_dismissTooltip)
      ..removeListener(_hideTooltip);
    _tooltipTimer?.cancel();
    _tooltipTimer = null;
    if (_tooltip.isShowing) _tooltip.hide();
  }

  @override
  void didChangeViewFocus(ui.ViewFocusEvent event) {
    if (event.viewId == _tooltipView &&
        event.state == ui.ViewFocusState.unfocused) {
      _hideTooltip();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _hideTooltip();
  }

  @override
  void didChangeMetrics() {
    _hideTooltip();
    // After resize the pointer can still be inside the same tab. A new
    // movement can start the usual delay, but resizing alone must not.
    _awaitingHover = _isHovered;
  }

  @override
  Widget build(BuildContext context) {
    final tabs = context.read<TabsBloc>();
    final collections = context.read<CollectionsBloc>();
    final checker = context.read<TabDirtyChecker>();
    bool dirty(HttpRequestTabEntity tab) =>
        checker(tab: tab, savedConfigs: collections.state.configById);

    return LiveTabsBuilder(
      // A quick close and reopen can keep this chip mounted. Retire the
      // hover when the tab leaves, even if the MouseRegion has no exit.
      listenWhen: (previous, next) =>
          _tooltipView != null &&
          (!identical(
                previous.openings[widget.tabId],
                next.openings[widget.tabId],
              ) ||
              next.tabs.byId(widget.tabId) == null),
      listener: (_, _) => _hideTooltip(),
      buildWhen: (prev, next) {
        final id = widget.tabId;
        if (!identical(prev.openings[id], next.openings[id])) return true;
        final before = prev.tabs.byId(id);
        final after = next.tabs.byId(widget.tabId);
        if (identical(before, after)) return false;
        if (before == null || after == null) return true;
        return before.playground != after.playground ||
            before.isPinned != after.isPinned ||
            before.config.url != after.config.url ||
            before.collectionName != after.collectionName ||
            before.collectionNodeId != after.collectionNodeId ||
            (!identical(before.config, after.config) &&
                dirty(before) != dirty(after));
      },
      builder: (context, state) {
        final tab = state.tabs.byId(widget.tabId);
        if (tab == null) return const SizedBox.shrink();
        final label = _label(tab);
        final origin = state.actionOrigin(tab);
        final playground = tab.playground != null;
        return BlocSelector<CollectionsBloc, CollectionsState, bool>(
          selector: (saved) {
            // Body edits that leave the star unchanged skip the build above.
            // Compare a new baseline with the latest edit, never that snapshot.
            final live = tabs.state.tabs.byId(widget.tabId);
            return live != null &&
                checker(tab: live, savedConfigs: saved.configById);
          },
          builder: (context, isDirty) => _chip(
            context,
            label,
            isDirty,
            origin: origin,
            playground: playground,
          ),
        );
      },
    );
  }

  Widget _chip(
    BuildContext context,
    _TabLabel tab,
    bool isDirty, {
    required TabActionOrigin origin,
    required bool playground,
  }) {
    final layout = context.appLayout;
    final title = playground
        ? context.l10n.playground
        : tab.title ?? context.l10n.newRequest;
    final displayTitle = title.length > layout.tabTitleMaxLength
        ? '${title.substring(0, layout.tabTitleMaxLength)}...'
        : title;

    final tabs = context.read<TabsBloc>();
    bool current() =>
        mounted &&
        widget.tabId == tab.tabId &&
        tabs.state.showsTabAction(tab.tabId, origin);
    void close() {
      if (current()) unawaited(_handleClose());
    }

    void action() {
      if (!current()) return;
      if (origin.pinned) {
        tabs.add(ToggleTabPin(tab.tabId, origin: origin));
      } else {
        unawaited(_handleClose());
      }
    }

    void showMenuAt(Offset position) {
      if (!current()) return;
      _hideTooltip();
      showRequestTabMenu(context, position, tab.tabId, close);
    }

    // Replacing the recognizers retires active pointers after a repaint.
    // Also guard the old callbacks for a release before the next frame.
    final face = ActionMenuShortcuts(
      key: ValueKey((tab.tabId, origin)),
      onOpen: showMenuAt,
      child: Listener(
        onPointerDown: (_) => _hideTooltip(),
        onPointerSignal: (_) => _hideTooltip(),
        onPointerPanZoomStart: (_) => _hideTooltip(),
        child: GestureDetector(
          onTertiaryTapUp: (_) => close(),
          child: InkWell(
            onFocusChange: (focused) => setState(() => _isFocused = focused),
            onTap: () {
              if (!current()) return;
              _hideTooltip();
              widget.onTap();
            },
            onSecondaryTapUp: (details) => showMenuAt(details.globalPosition),
            child: Semantics(
              selected: widget.isActive,
              button: true,
              tooltip: tab.url.isEmpty ? title : '$title\n${tab.url}',
              child: _TabFace(
                title: displayTitle,
                fullTitle: title,
                tabId: tab.tabId,
                pinned: origin.pinned,
                active: widget.isActive,
                first: widget.index == 0,
                dirty: isDirty,
                hovered: _isHovered || _isFocused,
                onAction: action,
              ),
            ),
          ),
        ),
      ),
    );
    return SizeTransition(
      sizeFactor: _sizeAnimation,
      axis: Axis.horizontal,
      alignment: Alignment.topLeft,
      child: ReorderableDragStartListener(
        index: widget.index,
        // Typed to TabDragData (not a bare String) so a dragged
        // collection-tree NODE neither highlights nor gets accepted by
        // targets meant for tabs, e.g. the panel selector (D4).
        child: LongPressDraggable<TabDragData>(
          data: TabDragData(widget.tabId, origin: origin),
          feedback: _TabDragFeedback(title: displayTitle),

          childWhenDragging: Opacity(
            opacity: 0.4,
            child: MouseRegion(cursor: SystemMouseCursors.click, child: face),
          ),
          child: OverlayPortal.overlayChildLayoutBuilder(
            controller: _tooltip,
            overlayChildBuilder: (context, info) =>
                _tooltipCard(context, info, tab),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (event) {
                setState(() => _isHovered = true);
                // Dismissing a menu can move the chip under a stationary
                // pointer. Wait for actual motion before starting the delay.
                _awaitingHover = event.buttons == 0;
              },
              onHover: (_) {
                if (_awaitingHover) _scheduleTooltip();
              },
              onExit: (_) {
                setState(() => _isHovered = false);
                _hideTooltip();
              },
              child: face,
            ),
          ),
        ),
      ),
    );
  }
}

class _TabFace extends StatelessWidget {
  const new({
    required this.title,
    required this.fullTitle,
    required this.tabId,
    required this.pinned,
    required this.active,
    required this.first,
    required this.dirty,
    required this.hovered,
    required this.onAction,
  });
  final String title;
  final String fullTitle;
  final String tabId;
  final bool pinned;
  final bool active;
  final bool first;
  final bool dirty;
  final bool hovered;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final theme = Theme.of(context);
    final labelColor = active
        ? theme.tabBarTheme.labelColor
        : theme.tabBarTheme.unselectedLabelColor;
    return AnimatedContainer(
      // Avoid tweening a rounded shape into an asymmetric border.
      key: ValueKey(context.appDecoration.tabShape),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      height: layout.tabBarHeight,
      constraints: BoxConstraints(
        minWidth: layout.tabMinWidth,
        maxWidth: layout.tabMaxWidth,
      ),
      padding: EdgeInsets.symmetric(horizontal: layout.tabPaddingHorizontal),
      decoration: context.appDecoration.tabShape(
        context,
        active: active,
        hovered: hovered,
        isFirst: first,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              semanticsLabel: fullTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: layout.tabFontSize,
                color: labelColor ?? theme.colorScheme.onSurface,
                fontWeight: dirty || active
                    ? context.appTypography.displayWeight
                    : context.appTypography.bodyWeight,
              ),
            ),
          ),
          if (dirty)
            Padding(
              padding: EdgeInsets.only(left: layout.dirtyStarGap),
              child: Text(
                '*',
                style: TextStyle(
                  color: theme.colorScheme.secondary,
                  fontSize: layout.dirtyStarSize,
                  fontWeight: context.appTypography.displayWeight,
                ),
              ),
            ),
          SizedBox(width: layout.tabSpacing),
          IconButton(
            key: ValueKey('tab_close_$tabId'),
            icon: Icon(
              pinned ? Icons.push_pin : Icons.close,
              size: layout.tabCloseIconSize,
              color: labelColor ?? theme.colorScheme.onSurface,
            ),
            tooltip: pinned ? context.l10n.unpinTab : context.l10n.close,
            onPressed: onAction,
            padding: EdgeInsets.zero,

            constraints: BoxConstraints(
              minWidth: layout.tabActionSize,
              minHeight: layout.tabActionSize,
            ),
          ),
        ],
      ),
    );
  }
}

/// Small chip rendered as the drag feedback when a tab is long-pressed and
/// dragged toward the panel selector. Uses theme colors so it reads correctly
/// over any background.
class _TabDragFeedback extends StatelessWidget {
  const new({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Material(
      color: theme.colorScheme.surface,
      elevation: layout.tabDragElevation,
      borderRadius: BorderRadius.circular(context.appShape.buttonRadius),
      child: Padding(
        padding: layout.tabDragPadding,
        child: Text(
          title,
          style: TextStyle(
            fontSize: layout.fontSizeNormal,
            fontWeight: context.appTypography.titleWeight,
            color: theme.colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}

// The portal paints with the chip's route and inherits its live, projected
// label. A modal barrier gets its first frame before mouse exit is delivered.
Widget _tooltipCard(
  BuildContext context,
  OverlayChildLayoutInfo info,
  _TabLabel tab,
) {
  if (ModalRoute.isCurrentOf(context) == false ||
      !TickerMode.valuesOf(context).enabled) {
    return const SizedBox.shrink();
  }
  final chip = MatrixUtils.transformRect(
    info.childPaintTransform,
    Offset.zero & info.childSize,
  );
  final layout = context.appLayout;
  final gap = layout.tabTooltipGap;
  final insets =
      MediaQuery.paddingOf(context) +
      MediaQuery.viewInsetsOf(context) +
      EdgeInsets.all(gap);
  final bounds = insets.deflateRect(Offset.zero & info.overlaySize);
  final room =
      math.max(chip.top - bounds.top, bounds.bottom - chip.bottom) - gap;
  if (bounds.isEmpty || !chip.overlaps(bounds) || room < layout.tabBarHeight) {
    return const SizedBox.shrink();
  }
  return IgnorePointer(
    child: Padding(
      padding: insets,
      child: CustomSingleChildLayout(
        delegate: _TabTooltipPosition(chip.shift(-bounds.topLeft), gap, room),
        child: _TabTooltipCard(tab),
      ),
    ),
  );
}

class _TabTooltipPosition extends SingleChildLayoutDelegate {
  const new(this.chip, this.gap, this.room);
  final Rect chip;
  final double gap;
  final double room;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen().copyWith(maxHeight: room);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final x = chip.left.clamp(0.0, size.width - childSize.width);
    final below = chip.bottom + gap;
    final y = below + childSize.height <= size.height
        ? below
        : (chip.top - gap - childSize.height).clamp(
            0.0,
            size.height - childSize.height,
          );
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_TabTooltipPosition oldDelegate) =>
      oldDelegate.chip != chip ||
      oldDelegate.gap != gap ||
      oldDelegate.room != room;
}

class _TabTooltipCard extends StatelessWidget {
  const new(this.tab);
  final _TabLabel tab;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final typography = context.appTypography;
    final url = tab.url;
    return Material(
      type: MaterialType.transparency,
      child: context.appDecoration.frost(
        context,
        borderRadius: BorderRadius.circular(context.appShape.panelRadius),
        child: Container(
          key: ValueKey('tab_tooltip_${tab.tabId}'),
          constraints: BoxConstraints(maxWidth: layout.tabTooltipWidth),
          padding: EdgeInsets.all(layout.controlSpacing),
          decoration: context.appDecoration.panelBox(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                child: Text(
                  tab.title ?? context.l10n.newRequest,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: layout.fontSizeNormal,
                    fontWeight: typography.titleWeight,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
              if (url.isNotEmpty)
                Flexible(
                  flex: 2,
                  child: Padding(
                    padding: EdgeInsets.only(top: layout.tabSpacing),
                    child: Text(
                      url,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: layout.fontSizeSmall,
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.6,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
