// The AppDecoration theme extension: panelBox (hard-shadow/thick-border
// panel), tabShape (per-tab chrome), wrapInteractive (tap animation
// wrapper), scaffoldBackground (ambient), plus the optional frost
// (frosted-glass blur), brandedTabIndicator (BrandedTabBar selected-tab
// override), navigationSurface (floating chrome) and dialogSurface. frost /
// brandedTabIndicator / dialogSurface default to identity/null, so only
// themes that opt in (chiefly Liquid Glass, plus AURIS for
// brandedTabIndicator) are affected.
import 'package:getman/core/ui/material.dart';

typedef PanelBoxBuilder = BoxDecoration Function(
  BuildContext context, {
  Color? color,
  double? borderWidth,
  double? offset,
  BorderRadius? borderRadius,
});

typedef TabShapeBuilder = BoxDecoration Function(
  BuildContext context, {
  required bool active,
  required bool hovered,
  required bool isFirst,
});

typedef InteractiveWrapper = Widget Function({
  required Widget child,
  VoidCallback? onTap,
  double? scaleDown,
});

typedef ScaffoldBackgroundWrapper = Widget Function(
  BuildContext context, {
  required Widget child,
});

/// Navigation and editing have different material requirements. A theme
/// can take over the outer frame without changing the controls or their keys.
enum NavigationSurface { sidebar, requests, toolbar, segments }

typedef NavigationSurfaceBuilder = Widget Function(
  BuildContext context,
  NavigationSurface role,
  Widget child,
);

typedef FrostWrapper = Widget Function(
  BuildContext context, {
  required Widget child,
  BorderRadius? borderRadius,
});

/// Per-theme frosted dialog surface. When non-null, `ResponsiveDialogScaffold`
/// renders the centered dialog as a custom card built from this (clip + blur +
/// translucent fill) instead of a plain `AlertDialog`. Null for every theme
/// that uses an opaque dialog (all themes except Liquid Glass at full effects).
typedef DialogSurfaceBuilder = Widget Function(
  BuildContext context, {
  required Widget child,
  required BorderRadius borderRadius,
});

/// Default [FrostWrapper]: returns [child] unchanged. Themes that don't frost
/// (everything except Liquid Glass) inherit this via the constructor default,
/// so they are completely unaffected by the hook.
Widget _identityFrost(
  BuildContext context, {
  required Widget child,
  BorderRadius? borderRadius,
}) => child;

/// A menu card or the contents of one native popup entry.
typedef MenuSurface = Widget Function(Widget child, {bool item});
typedef ResponseArt = Widget Function(BuildContext context, Size available);

class AppDecoration extends ThemeExtension<AppDecoration> {
  const new({
    required this.panelBox,
    required this.tabShape,
    required this.wrapInteractive,
    required this.scaffoldBackground,
    this.frost = _identityFrost,
    this.brandedTabIndicator,
    this.useTabBarTheme = false,
    this.hasIllustratedBackground = false,
    this.dialogSurface,
    this.navigationSurface,
    this.menuSurface,
    this.responseArt,
  });
  final PanelBoxBuilder panelBox;
  final TabShapeBuilder tabShape;
  final InteractiveWrapper wrapInteractive;
  final ScaffoldBackgroundWrapper scaffoldBackground;

  /// Wraps a floating overlay in blur (`ClipRRect` + `BackdropFilter`).
  /// Identity for every theme except Liquid Glass.
  final FrostWrapper frost;

  /// Use the theme’s tab indicator and ink together for neutral navigation.
  final bool useTabBarTheme;

  /// Add a reading surface behind bare labels that overlap artwork.
  final bool hasIllustratedBackground;

  /// Optional override for `BrandedTabBar`'s selected-tab indicator. When null
  /// (e.g. Brutalist) BrandedTabBar keeps its signature solid filled
  /// look. AURIS supplies a
  /// light-filled tab (its `primaryColor` defaults dark, which would leave the
  /// label unreadable). The `topBorder` argument is honored by the override so
  /// the Settings tab strip — which frames the tabs with its own dividers — can
  /// drop the top edge (see `BrandedTabBar.topIndicatorBorder`).
  final Decoration Function(BuildContext context, {bool topBorder})?
  brandedTabIndicator;

  /// See [DialogSurfaceBuilder]. Glass sets this at full effects; everything
  /// else leaves it null and keeps the standard `AlertDialog`.
  final DialogSurfaceBuilder? dialogSurface;
  final NavigationSurfaceBuilder? navigationSurface;
  final MenuSurface? menuSurface;
  final ResponseArt? responseArt;

  Widget menu(Widget child, {bool item = false}) =>
      menuSurface?.call(child, item: item) ?? child;

  @override
  AppDecoration copyWith({
    PanelBoxBuilder? panelBox,
    TabShapeBuilder? tabShape,
    InteractiveWrapper? wrapInteractive,
    ScaffoldBackgroundWrapper? scaffoldBackground,
    FrostWrapper? frost,
    Decoration Function(BuildContext context, {bool topBorder})?
    brandedTabIndicator,
    bool? useTabBarTheme,
    bool? hasIllustratedBackground,
    DialogSurfaceBuilder? dialogSurface,
    NavigationSurfaceBuilder? navigationSurface,
    MenuSurface? menuSurface,
    ResponseArt? responseArt,
  }) {
    return AppDecoration(
      panelBox: panelBox ?? this.panelBox,
      tabShape: tabShape ?? this.tabShape,
      wrapInteractive: wrapInteractive ?? this.wrapInteractive,
      scaffoldBackground: scaffoldBackground ?? this.scaffoldBackground,
      frost: frost ?? this.frost,
      brandedTabIndicator: brandedTabIndicator ?? this.brandedTabIndicator,
      useTabBarTheme: useTabBarTheme ?? this.useTabBarTheme,
      hasIllustratedBackground:
          hasIllustratedBackground ?? this.hasIllustratedBackground,
      dialogSurface: dialogSurface ?? this.dialogSurface,
      navigationSurface: navigationSurface ?? this.navigationSurface,
      menuSurface: menuSurface ?? this.menuSurface,
      responseArt: responseArt ?? this.responseArt,
    );
  }

  @override
  AppDecoration lerp(ThemeExtension<AppDecoration>? other, double t) => this;
}
