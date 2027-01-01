// Paint keyboard focus inside a control, above opaque backgrounds. Use as
// the direct child of an InkWell so only its own focus draws the outline.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class AppFocusOutline extends StatelessWidget {
  const new({required this.child, this.color, super.key});

  final Widget child;
  final Color? color;

  static BorderSide _edge(BuildContext context, Color? color) {
    final layout = context.appLayout;
    return BorderSide(
      color: color ?? AppPalette.focusInk(Theme.of(context).colorScheme),
      width: MediaQuery.highContrastOf(context)
          ? layout.borderHeavy
          : layout.borderThick,
    );
  }

  /// Follow the button's own focus and shape without adding a focus node.
  static ButtonStyle iconStyle(BuildContext context, {Color? color}) {
    final edge = _edge(context, color);
    return ButtonStyle(
      side: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.focused) &&
                !states.contains(WidgetState.disabled)
            ? edge
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final focused = Focus.of(context).hasPrimaryFocus;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: focused
          ? BoxDecoration(
              border: Border.fromBorderSide(_edge(context, color)),
              borderRadius: BorderRadius.circular(
                context.appShape.buttonRadius,
              ),
            )
          : const BoxDecoration(),
      child: child,
    );
  }
}
