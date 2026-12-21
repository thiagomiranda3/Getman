// Compact status chip shared by the response selection and diff dialogs.
// Keep the status separate from long response names on narrow screens.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class ComparisonStatusBadge extends StatelessWidget {
  const new(this.code, {super.key});

  final int code;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final palette = context.appPalette;
    final background = palette.statusAccent(code);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: layout.badgePaddingHorizontal,
        vertical: layout.badgePaddingVertical,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(context.appShape.buttonRadius),
      ),
      child: Text(
        '$code',
        style: TextStyle(
          fontSize: layout.fontSizeSmall,
          fontWeight: context.appTypography.displayWeight,
          color: palette.onColor(background),
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
