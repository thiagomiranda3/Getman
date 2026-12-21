// Geometry shared by the two dropdowns at the trailing edge of the tab
// strip. Preserve the inset when the window changes width, and constrain
// the scrollable card to the space above the keyboard without moving focus.
import 'package:flutter/services.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class TabMenuAnchor {
  const new _(this._right, this._top, this._width);

  factory fromButton({
    required RenderBox button,
    required RenderBox overlay,
    required double width,
    required double gap,
  }) {
    final corner = button.localToGlobal(
      button.size.bottomRight(Offset.zero),
      ancestor: overlay,
    );
    return TabMenuAnchor._(
      overlay.size.width - corner.dx,
      corner.dy + gap,
      width,
    );
  }

  final double _right;
  final double _top;
  final double _width;

  Widget position({
    required VoidCallback onDismiss,
    required Widget child,
    bool autofocus = false,
  }) => Positioned.fill(
    child: LayoutBuilder(
      builder: (context, constraints) {
        final bottom = MediaQuery.viewInsetsOf(context).bottom;
        final width = _width.clamp(0.0, constraints.maxWidth);
        final right = _right.clamp(0.0, constraints.maxWidth - width);
        final height = (constraints.maxHeight - bottom).clamp(
          0.0,
          constraints.maxHeight,
        );
        final minSpace = context.appLayout.tabMenuMinHeight;
        final top = _top.clamp(0.0, (height - minSpace).clamp(0.0, height));
        return Padding(
          padding: EdgeInsets.only(top: top, right: right, bottom: bottom),
          child: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              width: width,
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape): onDismiss,
                },
                // Overlay entries sit outside the route's focus scope. The
                // search field can claim focus here without stealing it back
                // from a dialog on the next rebuild.
                child: FocusScope(
                  child: Focus(
                    autofocus: autofocus,
                    skipTraversal: true,
                    child: context.appDecoration.menu(child),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}
