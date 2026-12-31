// Shared layout for HTTP headers and cookies. Themes own the name treatment.
// Keep the same selectable children mounted when resizing across the point
// where names and values switch from columns to stacked lines.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/hover_copy_row.dart';
import 'package:getman/features/developer_toolbox/presentation/contextual_toolbox.dart';

class ResponseDataRow extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    this.highlight = false,
    this.divider,
    this.valueStyle,
    super.key,
  });

  final Widget label;
  final String value;
  final bool highlight;
  final Color? divider;
  final TextStyle? valueStyle;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final typography = context.appTypography;
    final scaled = MediaQuery.textScalerOf(context)
        .scale(layout.fontSizeNormal);
    final scale = scaled / layout.fontSizeNormal;
    final data = SelectableText(
      value,
      contextMenuBuilder: toolboxTextMenu,
      style: TextStyle(
        fontFamily: typography.codeFontFamily,
        fontSize: layout.fontSizeNormal,
        fontWeight: highlight ? typography.titleWeight : typography.bodyWeight,
        color: Theme.of(context).colorScheme.onSurface,
      ).merge(valueStyle),
    );
    final row = HoverCopyRow(
      value: value,
      child: Padding(
        padding: layout.responseRowInsets,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = layout.responseRowLabelWidth(
              constraints.maxWidth,
              scale,
            );
            final stack =
                constraints.maxWidth < width * 2 + layout.controlSpacing;
            return Flex(
              mainAxisSize: MainAxisSize.min,
              direction: stack ? Axis.vertical : Axis.horizontal,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: stack
                  ? layout.badgePaddingVertical
                  : layout.controlSpacing,
              children: [
                SizedBox(
                  width: stack ? null : width,
                  child: Align(
                    alignment: AlignmentDirectional.topStart,
                    widthFactor: 1,
                    child: label,
                  ),
                ),
                Flexible(child: data),
              ],
            );
          },
        ),
      ),
    );
    if (divider == null) return row;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: divider!,
            width: layout.responseRowRuleWidth,
          ),
        ),
      ),
      child: row,
    );
  }
}
