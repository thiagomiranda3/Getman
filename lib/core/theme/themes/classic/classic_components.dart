// Classic keeps the HTTP verb legible on a quiet, lightly tinted tag.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

Widget classicMethodBadge(
  BuildContext context, {
  required String method,
  bool small = false,
}) {
  final layout = context.appLayout;
  final ink = context.appPalette.methodColor(method);
  return Container(
    constraints: small
        ? BoxConstraints(minWidth: layout.tabActionSize * 2 + layout.tabSpacing)
        : null,
    padding: EdgeInsets.symmetric(
      horizontal: layout.badgePaddingHorizontal,
      vertical: layout.badgePaddingVertical,
    ),
    decoration: BoxDecoration(
      color: ink.withValues(alpha: .09),
      borderRadius: BorderRadius.circular(context.appShape.inputRadius),
    ),
    child: Text(
      method,
      textAlign: TextAlign.center,
      style: TextStyle(
        color: ink,
        fontFamily: context.appTypography.codeFontFamily,
        fontWeight: context.appTypography.titleWeight,
        fontSize: small ? layout.fontSizeSmall : layout.fontSizeNormal,
      ),
    ),
  );
}

Widget classicSurface(
  BuildContext context, {
  required Widget child,
  String? title,
  String? code,
  bool accent = false,
}) => Container(
  clipBehavior: Clip.antiAlias,
  decoration: context.appDecoration.panelBox(context),
  child: child,
);
