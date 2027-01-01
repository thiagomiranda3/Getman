// The banner (size label + PRETTIFY ANYWAY / SHOW FULL + action-button
// cluster) shown above a large response body. Purely presentational: the
// scrollable body content stays with the caller so the editor widget keeps a
// stable tree position across small/large-mode switches (avoids tearing down
// re_editor state).
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/l10n/l10n.dart';

/// Plain text still offers preparation. Original text has already been
/// prepared without changing the content, regardless of the reason.
enum LargeBodyMode { plain, original, formatted, highlighted }

/// Banner shown at the top of the large-response view (bodies over
/// [kLargeResponseViewerChars]).
///
/// Renders the size label, opt-in controls ("PRETTIFY ANYWAY" / "SHOW FULL"),
/// and the action-button cluster ([controls]).  The scrollable body content
/// below the banner is owned by the caller so the editor widget stays at a
/// consistent tree position across mode switches (preserving re_editor state).
class ResponseLargeBodyView extends StatelessWidget {
  const new({
    required this.response,
    required this.showFullPreview,
    required this.mode,
    required this.onPrettifyAndOptIn,
    required this.onShowFull,
    required this.controls,
    this.formatting = false,
    super.key,
  });

  /// Share the metadata row's received byte count across display modes.
  final HttpResponseEntity response;

  /// Whether the full plain-text body is visible (vs the 256 KiB preview).
  final bool showFullPreview;

  final LargeBodyMode mode;

  /// Disables duplicate format requests while background work is running.
  final bool formatting;

  /// Called when "PRETTIFY ANYWAY" is pressed.
  final VoidCallback onPrettifyAndOptIn;

  /// Called when "SHOW FULL" is pressed.
  final VoidCallback onShowFull;

  /// The action-button cluster (copy / save / compare / save-as-example).
  final Widget controls;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final typography = context.appTypography;
    final theme = Theme.of(context);
    final sizeLabel = formatResponseSize(response);

    final isTruncated =
        !showFullPreview && response.body.length > kLargeResponsePreviewChars;

    return ColoredBox(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: layout.pagePadding,
          vertical: layout.pagePadding / 2,
        ),
        // Wrap, not Row: the buttons + controls cluster is ~400px of fixed
        // width, which overflows when the splitter narrows the response pane
        // (the small-mode banner made the same switch for the same reason).
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              switch (mode) {
                LargeBodyMode.plain => context.l10n.largePlain(sizeLabel),
                LargeBodyMode.original => context.l10n.largeOriginal(sizeLabel),
                LargeBodyMode.formatted => context.l10n.largeFormatted(
                  sizeLabel,
                ),
                LargeBodyMode.highlighted => context.l10n.largeHighlight(
                  sizeLabel,
                ),
              },
              style: TextStyle(
                fontSize: layout.fontSizeSmall,
                fontWeight: typography.titleWeight,
                color: theme.colorScheme.onSurface,
              ),
            ),
            if (mode == LargeBodyMode.plain) ...[
              TextButton(
                onPressed: formatting ? null : onPrettifyAndOptIn,
                child: Text(
                  formatting
                      ? context.l10n.formatting
                      : context.l10n.prettifyAnyway,
                  style: TextStyle(
                    fontSize: layout.fontSizeSmall,
                    fontWeight: typography.titleWeight,
                  ),
                ),
              ),
              if (isTruncated)
                TextButton(
                  onPressed: onShowFull,
                  child: Text(
                    context.l10n.showFull,
                    style: TextStyle(
                      fontSize: layout.fontSizeSmall,
                      fontWeight: typography.titleWeight,
                    ),
                  ),
                ),
            ],
            controls,
          ],
        ),
      ),
    );
  }
}
