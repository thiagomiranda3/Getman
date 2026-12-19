// Collections feedback borrows the terminal's green selection and cursor.
// Foreground borders leave the tree row's dimensions and hit targets intact.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

AppMotion matrixMotion({required bool reduceEffects}) {
  if (reduceEffects) return const AppMotion();
  return AppMotion(
    treeDragFeedback: (context, {required child}) => Material(
      color: Theme.of(context).cardColor,
      shape: BeveledRectangleBorder(
        side: BorderSide(color: Theme.of(context).colorScheme.primary),
        borderRadius: BorderRadius.circular(context.appShape.buttonRadius),
      ),
      child: Padding(
        padding: EdgeInsets.all(context.appLayout.tabSpacing),
        child: child,
      ),
    ),
    treeDropHighlight: (context, {required child, required active}) {
      final green = Theme.of(context).colorScheme.primary;
      return AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        foregroundDecoration: BoxDecoration(
          color: green.withValues(alpha: active ? .1 : 0),
          border: Border(
            left: BorderSide(
              color: active ? green : Colors.transparent,
              width: context.appLayout.borderHeavy,
            ),
          ),
        ),
        child: child,
      );
    },
    treeExpandFlourish: (context, {required child, required expanded}) =>
        AnimatedSlide(
          offset: expanded ? const Offset(0, .1) : Offset.zero,
          curve: Curves.easeOut,
          duration: const Duration(milliseconds: 150),
          child: child,
        ),
  );
}
