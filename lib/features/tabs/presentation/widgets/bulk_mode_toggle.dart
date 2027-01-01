// Small BULK/TABLE mode toggle shared by the params and headers editors:
// flips a KeyValueListEditor between row-editing and bulk-text editing.
// Used by ParamsTabView and HeadersTabView.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/request_mode_button.dart';
import 'package:getman/l10n/l10n.dart';

/// Small header above the params/headers editor body offering the row⇄bulk
/// toggle. [bulk] is the current mode; [onToggle] flips it. The icon/label
/// describe the action the tap performs (Postman convention).
class BulkModeToggle extends StatelessWidget {
  const new({required this.bulk, required this.onToggle, super.key});

  final bool bulk;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final typography = context.appTypography;
    final theme = Theme.of(context);
    // In bulk mode the action returns to rows; in row mode it goes to bulk.
    final label = bulk ? context.l10n.editRows : context.l10n.bulkEdit;
    final icon = bulk ? Icons.view_list_outlined : Icons.notes_outlined;

    return Align(
      alignment: Alignment.centerRight,
      child: RequestModeButton(
        onTap: onToggle,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: layout.controlSpacing,
            vertical: layout.inputPaddingVertical,
          ),
          child: Tooltip(
            message: label,
            excludeFromSemantics: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: layout.smallIconSize,
                  color: theme.colorScheme.secondary,
                ),
                SizedBox(width: layout.tabSpacing),
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: layout.fontSizeNormal,
                      fontWeight: typography.titleWeight,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
