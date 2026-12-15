// Response time-travel dropdown: lists this tab's responseHistory
// (newest-first, "Latest" + "#N"), highlighting the entry named by the tab's
// viewedHistoryEntryId (null = the newest). Tracks the viewed entry BY ID,
// never by response value — two entries can hold value-equal responses.
// Selecting one dispatches ViewResponseHistoryEntry, which swaps the
// displayed response without mutating the history itself. Hidden entirely
// below two history entries.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/l10n/l10n.dart';

/// Time-travel control for the response metadata row: a dropdown of recent
/// responses (newest-first). Selecting one swaps the displayed response via
/// [ViewResponseHistoryEntry]. Hidden when fewer than two responses exist.
class ResponseHistoryTimeline extends StatelessWidget {
  const ResponseHistoryTimeline({
    required this.tabId,
    required this.history,
    required this.viewedHistoryEntryId,
    super.key,
  });

  final String tabId;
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
    if (history.length < 2) return const SizedBox.shrink();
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

    return PopupMenuButton<String>(
      key: const ValueKey('response_history_button'),
      tooltip: context.l10n.responseHistory,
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
      child: Container(
        margin: EdgeInsets.only(right: layout.isCompact ? 8 : 12),
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: layout.isCompact ? 4 : 8,
        ),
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
            Icon(
              Icons.history,
              size: layout.iconSize,
              color: theme.colorScheme.secondary,
            ),
            SizedBox(width: layout.tabSpacing),
            Text(
              viewingOld
                  ? context.l10n.historyIndex(currentIndex + 1)
                  : context.l10n.history,
              style: TextStyle(
                color: theme.colorScheme.onSurface,
                fontSize: layout.fontSizeSmall,
                fontWeight: context.appTypography.titleWeight,
              ),
            ),
            Icon(
              Icons.arrow_drop_down,
              size: layout.iconSize,
              color: theme.colorScheme.onSurface,
            ),
          ],
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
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

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
          size: layout.iconSize,
          color: selected ? theme.colorScheme.secondary : theme.dividerColor,
        ),
        SizedBox(width: layout.tabSpacing),
        Text(
          '$label  ',
          style: TextStyle(
            fontSize: layout.fontSizeSmall,
            fontWeight: context.appTypography.titleWeight,
          ),
        ),
        Text(
          '${r.statusCode}',
          style: TextStyle(
            color: palette.statusAccent(r.statusCode),
            fontSize: layout.fontSizeSmall,
            fontWeight: context.appTypography.displayWeight,
          ),
        ),
        SizedBox(width: layout.tabSpacing),
        Text(
          '${r.durationMs}ms · ${formatBytes(responseSizeBytes(r))} · $clock',
          style: TextStyle(
            color: theme.colorScheme.secondary,
            fontSize: layout.fontSizeSmall,
          ),
        ),
      ],
    );
  }
}
