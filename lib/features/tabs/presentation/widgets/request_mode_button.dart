// Keyboard and accessibility behavior for the body type choices and the
// params/headers mode toggle. The theme keeps ownership of pointer feedback.
import 'package:flutter/services.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class RequestModeButton extends StatelessWidget {
  const new({
    required this.onTap,
    required this.child,
    this.selected,
    super.key,
  });

  final VoidCallback onTap;
  final Widget child;

  /// Set only for choices within the mutually exclusive body type selector.
  final bool? selected;

  static const _activationKeys = [
    SingleActivator(LogicalKeyboardKey.enter),
    SingleActivator(LogicalKeyboardKey.numpadEnter),
    SingleActivator(LogicalKeyboardKey.space),
  ];

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // Leave modified shortcuts (including Send) to the app. Swallow repeats:
    // holding the key must not immediately toggle the editor back.
    final keyboard = HardwareKeyboard.instance;
    if (!_activationKeys.any((key) => key.accepts(event, keyboard))) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) onTap();
    return KeyEventResult.handled;
  }

  BoxDecoration _focusRing(BuildContext context) {
    if (!Focus.of(context).hasPrimaryFocus) return const BoxDecoration();
    final palette = context.appPalette;
    return BoxDecoration(
      borderRadius: BorderRadius.circular(context.appShape.buttonRadius),
      border: Border.all(
        width: context.appLayout.borderHeavy,
        color: selected == true
            ? palette.onColor(palette.selectorActive)
            : AppPalette.focusInk(Theme.of(context).colorScheme),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final target = context.appDecoration.wrapInteractive(
      onTap: onTap,
      child: child,
    );
    return Focus(
      onKeyEvent: _onKey,
      child: Semantics(
        button: true,
        selected: selected,
        inMutuallyExclusiveGroup: selected != null,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Builder(
            builder: (context) => DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: _focusRing(context),
              child: target,
            ),
          ),
        ),
      ),
    );
  }
}
