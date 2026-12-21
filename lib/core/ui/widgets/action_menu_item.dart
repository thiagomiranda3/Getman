// Shared popup action layout for the sidebar, editor and response tree.
// Flexible labels can wrap in translated menus without moving the icon.
import 'dart:math' as math;

import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';

PopupMenuItem<T> actionMenuItem<T>(
  BuildContext context,
  T value,
  String label,
  IconData icon, {
  bool destructive = false,
  bool enabled = true,
  Key? key,
  String? tooltip,
}) {
  final layout = context.appLayout;
  final content = actionMenuLabel(
    context,
    label,
    icon,
    destructive: destructive,
    enabled: enabled,
  );
  return PopupMenuItem<T>(
    key: key,
    enabled: enabled,
    value: value,
    height: math.max(layout.controlHeight, context.touchTargetMin),
    padding: EdgeInsets.symmetric(horizontal: layout.inputPadding),
    child: tooltip == null
        ? content
        : Tooltip(message: tooltip, child: content),
  );
}

Widget actionMenuLabel(
  BuildContext context,
  String label,
  IconData icon, {
  bool destructive = false,
  bool enabled = true,
}) {
  final theme = Theme.of(context);
  final layout = context.appLayout;
  final color = !enabled
      ? theme.disabledColor
      : destructive
      ? theme.colorScheme.error
      : theme.colorScheme.onSurface;
  final row = Row(
    spacing: layout.controlSpacing,
    children: [
      Icon(icon, color: color, size: layout.smallIconSize),
      Flexible(
        child: Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: layout.fontSizeNormal,
            fontWeight: context.appTypography.titleWeight,
          ),
        ),
      ),
    ],
  );
  return context.appDecoration.menu(row, item: true);
}
