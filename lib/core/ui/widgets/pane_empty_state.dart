// Shared first-use hierarchy for the sidebar, workspace and response pane.
// Keep hints readable on both card and scaffold backgrounds, even on resize.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class PaneEmptyState extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    this.hint,
    this.art,
    this.footer,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? hint;
  final ResponseArt? art;
  final Widget? footer;

  // Give enlarged action labels the space normally used by the margins.
  static bool compactActionInsets(BuildContext context) {
    final layout = context.appLayout;
    return MediaQuery.textScalerOf(context).scale(layout.fontSizeTitle) >
        layout.iconSize;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _content);

  Widget _content(BuildContext context, BoxConstraints bounds) {
    final layout = context.appLayout;
    final colors = Theme.of(context).colorScheme;
    final typography = context.appTypography;
    final illustrated =
        art == null && context.appDecoration.hasIllustratedBackground;
    final largeLabels =
        art == null && footer != null && compactActionInsets(context);
    final padding = EdgeInsets.symmetric(
      horizontal: largeLabels ? layout.tabSpacing : layout.pagePadding,
      vertical: illustrated && !largeLabels
          ? layout.pagePadding
          : layout.tabSpacing,
    );
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: layout.fontSizeTitle,
            fontWeight: typography.displayWeight,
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
    );
    final content = Padding(
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Flex lays out the translated text and actions first. Drop the
          // decoration before asking the user to scroll to a recovery action.
          Flexible(
            child: LayoutBuilder(
              builder: (context, remaining) {
                final room = remaining.maxHeight - layout.sectionSpacing;
                final size = layout.controlHeight + layout.controlSpacing;
                if (room < size + layout.tabSpacing ||
                    remaining.maxWidth < size + layout.sectionSpacing) {
                  return const SizedBox.shrink();
                }
                // Keep custom response art at its usual scale unless
                // translated or enlarged content needs more space.
                final preferredHeight =
                    bounds.maxHeight -
                    layout.pagePadding * 2 -
                    layout.sectionSpacing -
                    layout.controlHeight * 3;
                return Padding(
                  padding: EdgeInsets.only(bottom: layout.sectionSpacing),
                  child: ExcludeSemantics(
                    child:
                        art?.call(
                          context,
                          Size(
                            remaining.maxWidth,
                            preferredHeight.clamp(0.0, room),
                          ),
                        ) ??
                        _EmptyIllustration(icon: icon),
                  ),
                );
              },
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: bounds.deflate(padding).maxHeight,
            ),
            child: SingleChildScrollView(primary: false, child: body),
          ),
        ],
      ),
    );
    return Center(
      child: illustrated
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(
                  context.appShape.panelRadius,
                ),
              ),
              child: content,
            )
          : content,
    );
  }
}

/// A small stack of documents keeps the empty pane recognizable even
/// when the copy wraps. Use the theme's own paper, outline and ink.
class _EmptyIllustration extends StatelessWidget {
  const new({required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(context.appShape.panelRadius);
    final size = layout.controlHeight + layout.controlSpacing;
    return SizedBox(
      width: size + layout.sectionSpacing,
      height: size + layout.tabSpacing,
      child: Stack(
        children: [
          Align(
            alignment: AlignmentDirectional.topStart,
            child: Transform.rotate(
              angle: -.15,
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: .14),
                  borderRadius: radius,
                ),
              ),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.bottomEnd,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: radius,
                border: Border.all(
                  color: Theme.of(context).dividerColor,
                  width: layout.borderThin,
                ),
              ),
              child: Icon(
                icon,
                size: layout.iconSize + layout.tabSpacing,
                color: AppPalette.focusInk(colors),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
