// Shared first-use hierarchy for the sidebar, workspace and response pane.
// Keep hints readable on both card and scaffold backgrounds, even on resize.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class PaneEmptyState extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    this.hint,
    this.footer,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? hint;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final colors = Theme.of(context).colorScheme;
    final typography = context.appTypography;
    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: EdgeInsets.all(layout.pagePadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(
                    context.appShape.dialogRadius,
                  ),
                ),
                child: Padding(
                  padding: EdgeInsets.all(layout.controlSpacing),
                  child: Icon(
                    icon,
                    size: layout.iconSize + layout.tabSpacing,
                    color: colors.onSurface,
                  ),
                ),
              ),
            ),
            SizedBox(height: layout.sectionSpacing),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: layout.fontSizeTitle,
                fontWeight: typography.titleWeight,
                color: colors.onSurface,
              ),
            ),
            if (hint case final message?) ...[
              SizedBox(height: layout.tabSpacing),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: layout.fontSizeNormal,
                  fontWeight: typography.bodyWeight,
                  color: colors.onSurface.withValues(alpha: .8),
                ),
              ),
            ],
            if (footer case final child?) ...[
              SizedBox(height: layout.controlSpacing),
              child,
            ],
          ],
        ),
      ),
    );
  }
}
