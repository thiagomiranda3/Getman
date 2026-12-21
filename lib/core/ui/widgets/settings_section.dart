// Shared hierarchy for workspace, identity, certificate and backup settings.
// Keep the heading readable when translations or large text need another line.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class SettingsSectionHeading extends StatelessWidget {
  const new(this.icon, this.title, {super.key});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      header: true,
      child: Row(
        spacing: layout.controlSpacing,
        children: [
          Icon(icon, size: layout.iconSize, color: colors.onSurfaceVariant),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: layout.fontSizeNormal,
                fontWeight: context.appTypography.titleWeight,
                color: colors.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

TextStyle settingsDescriptionStyle(BuildContext context) => TextStyle(
  fontSize: context.appLayout.fontSizeSmall,
  fontWeight: context.appTypography.bodyWeight,
  color: Theme.of(context).colorScheme.onSurfaceVariant,
);
