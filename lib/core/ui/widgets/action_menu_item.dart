// Shared popup action layout for the sidebar, editor and response tree.
// Flexible labels can wrap in translated menus without moving the icon.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';

/// Anchor menus in the owning Navigator's coordinate system. RelativeRect's
/// right and bottom values measure distance from those edges of the overlay.
RelativeRect actionMenuPosition(BuildContext context, Offset globalPoint) {
  final box =
      Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  final local = box.globalToLocal(globalPoint);
  return RelativeRect.fromRect(local & Size.zero, Offset.zero & box.size);
}

/// Open the focused item's context menu at its lower edge. Keeping the
/// bindings inside the item leaves text fields and other shortcuts alone.
class ActionMenuShortcuts extends StatelessWidget {
  const new({required this.onOpen, required this.child, super.key});

  final ValueChanged<Offset> onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    void open() {
      final box = context.findRenderObject()! as RenderBox;
      onOpen(box.localToGlobal(box.size.bottomCenter(Offset.zero)));
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(
          LogicalKeyboardKey.contextMenu,
          includeRepeats: false,
        ): open,
        const SingleActivator(
          LogicalKeyboardKey.f10,
          shift: true,
          includeRepeats: false,
        ): open,
      },
      child: child,
    );
  }
}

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
