// Side-menu HISTORY tab: a debounced search field over HistoryBloc's
// newest-first list (filter by URL/method/status code) with day-group
// headers (TODAY / YESTERDAY / 'MON, JUL 20' / EARLIER via
// groupHistoryByDay), row deletion (immediate with 5 s UNDO),
// and a clear-history toolbar button (ConfirmDialog, then UNDO
// snackbar restoring the captured list) — the A1 undo patterns. Tapping an
// entry opens it as a new (unlinked) tab via AddTab with the stored,
// templated config under a FRESH config id (withId — local script approvals are
// keyed by config id, so two opens of the same entry must never alias each
// other's rules) — re-sending stays free to pick up whatever environment
// is active. Zero-history first-run shows guidance copy, distinct from the
// search-miss 'NO RESULTS FOUND'.

import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/hover_highlight.dart';
import 'package:getman/core/ui/widgets/method_badge.dart';
import 'package:getman/core/ui/widgets/pane_empty_state.dart';
import 'package:getman/core/ui/widgets/sidebar_search_field.dart';
import 'package:getman/features/history/domain/logic/history_day_grouper.dart';
import 'package:getman/features/history/domain/logic/history_search.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart'
    show requestOnly;
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:getman/l10n/network_failure_copy.dart';
import 'package:uuid/uuid.dart';

class HistoryList extends StatefulWidget {
  const new({super.key});

  @override
  State<HistoryList> createState() => _HistoryListState();
}

class _HistoryListState extends State<HistoryList> {
  final _query = ValueNotifier<String>('');
  late final _searchController = SidebarSearchController(
    (query) => _query.value = query,
  );

  @override
  void dispose() {
    _query.dispose();
    _searchController.dispose();
    super.dispose();
  }

  /// A1 single-item pattern: instant delete, then a 5 s UNDO snackbar that
  /// restores the captured record.
  void _deleteEntry(BuildContext context, HttpRequestConfigEntity config) {
    final bloc = context.read<HistoryBloc>()
      ..add(DeleteHistoryEntry(config.id));
    showAppSnackBar(
      context,
      context.l10n.entryDeleted,
      actionLabel: context.l10n.undo,
      duration: const Duration(seconds: 5),
      onAction: () => bloc.add(RestoreHistoryEntries([config])),
    );
  }

  /// A1 bulk pattern: ConfirmDialog first, then clear + a 5 s UNDO snackbar
  /// restoring the full captured list.
  void _confirmClearAll(BuildContext context) {
    final bloc = context.read<HistoryBloc>();
    if (bloc.state.history.isEmpty) return;
    unawaited(
      ConfirmDialog.show(
        context,
        title: context.l10n.clearHistory,
        message: context.l10n.clearHistoryQuestion,
        confirmLabel: context.l10n.clear,
        onConfirm: () {
          if (!context.mounted || bloc.isClosed || bloc.state.history.isEmpty) {
            return;
          }
          // Include requests that finished while the dialog was open.
          final captured = List<HttpRequestConfigEntity>.of(bloc.state.history);
          bloc.add(const ClearHistory());
          // ConfirmDialog pops itself before onConfirm runs, so this context
          // (the HistoryList's) is still mounted.
          showAppSnackBar(
            context,
            context.l10n.historyCleared,
            actionLabel: context.l10n.undo,
            duration: const Duration(seconds: 5),
            onAction: () => bloc.add(RestoreHistoryEntries(captured)),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;

    return BlocBuilder<HistoryBloc, HistoryState>(
      buildWhen: (before, after) =>
          before.history != after.history ||
          before.isLoading != after.isLoading,
      builder: (context, state) {
        return Column(
          children: [
            Padding(
              padding: EdgeInsets.all(layout.controlSpacing),
              child: Row(
                children: [
                  Expanded(
                    child: SidebarSearchField(
                      fieldKey: const ValueKey('history_search_field'),
                      controller: _searchController,
                      hint: context.l10n.searchHistory,
                    ),
                  ),
                  SizedBox(width: layout.tabSpacing),
                  context.appDecoration.wrapInteractive(
                    child: Tooltip(
                      message: context.l10n.clearHistory,
                      child: TextButton(
                        key: const ValueKey('history_clear_all'),
                        style: TextButton.styleFrom(
                          minimumSize: Size.square(layout.controlHeight),
                          padding: EdgeInsets.all(layout.inputPaddingVertical),
                          foregroundColor: Theme.of(context)
                              .colorScheme
                              .onSurface,
                        ),
                        onPressed: state.history.isEmpty
                            ? null
                            : () => _confirmClearAll(context),
                        child: Icon(
                          Icons.delete_sweep_outlined,
                          size: layout.iconSize,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: state.isLoading && state.history.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : ValueListenableBuilder<String>(
                      valueListenable: _query,
                      builder: (context, query, _) =>
                          _buildList(context, state.history, query),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildList(
    BuildContext context,
    List<HttpRequestConfigEntity> history,
    String rawQuery,
  ) {
    final items = filterHistory(history, rawQuery);

    if (items.isEmpty) {
      // First-run (nothing sent yet, no query) vs. a search with no match.
      if (history.isEmpty && rawQuery.isEmpty) {
        return _buildFirstRunEmptyState(context);
      }
      return PaneEmptyState(
        icon: Icons.search_off,
        title: context.l10n.noResults,
      );
    }

    // Flatten day groups into a sealed row list so ListView.builder stays
    // lazy (only visible rows build their widgets).
    final strings = context.l10n;
    final dates = MaterialLocalizations.of(context);
    final groups = groupHistoryByDay(
      items,
      DateTime.now(),
      todayLabel: strings.today,
      yesterdayLabel: strings.yesterday,
      earlierLabel: strings.earlier,
      formatDate: (day) => dates.formatMediumDate(day).toUpperCase(),
    );
    final rows = <_HistoryRow>[
      for (final group in groups) ...[
        _HeaderRow(group.label),
        for (final config in group.entries) _EntryRow(config),
      ],
    ];

    return ListView.builder(
      itemCount: rows.length,
      itemBuilder: (context, index) => switch (rows[index]) {
        _HeaderRow(:final label) => _DayHeader(
          key: ValueKey('history_group_$label'),
          label: label,
        ),
        _EntryRow(:final config) => _HistoryItemWidget(
          key: ValueKey(config.id),
          config: config,
          onTap: () {
            // Fresh config id per open (copyWith would PIN the stored id):
            // local script approvals are keyed by config id, so two tabs
            // opened from
            // the same history row must not alias each other's rules — same
            // reason TabsBloc._onDuplicateTab mints withId(uuid).
            context.read<TabsBloc>().add(
              AddTab(config: requestOnly(config).withId(const Uuid().v4())),
            );
            Scaffold.maybeOf(context)?.closeDrawer();
          },
          onDelete: () => _deleteEntry(context, config),
        ),
      },
    );
  }

  /// First-run guidance — styled like the collections tree's empty state
  /// (icon + caps title + sentence subtitle), with a distinct icon/copy.
  Widget _buildFirstRunEmptyState(BuildContext context) => PaneEmptyState(
    icon: Icons.history_toggle_off,
    title: context.l10n.noRequests,
    hint: context.l10n.historyHint,
  );
}

/// Sealed union for the flattened, lazily-built list: a day header or an
/// entry (mirrors collections_list.dart's _TreeItem pattern).
sealed class _HistoryRow;

class _HeaderRow extends _HistoryRow {
  new(this.label);
  final String label;
}

class _EntryRow extends _HistoryRow {
  new(this.config);
  final HttpRequestConfigEntity config;
}

/// One day-group header (TODAY / YESTERDAY / 'MON, JUL 20' / EARLIER).
class _DayHeader extends StatelessWidget {
  const new({required this.label, super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        layout.inputPadding,
        layout.tabSpacing,
        layout.inputPadding,
        layout.tabSpacing / 2,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          label,
          style: TextStyle(
            fontSize: layout.fontSizeSmall,
            fontWeight: context.appTypography.displayWeight,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _HistoryItemWidget extends StatefulWidget {
  const new({
    required this.config,
    required this.onTap,
    required this.onDelete,
    super.key,
  });
  final HttpRequestConfigEntity config;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  State<_HistoryItemWidget> createState() => _HistoryItemWidgetState();
}

class _HistoryItemWidgetState extends State<_HistoryItemWidget> {
  // Drives the desktop ✕. Separate from HoverHighlight's internal hover
  // (which only repaints the background decoration, not the tile subtree).
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    // The ListTile is built once here and passed as the stable child of
    // HoverHighlight, so hovering rebuilds only this row, not siblings.
    final showDelete = context.useDrawerNav || _hovered || _focused;
    return Focus(
      canRequestFocus: false,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: HoverHighlight(
          decoration: (hovered) => BoxDecoration(
            color: hovered ? theme.hoverColor : Colors.transparent,
            border: Border(
              bottom: BorderSide(
                color: theme.dividerColor.withValues(alpha: 0.1),
              ),
            ),
          ),
          // The hover background is painted by HoverHighlight's
          // AnimatedContainer (a colored BoxDecoration). A transparency
          // Material gives the ListTile its own ink surface so Flutter 3.44
          // doesn't assert that the colored container hides the tile's
          // background/splash — the hover color behind it still shows through.
          child: Material(
            type: MaterialType.transparency,
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: layout.controlSpacing,
              ),
              horizontalTitleGap: layout.tabSpacing,
              onTap: widget.onTap,
              title: Text(
                widget.config.url.isEmpty
                    ? context.l10n.noUrl
                    : widget.config.url,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: layout.fontSizeNormal,
                  fontWeight: context.appTypography.titleWeight,
                ),
              ),
              subtitle: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: layout.tabSpacing,
                runSpacing: layout.badgePaddingVertical,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: layout.tabSpacing,
                    children: [
                      MethodBadge(method: widget.config.method, small: true),
                      if (widget.config.statusCode case final code?)
                        Text(
                          context.l10n.statusLabel(
                            code,
                            widget.config.responseBody,
                          ),
                          style: TextStyle(
                            color: context.appPalette.statusText(code),
                            fontWeight: context.appTypography.displayWeight,
                            fontSize: layout.fontSizeNormal,
                          ),
                        ),
                    ],
                  ),
                  if (widget.config.sentAt case final sentAt?)
                    Text(
                      TimeOfDay.fromDateTime(sentAt.toLocal()).format(context),
                      style: TextStyle(
                        fontSize: layout.fontSizeSmall,
                        color: theme.colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
              trailing: SizedBox.square(
                dimension: context.touchTargetMin,
                child: showDelete
                    ? IconButton(
                        key: ValueKey('history_delete_${widget.config.id}'),
                        icon: Icon(Icons.close, size: layout.smallIconSize),
                        color: theme.colorScheme.error,
                        tooltip: context.l10n.deleteEntry,
                        padding: EdgeInsets.zero,
                        onPressed: widget.onDelete,
                      )
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
