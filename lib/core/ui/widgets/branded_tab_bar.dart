// Shared section navigation in the editors, sidebar and settings.
import 'package:getman/core/theme/app_theme.dart';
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

    final bar = TabBar(
      controller: controller,
      dividerColor: Colors.transparent,
      isScrollable: isScrollable,
      tabAlignment: tabAlignment ?? (isScrollable ? TabAlignment.start : null),
      padding: padding,
      labelPadding:
          labelPadding ??
          (isScrollable
              ? EdgeInsets.symmetric(horizontal: layout.controlSpacing)
              : null),
      indicator: indicator,
      labelColor: defaults?.labelColor ?? theme.colorScheme.onPrimary,
      unselectedLabelColor:
          defaults?.unselectedLabelColor ?? theme.colorScheme.onSurface,
      labelStyle:
          defaults?.labelStyle ??
          TextStyle(
            fontSize: layout.fontSizeNormal,
            fontWeight: context.appTypography.displayWeight,
            overflow: TextOverflow.fade,
          ),
      tabs: [
        for (final (index, label) in labels.indexed)
          Tab(
            key: tabKeyPrefix == null
                ? null
                : ValueKey('${tabKeyPrefix}_tab_${tabIds?[index] ?? label}'),
            text: label,
          ),
      ],
    );
    return context.appDecoration.navigationSurface?.call(
          context,
          NavigationSurface.segments,
          bar,
        ) ??
        bar;
  }
}
