// Response time-travel dropdown: lists this tab's responseHistory
// (newest-first, "Latest" + "#N"), highlighting the entry named by the tab's
// viewedHistoryEntryId (null = the newest). Tracks the viewed entry BY ID,
// never by response value — two entries can hold value-equal responses.
// Selecting one dispatches ViewResponseHistoryEntry, which swaps the
// displayed response without mutating the history. The first entry reserves
// space. The menu becomes available at two entries.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_origin.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:getman/l10n/network_failure_copy.dart';

/// Time-travel control for the response metadata row: a dropdown of recent
/// responses (newest-first). Selecting one swaps the displayed response via
/// [ViewResponseHistoryEntry]. Hidden when fewer than two responses exist.
class ResponseHistoryTimeline extends StatelessWidget {
  const new({
    required this.tabId,
    required this.history,
    required this.viewedHistoryEntryId,
    this.notice,
    this.enabled = true,
    this.compact = false,
    super.key,
  });

  final String tabId;
  final ResponseNotice? notice;
  final bool enabled;
  final bool compact;
  final List<ResponseHistoryEntry> history;

  /// The tab's `viewedHistoryEntryId`: the id of the history entry currently
  /// displayed, or null when viewing the latest response. Identity, not
  /// response value — value equality mis-highlights when two entries hold
  /// equal responses (same status/body/headers/duration).
  final String? viewedHistoryEntryId;

  static String _clock(int epochMillis) {
    final d = DateTime.fromMillisecondsSinceEpoch(epochMillis);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    // The displayed entry is resolved BY ID; a null viewedHistoryEntryId
    // means the tab is viewing the latest response (the head). A genuine
    // miss (-1, e.g. a stale id) is kept as-is — clamping it to 0 would
    // falsely mark "Latest" as selected and drop the HISTORY badge for a
    // response that isn't actually the newest entry.
    final currentIndex = viewedHistoryEntryId == null
        ? 0
        : history.indexWhere((e) => e.id == viewedHistoryEntryId);
    final viewingOld = currentIndex > 0;
    final historyIcon = Icon(
      Icons.history,
      size: layout.iconSize,
      color: enabled ? theme.colorScheme.secondary : theme.disabledColor,
    );
    final textStyle = TextStyle(
      color: enabled ? theme.colorScheme.onSurface : theme.disabledColor,
      fontSize: layout.fontSizeSmall,
      fontWeight: context.appTypography.titleWeight,
    );
    final label = viewingOld
        ? context.l10n.historyIndex(currentIndex + 1)
        : context.l10n.history;

    final control = compact
        ? ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: context.touchTargetMin,
              minHeight: context.touchTargetMin,
            ),
            child: Center(
              heightFactor: 1,
              widthFactor: 1,
              child: viewingOld
                  ? Text('#${currentIndex + 1}', style: textStyle)
                  : historyIcon,
            ),
          )
        : Container(
            padding: EdgeInsets.all(layout.tabSpacing),
            decoration: BoxDecoration(
              color: viewingOld
                  ? theme.colorScheme.secondary.withValues(alpha: 0.2)
                  : Colors.transparent,
              border: Border.all(
                color: theme.dividerColor,
                width: layout.borderThin,
              ),
              borderRadius: BorderRadius.circular(context.appShape.panelRadius),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                historyIcon,
                SizedBox(width: layout.tabSpacing),
                Flexible(child: Text(label, style: textStyle)),
                Icon(
                  Icons.arrow_drop_down,
                  size: layout.iconSize,
                  color: enabled
                      ? theme.colorScheme.onSurface
                      : theme.disabledColor,
                ),
              ],
            ),
          );
    // Let the context marker use the existing reserved space. If there
    // is a history menu, keep it operable even while the marker is shown.
    final marker = notice;
    final hasMenu = history.length >= 2;
    final slot = Visibility(
      visible: marker == null && hasMenu,
      maintainState: true,
      maintainAnimation: true,
      maintainSize: true,
      child: control,
    );
    final child = marker == null
        ? slot
        : Stack(
            children: [
              slot,
              Positioned.fill(
                child: Row(
                  key: const ValueKey('response_context'),
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      marker.icon,
                      size: layout.smallIconSize,
                      color: theme.colorScheme.onSurface,
                    ),
                    if (!compact) ...[
                      SizedBox(width: layout.tabSpacing),
                      Flexible(
                        child: Text(
                          marker.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textStyle,
                        ),
                      ),
                      if (hasMenu)
                        Icon(Icons.arrow_drop_down, size: layout.smallIconSize),
                    ],
                  ],
                ),
              ),
            ],
          );
    if (!hasMenu) {
      return marker == null
          ? child
          : Tooltip(message: marker.detail, child: child);
    }
    final historyHint = compact && viewingOld
        ? label
        : context.l10n.responseHistory;
    return PopupMenuButton<String>(
      key: const ValueKey('response_history_button'),
      enabled: enabled,
      tooltip: marker == null ? historyHint : '${marker.detail}\n$historyHint',
      onSelected: (id) => context.read<TabsBloc>().add(
        ViewResponseHistoryEntry(tabId: tabId, entryId: id),
      ),
      itemBuilder: (context) => [
        for (var i = 0; i < history.length; i++)
          PopupMenuItem<String>(
            value: history[i].id,
            child: _MenuRow(
              entry: history[i],
              label: i == 0 ? context.l10n.latest : '#${i + 1}',
              selected: i == currentIndex,
              clock: _clock(history[i].capturedAt),
            ),
          ),
      ],
      child: child,
    );
  }
}

class _MenuRow extends StatelessWidget {
  const new({
    required this.entry,
    required this.label,
    required this.selected,
    required this.clock,
  });

  final ResponseHistoryEntry entry;
  final String label;
  final bool selected;
  final String clock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final palette = context.appPalette;
    final r = entry.response;
    final environment = sentEnvironmentLabel(context.l10n, entry.origin);
    final details = r.statusCode == 0
        ? clock
        : '${r.durationMs} ms · ${formatBytes(responseSizeBytes(r))} · $clock';

    return Padding(
      padding: EdgeInsets.symmetric(vertical: layout.badgePaddingVertical),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            selected
                ? Icons.radio_button_checked
                : Icons.radio_button_unchecked,
            size: layout.iconSize,
            color: selected
                ? AppPalette.focusInk(theme.colorScheme)
                : theme.colorScheme.onSurfaceVariant,
          ),
          SizedBox(width: layout.tabSpacing),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: layout.tabSpacing,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: layout.fontSizeNormal,
                        fontWeight: context.appTypography.titleWeight,
                      ),
                    ),
                    Text(
                      context.l10n.statusLabel(r.statusCode, r.body),
                      style: TextStyle(
                        color: palette.statusText(r.statusCode),
                        fontSize: layout.fontSizeNormal,
                        fontWeight: context.appTypography.displayWeight,
                      ),
                    ),
                  ],
                ),
                if (environment != null)
                  Text(
                    environment,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: layout.fontSizeSmall),
                  ),
                Text(
                  details,
                  style: TextStyle(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: layout.fontSizeSmall,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
