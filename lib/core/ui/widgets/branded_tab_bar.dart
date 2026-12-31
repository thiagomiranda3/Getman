// Shared section navigation in the editors, sidebar and settings.
import 'dart:math' as math;

import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';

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
    Widget buildBar(EdgeInsetsGeometry? insets) => TabBar(
      controller: controller,
      dividerColor: Colors.transparent,
      isScrollable: isScrollable,
      tabAlignment: tabAlignment ?? (isScrollable ? TabAlignment.start : null),
      padding: padding,
      labelPadding: insets,
      indicator: indicator,
      labelColor: defaults?.labelColor ?? theme.colorScheme.onPrimary,
      unselectedLabelColor:
          defaults?.unselectedLabelColor ?? theme.colorScheme.onSurface,
      labelStyle: style,
      tabs: [
        for (final (index, label) in labels.indexed)
          Tab(
            height: tabHeight,
            key: tabKeyPrefix == null
                ? null
                : ValueKey('${tabKeyPrefix}_tab_${tabIds?[index] ?? label}'),
            text: label,
          ),
      ],
    );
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
