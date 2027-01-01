// Shared section navigation in the editors, sidebar and settings.
import 'dart:math' as math;
import 'dart:ui' show clampDouble;

import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, ScrollDirection;
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/horizontal_wheel_scroll.dart';

/// Shared navigation with theme-defined selection and stable tab IDs.
///
/// Used by the request config panel, the unified phone panel, the response
/// panel, and the side menu — keep the chrome here so it stays identical.
class BrandedTabBar extends StatelessWidget implements PreferredSizeWidget {
  const new({
    required this.labels,
    super.key,
    this.controller,
    this.isScrollable = false,
    this.padding,
    this.labelPadding,
    this.tabKeyPrefix,
    this.tabIds,
    this.topIndicatorBorder = true,
    this.tabAlignment,
  }) : assert(
         tabIds == null || tabIds.length == labels.length,
         'Each tab needs a stable ID',
       );
  final List<String> labels;
  final TabController? controller;
  final bool isScrollable;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? labelPadding;

  /// When false, the selected-tab indicator drops its top border. Used by the
  /// Settings tab strip, which already frames the tabs with a divider above and
  /// below, so a tab top border would double up against the upper divider.
  final bool topIndicatorBorder;

  /// Overrides the scrollable tab strip's alignment. Scrollable strips
  /// start flush with their pane. The Settings strip passes
  /// [TabAlignment.center] so its tabs sit centered with equal space on both
  /// sides. Only meaningful with [isScrollable] true.
  final TabAlignment? tabAlignment;

  /// When set, each [Tab] gets a stable `ValueKey('<prefix>_tab_<label>')` so
  /// E2E tests can target a specific tab even when labels collide across panels
  /// (e.g. request and response both have a `BODY` tab). Null leaves tabs
  /// unkeyed (the production default).
  final String? tabKeyPrefix;

  /// Stable identifiers for tabs whose display labels change with the locale.
  final List<String>? tabIds;

  @override
  Size get preferredSize => const Size.fromHeight(kTextTabBarHeight);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    // Neutral segments and underlines use theme ink. Accent fills use
    // onPrimary unless the theme supplies its own ink and indicator.
    final defaults = context.appDecoration.useTabBarTheme
        ? theme.tabBarTheme
        : null;
    final indicator =
        defaults?.indicator ??
        context.appDecoration.brandedTabIndicator?.call(
          context,
          topBorder: topIndicatorBorder,
        ) ??
        BoxDecoration(
          color: theme.primaryColor,
          border: Border(
            top: topIndicatorBorder
                ? BorderSide(
                    color: theme.dividerColor,
                    width: layout.borderThick,
                  )
                : BorderSide.none,
            left: BorderSide(
              color: theme.dividerColor,
              width: layout.borderThick,
            ),
            right: BorderSide(
              color: theme.dividerColor,
              width: layout.borderThick,
            ),
          ),
        );

    final style =
        defaults?.labelStyle ??
        TextStyle(
          fontSize: layout.fontSizeNormal,
          fontWeight: context.appTypography.displayWeight,
          overflow: TextOverflow.fade,
        );
    final tabHeight = layout.sectionTabHeight(
      scaledFontSize: MediaQuery.textScalerOf(context)
          .scale(style.fontSize ?? layout.fontSizeNormal),
      minTarget: context.touchTargetMin,
    );
    Tab label(int index) => Tab(
      height: tabHeight,
      key: tabKeyPrefix == null
          ? null
          : ValueKey('${tabKeyPrefix}_tab_${tabIds?[index] ?? labels[index]}'),
      text: labels[index],
    );

    Widget buildBar(EdgeInsetsGeometry? insets) {
      Widget buildTabs([_SectionScrollState? strip]) => TabBar(
        controller: controller,
        scrollController: strip?.scroll,
        onTap: strip?.onTap,
        onFocusChange: strip?.onFocus,
        dividerColor: Colors.transparent,
        isScrollable: isScrollable,
        tabAlignment:
            tabAlignment ?? (isScrollable ? TabAlignment.start : null),
        padding: padding,
        labelPadding: insets,
        indicator: indicator,
        labelColor: defaults?.labelColor ?? theme.colorScheme.onPrimary,
        unselectedLabelColor:
            defaults?.unselectedLabelColor ?? theme.colorScheme.onSurface,
        labelStyle: style,
        tabs: [
          for (var i = 0; i < labels.length; i++)
            if (strip == null) label(i) else strip.label(i, label(i)),
        ],
      );
      return isScrollable
          ? _SectionScroll(
              tabs: controller ?? DefaultTabController.of(context),
              gap: (insets?.horizontal ?? 0) / 2,
              builder: buildTabs,
            )
          : buildTabs();
    }

    // Spend the available width on labels before scrolling. Measure outside
    // the layout callback so dragging a splitter only recomputes the insets.
    final adapt = isScrollable && labelPadding == null && labels.isNotEmpty;
    final textWidth = adapt ? _labelWidth(context, theme, style) : 0;
    final bar = !adapt
        ? buildBar(labelPadding)
        : LayoutBuilder(
            builder: (context, bounds) {
              final room = bounds.maxWidth - (padding?.horizontal ?? 0);
              final gap = (room - textWidth) / (2 * labels.length);
              final normal = layout.controlSpacing;
              return buildBar(
                EdgeInsets.symmetric(horizontal: gap.clamp(normal / 2, normal)),
              );
            },
          );
    if (context.appDecoration.hasIllustratedBackground) {
      return Material(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(context.appShape.panelRadius),
        ),
        clipBehavior: Clip.antiAlias,
        child: bar,
      );
    }
    return context.appDecoration.navigationSurface?.call(
          context,
          NavigationSurface.segments,
          bar,
        ) ??
        bar;
  }

  double _labelWidth(BuildContext context, ThemeData theme, TextStyle style) {
    // The selected label can change weight or font. Reserve the wider
    // measurement per tab so switching sections never shifts the padding.
    final base = theme.useMaterial3
        ? theme.textTheme.titleSmall!
        : theme.primaryTextTheme.bodyLarge!;
    final selected = base.merge(style);
    final other = base.merge(theme.tabBarTheme.unselectedLabelStyle ?? style);
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      maxLines: 1,
    );
    double width(String label, TextStyle style) {
      painter
        ..text = TextSpan(text: label, style: style)
        ..layout();
      return painter.width;
    }

    var total = 0.0;
    for (final label in labels) {
      final active = width(label, selected);
      total += selected == other
          ? active
          : math.max(active, width(label, other));
    }
    painter.dispose();
    return total;
  }
}

// Use TabBar's own scroll position and leave swipes and the normal selection
// animation to Flutter. A divider changes the viewport without rebuilding the
// labels, so read the actual laid-out tab only when the metrics change.
class _SectionScroll extends StatefulWidget {
  const new({required this.tabs, required this.gap, required this.builder});

  final TabController tabs;
  final double gap;
  final Widget Function(_SectionScrollState) builder;

  @override
  State<_SectionScroll> createState() => _SectionScrollState();
}

class _SectionScrollState extends State<_SectionScroll> {
  final scroll = TabBarScrollController();
  final _anchors = <GlobalKey>[];
  int? _focused;
  late int _selected;
  bool _manual = false;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    _selected = widget.tabs.index;
    widget.tabs.addListener(_onSelection);
  }

  @override
  void didUpdateWidget(_SectionScroll oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabs == widget.tabs) return;
    oldWidget.tabs.removeListener(_onSelection);
    _selected = widget.tabs.index;
    _manual = false;
    widget.tabs.addListener(_onSelection);
  }

  @override
  void dispose() {
    widget.tabs.removeListener(_onSelection);
    scroll.dispose();
    super.dispose();
  }

  Widget label(int index, Tab tab) {
    if (_anchors.length <= index) _anchors.add(GlobalKey());
    return PreferredSize(
      key: _anchors[index],
      preferredSize: tab.preferredSize,
      child: tab,
    );
  }

  void _onSelection() {
    if (widget.tabs.index == _selected) return;
    _selected = widget.tabs.index;
    _manual = false;
    if (!_reduced || !widget.tabs.indexIsChanging) return;
    // TabBar starts its scroll from a listener on this same controller.
    final tabs = widget.tabs;
    final index = _selected;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _manual || widget.tabs != tabs || index != _selected) {
        return;
      }
      _reveal(index, stopAnimation: true);
    });
  }

  void onTap(int index) {
    _manual = false;
    if (!widget.tabs.indexIsChanging) _reveal(index);
  }

  void onFocus(bool gained, int index) {
    if (gained) {
      _focused = index;
      _manual = false;
      _reveal(index);
    } else if (_focused == index) {
      _focused = null;
    }
  }

  void _reveal(int index, {bool stopAnimation = false}) {
    if (!scroll.hasClients || index >= _anchors.length) return;
    final position = scroll.position;
    if (!position.hasContentDimensions || position.maxScrollExtent <= 0) return;
    final box = _anchors[index].currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final viewport = RenderAbstractViewport.of(box);
    final start = viewport.getOffsetToReveal(box, 0).offset;
    // Keep the label's gutter when it fits. A label wider than the
    // viewport starts at the reading edge and can still be panned.
    final free = math.max<double>(
      0,
      position.viewportDimension - box.size.width,
    );
    final gap = math.min(widget.gap, free / 2);
    final leading = start - gap;
    final trailing = leading - (free - 2 * gap);
    final target = clampDouble(
      clampDouble(position.pixels, trailing, leading),
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (position.pixels != target ||
        stopAnimation && position.isScrollingNotifier.value) {
      position.jumpTo(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    _reduced = MediaQuery.disableAnimationsOf(context);
    return NotificationListener<UserScrollNotification>(
      onNotification: (event) {
        if (event.direction != ScrollDirection.idle) _manual = true;
        return false;
      },
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (event) {
          if (event.metrics.maxScrollExtent <= 0) _manual = false;
          if (!_manual &&
              !widget.tabs.indexIsChanging &&
              widget.tabs.offset == 0) {
            _reveal(_focused ?? _selected);
          }
          return false;
        },
        child: HorizontalWheelScroll(
          controller: scroll,
          child: widget.builder(this),
        ),
      ),
    );
  }
}
