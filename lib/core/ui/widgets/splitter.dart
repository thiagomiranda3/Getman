// Draggable pane-divider handle (vertical or horizontal); reports drag
// delta via onUpdate and commits via onEnd, which also fires on a
// contested-drag cancel so the caller's local split-ratio override doesn't
// shadow the persisted value for the rest of the session.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class Splitter extends StatelessWidget {
  const new({
    required this.isVertical,
    required this.onUpdate,
    super.key,
    this.onEnd,
    this.onDoubleTap,
  });
  final bool isVertical;
  final ValueChanged<double> onUpdate;
  final VoidCallback? onEnd;
  final VoidCallback? onDoubleTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final splitterSize = layout.splitterThickness;

    return GestureDetector(
      onDoubleTap: onDoubleTap,
      onPanUpdate: (details) {
        onUpdate(isVertical ? details.delta.dy : details.delta.dx);
      },
      onPanEnd: (_) => onEnd?.call(),
      // A PointerCancelEvent while the drag is still contested resolves to
      // onPanCancel (not onPanEnd). Commit here too, otherwise the caller's
      // local drag override (e.g. _localSplitRatio) shadows the persisted
      // value for the rest of the session.
      onPanCancel: () => onEnd?.call(),
      child: MouseRegion(
        cursor: isVertical
            ? SystemMouseCursors.resizeUpDown
            : SystemMouseCursors.resizeLeftRight,
        child: Container(
          width: isVertical ? double.infinity : splitterSize,
          height: isVertical ? splitterSize : double.infinity,
          color: Colors.transparent,
          child: Center(
            child: Container(
              width: isVertical
                  ? layout.splitterGrabSize
                  : layout.splitterLineSize,
              height: isVertical
                  ? layout.splitterLineSize
                  : layout.splitterGrabSize,
              decoration: BoxDecoration(
                color: theme.dividerColor.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(
                  context.appShape.panelRadius / 2,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
