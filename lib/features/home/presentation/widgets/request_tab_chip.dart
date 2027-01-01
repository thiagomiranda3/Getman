// One tab chip in the desktop/tablet tab strip: title + dirty marker + close
// button, drag-reorderable and long-press-draggable onto the panel selector.
// Hover shows a delayed tooltip card with the full title/URL. Right-click (or
// two-finger tap) opens a context menu with CLOSE / CLOSE OTHERS / CLOSE TO
// THE LEFT|RIGHT (each gated behind an unsaved-changes confirm when any
// affected tab is dirty) / CLOSE SAVED TABS (bulk-closes non-dirty tabs onto
// the reopen stack, never prompts) / REOPEN CLOSED TAB (disabled when the
// stack is empty) / DUPLICATE / COPY URL / REVERT CHANGES (dirty linked tabs
// only, confirms before discarding) / MOVE TO PANEL.

import 'dart:async';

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
import 'package:getman/features/tabs/presentation/widgets/tab_drag_data.dart';
import 'package:getman/l10n/l10n.dart';

/// Delay before the hover tooltip appears, so a quick pass across the tab
/// strip doesn't flash it. Durations aren't part of the theme extensions; this
/// matches the other hardcoded Durations already in this file.
const Duration _tabTooltipDelay = Duration(milliseconds: 500);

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
    with SingleTickerProviderStateMixin {
  late final AnimationController _sizeController;
  late final Animation<double> _sizeAnimation;
  bool _isClosing = false;
  bool _isHovered = false;
  bool _isFocused = false;
  Timer? _tooltipTimer;
  OverlayEntry? _tooltipEntry;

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
        event.logicalKey == LogicalKeyboardKey.escape) {
      _hideTooltip();
    }
    // Escape can still dismiss a popup above the tab.
    return KeyEventResult.ignored;
  }

  void _scheduleTooltip(HttpRequestTabEntity tab) {
    if (_isClosing || _closeRequestInFlight) return;
    _hideTooltip();
    FocusManager.instance.addEarlyKeyEventHandler(_dismissTooltip);
    _tooltipTimer = Timer(_tabTooltipDelay, () => _showTooltip(tab));
  }

  void _hideTooltip() {
    FocusManager.instance.removeEarlyKeyEventHandler(_dismissTooltip);
    _tooltipTimer?.cancel();
    _tooltipTimer = null;
    _tooltipEntry?.remove();
    _tooltipEntry?.dispose();
    _tooltipEntry = null;
  }

  void _showTooltip(HttpRequestTabEntity tab) {
    if (!mounted || _tooltipEntry != null) return;
    final overlay = Overlay.of(context);
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    final tabBox = context.findRenderObject() as RenderBox?;
    if (overlayBox == null || tabBox == null) return;

    final gap = context.appLayout.tabTooltipGap;
    final tabTopLeft = tabBox.localToGlobal(Offset.zero, ancestor: overlayBox);
    final maxLeft =
        (overlayBox.size.width - context.appLayout.tabTooltipWidth - gap).clamp(
          0.0,
          double.infinity,
        );
    final left = tabTopLeft.dx.clamp(0.0, maxLeft);
    final top = tabTopLeft.dy + tabBox.size.height + gap;

    _tooltipEntry = OverlayEntry(
      builder: (_) => Positioned(
        left: left,
        top: top,
        // The bloc is passed explicitly (not looked up via the overlay's
        // context, which sits outside this chip's providers) so the card can
        // read the LIVE tab — the 500ms timer's `tab` is a builder-time
        // snapshot that goes stale if the URL is edited while hovering.
        child: IgnorePointer(
          child: _TabTooltipCard(
            tabsBloc: context.read<TabsBloc>(),
            snapshot: tab,
          ),
        ),
      ),
    );
    overlay.insert(_tooltipEntry!);
  }

  @override
  Widget build(BuildContext context) {
    final tabs = context.read<TabsBloc>();
    final collections = context.read<CollectionsBloc>();
    final checker = context.read<TabDirtyChecker>();
    bool dirty(HttpRequestTabEntity tab) =>
        checker(tab: tab, savedConfigs: collections.state.configById);

    return BlocBuilder<TabsBloc, TabsState>(
      buildWhen: (prev, next) {
        final before = prev.tabs.byId(widget.tabId);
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
        return BlocSelector<CollectionsBloc, CollectionsState, bool>(
          selector: (saved) {
            // Body edits that leave the star unchanged skip the build above.
            // Compare a new baseline with the latest edit, never that snapshot.
            final live = tabs.state.tabs.byId(widget.tabId);
            return live != null &&
                checker(tab: live, savedConfigs: saved.configById);
          },
          builder: (context, isDirty) => _chip(context, tab, isDirty),
        );
      },
    );
  }

  Widget _chip(BuildContext context, HttpRequestTabEntity tab, bool isDirty) {
    final layout = context.appLayout;
    final title = tab.playground == null
        ? tab.titleWithFallback(context.l10n.newRequest)
        : context.l10n.playground;
    final displayTitle = title.length > layout.tabTitleMaxLength
        ? '${title.substring(0, layout.tabTitleMaxLength)}...'
        : title;

    void showMenuAt(Offset position) {
      _hideTooltip();
      showRequestTabMenu(context, position, tab.tabId, _handleClose);
    }

    final face = ActionMenuShortcuts(
      onOpen: showMenuAt,
      child: Listener(
        onPointerDown: (_) => _hideTooltip(),
        onPointerSignal: (_) => _hideTooltip(),
        onPointerPanZoomStart: (_) => _hideTooltip(),
        child: GestureDetector(
          onTertiaryTapUp: (_) => _handleClose(),
          child: InkWell(
            onFocusChange: (focused) => setState(() => _isFocused = focused),
            onTap: () {
              _hideTooltip();
              widget.onTap();
            },
            onSecondaryTapUp: (details) => showMenuAt(details.globalPosition),
            child: Semantics(
              selected: widget.isActive,
              button: true,
              tooltip: tab.config.url.isEmpty
                  ? title
                  : '$title\n${tab.config.url}',
              child: _TabFace(
                title: displayTitle,
                tabId: tab.tabId,
                pinned: tab.isPinned,
                active: widget.isActive,
                first: widget.index == 0,
                dirty: isDirty,
                hovered: _isHovered || _isFocused,
                onClose: _handleClose,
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
          data: TabDragData(widget.tabId),
          feedback: _TabDragFeedback(title: displayTitle),

          childWhenDragging: Opacity(
            opacity: 0.4,
            child: MouseRegion(cursor: SystemMouseCursors.click, child: face),
          ),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (event) {
              setState(() => _isHovered = true);
              if (event.buttons == 0) _scheduleTooltip(tab);
            },
            onExit: (_) {
              setState(() => _isHovered = false);
              _hideTooltip();
            },
            child: face,
          ),
        ),
      ),
    );
  }
}

class _TabFace extends StatelessWidget {
  const new({
    required this.title,
    required this.tabId,
    required this.pinned,
    required this.active,
    required this.first,
    required this.dirty,
    required this.hovered,
    required this.onClose,
  });
  final String title;
  final String tabId;
  final bool pinned;
  final bool active;
  final bool first;
  final bool dirty;
  final bool hovered;
  final VoidCallback onClose;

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
            onPressed: pinned
                ? () => context.read<TabsBloc>().add(ToggleTabPin(tabId))
                : onClose,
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

/// The hover tooltip card: the tab's display title with the URL beneath it in a
/// muted color. Themed via the active theme's `panelBox`; the URL line is
/// omitted when the request has no URL.
///
/// Reads the LIVE tab from [tabsBloc] at build time (falling back to
/// [snapshot] if the tab vanished mid-hover): both the 500ms tooltip timer
/// and the OverlayEntry capture a builder-time snapshot, so without this a
/// URL edited while the pointer rests on the chip would keep showing the
/// pre-edit URL.
class _TabTooltipCard extends StatelessWidget {
  const new({required this.tabsBloc, required this.snapshot});

  /// Passed explicitly: the overlay's context sits outside the chip's
  /// providers, so a `context.read` lookup here would fail.
  final TabsBloc tabsBloc;

  /// The tab as captured when the tooltip was scheduled — the id source and
  /// the fallback if the tab is closed while the tooltip is visible.
  final HttpRequestTabEntity snapshot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final typography = context.appTypography;

    return BlocBuilder<TabsBloc, TabsState>(
      bloc: tabsBloc,
      // Same chrome discipline as the chip's own buildWhen: only the
      // title/URL sources matter — never response arrival / isSending.
      buildWhen: (prev, next) {
        final p = prev.tabs.byId(snapshot.tabId);
        final n = next.tabs.byId(snapshot.tabId);
        if (identical(p, n)) return false;
        if (p == null || n == null) return p != n;
        return p.config.url != n.config.url ||
            p.collectionName != n.collectionName;
      },
      builder: (context, state) {
        final tab = state.tabs.byId(snapshot.tabId) ?? snapshot;
        final url = tab.config.url;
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
                  Text(
                    tab.titleWithFallback(context.l10n.newRequest),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: layout.fontSizeNormal,
                      fontWeight: typography.titleWeight,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  if (url.isNotEmpty) ...[
                    SizedBox(height: layout.tabSpacing),
                    Text(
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
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
