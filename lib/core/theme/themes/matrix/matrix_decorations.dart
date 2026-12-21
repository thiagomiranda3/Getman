// Matrix workspace chrome. The top rail marks the active request, while
// the section tabs use the green underline from TabBarThemeData.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/themes/matrix/matrix_ambient.dart';
import 'package:getman/core/theme/themes/shared/subtle_press.dart';
import 'package:getman/core/ui/material.dart';

AppDecoration matrixDecoration({required bool reduceEffects}) => AppDecoration(
  useTabBarTheme: true,
  hasIllustratedBackground: true,
  panelBox: _panel,
  tabShape: _tab,
  wrapInteractive: ({required child, onTap, scaleDown}) => SubtlePress(
    onTap: onTap,
    scaleDown: scaleDown,
    animate: !reduceEffects,
    child: child,
  ),
  scaffoldBackground: (context, {required child}) => MatrixRain(
    animate: !reduceEffects && !MediaQuery.disableAnimationsOf(context),
    child: child,
  ),
);

BoxDecoration _panel(
  BuildContext context, {
  Color? color,
  double? borderWidth,
  double? offset,
  BorderRadius? borderRadius,
}) {
  final theme = Theme.of(context);
  return BoxDecoration(
    color: color ?? theme.cardColor,
    borderRadius:
        borderRadius ?? BorderRadius.circular(context.appShape.panelRadius),
    border: Border.all(
      color: theme.dividerColor,
      width: borderWidth ?? context.appLayout.borderThin,
    ),
  );
}

BoxDecoration _tab(
  BuildContext context, {
  required bool active,
  required bool hovered,
  required bool isFirst,
}) {
  final theme = Theme.of(context);
  final rule = BorderSide(color: theme.dividerColor);
  final accent = theme.colorScheme.primary;
  return BoxDecoration(
    color: Color.alphaBlend(
      accent.withValues(
        alpha: active
            ? .12
            : hovered
            ? .06
            : 0,
      ),
      theme.cardColor,
    ),
    border: Border(
      top: BorderSide(
        color: active ? accent : Colors.transparent,
        width: context.appLayout.borderThick,
      ),
      left: isFirst ? rule : BorderSide.none,
      right: rule,
      bottom: active ? BorderSide.none : rule,
    ),
  );
}
