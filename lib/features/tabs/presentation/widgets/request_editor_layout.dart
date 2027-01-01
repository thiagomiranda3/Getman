// A short keyboard viewport must still leave space for the editor. Keep
// surrounding controls at natural height until they need their own scroll.
// Keep both subtrees mounted through keyboard and window transitions.
import 'dart:math' as math;

import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class RequestEditorLayout extends StatelessWidget {
  const new({
    required this.controls,
    required this.child,
    required this.reserve,
    this.below = false,
    this.alignEnd = false,
    this.minControlsHeight,
    super.key,
  });

  final Widget? controls;
  final Widget child;
  final double reserve;
  final bool below;
  final bool alignEnd;
  final double? minControlsHeight;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final height = bounds.maxHeight;
      final minimum = math.min(
        minControlsHeight ?? context.appLayout.controlHeight,
        height / 2,
      );
      final toolbar = controls == null
          ? null
          : ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(minimum, height - reserve),
              ),
              child: SingleChildScrollView(
                primary: false,
                reverse: alignEnd,
                child: controls,
              ),
            );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!below) ?toolbar,
          Expanded(child: child),
          if (below) ?toolbar,
        ],
      );
    },
  );
}
