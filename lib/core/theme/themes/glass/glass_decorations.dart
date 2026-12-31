// A floating navigation plane for the workspace. Content uses standard
// surfaces. Nested tabs keep a small neutral selection, without another lens.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/theme/themes/glass/glass_material.dart';
import 'package:getman/core/ui/material.dart';

export 'package:getman/core/theme/themes/glass/glass_material.dart'
    show GlassWallpaper, debugGlassLastIdleFactor;

Widget glassScaffoldBackground(BuildContext context, {required Widget child}) =>
    GlassWallpaper(animate: true, child: child);
Widget glassStaticScaffoldBackground(
  BuildContext context, {
  required Widget child,
}) => GlassWallpaper(animate: false, child: child);

Widget glassNavigation(
  BuildContext context,
  NavigationSurface role,
  Widget child, {
  required bool reduced,
}) {
  final layout = context.appLayout;
  final compact = layout.isCompact;
  final inset = compact ? 6.0 : 10.0;
  final gap = compact ? 3.0 : 5.0;
  final shape = context.appShape;
  switch (role) {
    case NavigationSurface.sidebar:
      return Padding(
        padding: EdgeInsets.fromLTRB(inset, inset, 0, inset),
        child: GlassMaterial(
          curve: BorderRadius.circular(shape.sheetRadius),
          reduced: reduced,
          child: child,
        ),
      );
    case NavigationSurface.requests:
      return Padding(
        padding: EdgeInsets.only(
          top: inset,
          right: layout.pagePadding,
          left: context.useDrawerNav ? layout.pagePadding : 0,
        ),
        child: GlassMaterial(
          curve: BorderRadius.circular(shape.sheetRadius),
          reduced: reduced,
          child: SizedBox(
            height: layout.tabBarHeight,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: gap, vertical: gap),
              child: child,
            ),
          ),
        ),
      );
    case NavigationSurface.toolbar:
      return GlassMaterial(
        curve: BorderRadius.circular(shape.sheetRadius),
        reduced: reduced,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: gap, horizontal: inset),
          child: child,
        ),
      );
    case NavigationSurface.segments:
      final scheme = Theme.of(context).colorScheme;
      return Padding(
        padding: EdgeInsets.symmetric(vertical: gap, horizontal: gap),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.onSurface.withValues(alpha: .065),
            borderRadius: BorderRadius.circular(shape.buttonRadius + 3),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: SizedBox(
              height: layout.sectionTabHeight(
                scaledFontSize: MediaQuery.textScalerOf(context)
                    .scale(layout.fontSizeNormal),
                minTarget: context.touchTargetMin,
                segmented: true,
              ),
              child: child,
            ),
          ),
        ),
      );
  }
}

BoxDecoration glassPanelBox(
  BuildContext context, {
  Color? color,
  double? borderWidth,
  double? offset,
  BorderRadius? borderRadius,
}) {
  final theme = Theme.of(context);
  return BoxDecoration(
    color:
        color ??
        theme.cardColor.withValues(
          alpha: MediaQuery.highContrastOf(context) ? 1 : .97,
        ),
    borderRadius:
        borderRadius ?? BorderRadius.circular(context.appShape.panelRadius),
    border: Border.all(
      color: theme.dividerColor,
      width: borderWidth ?? context.appLayout.borderThin,
    ),
  );
}

Widget glassFrost(
  BuildContext context, {
  required Widget child,
  BorderRadius? borderRadius,
}) => GlassMaterial(
  curve: borderRadius ?? BorderRadius.circular(context.appShape.panelRadius),
  overlay: true,
  child: child,
);

Widget glassDialogSurface(
  BuildContext context, {
  required Widget child,
  required BorderRadius borderRadius,
}) => GlassMaterial(curve: borderRadius, overlay: true, child: child);

BoxDecoration _selection(bool dark, BorderRadius radius) => BoxDecoration(
  borderRadius: radius,
  gradient: LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: dark
        ? const [Color(0xCF595C65), Color(0xBA484B55)]
        : const [Color(0xFAFFFFFF), Color(0xCFFFFFFF)],
  ),
  border: Border.all(
    color: Colors.white.withValues(alpha: dark ? .19 : .85),
    width: .75,
  ),
  boxShadow: [
    BoxShadow(
      color: Colors.black.withValues(alpha: dark ? .28 : .13),
      blurRadius: 4,
      offset: const Offset(0, 1),
    ),
  ],
);

BoxDecoration glassTabShape(
  BuildContext context, {
  required bool active,
  required bool hovered,
  required bool isFirst,
}) {
  final theme = Theme.of(context);
  final radius = BorderRadius.circular(context.appShape.sheetRadius - 5);
  if (active) return _selection(theme.brightness == Brightness.dark, radius);
  return BoxDecoration(
    color: hovered ? theme.colorScheme.onSurface.withValues(alpha: .07) : null,
    borderRadius: radius,
  );
}

BoxDecoration glassSegment(bool dark, AppShape shape) =>
    _selection(dark, BorderRadius.circular(shape.buttonRadius));
