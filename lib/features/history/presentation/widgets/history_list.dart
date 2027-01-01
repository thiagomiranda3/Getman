// Side-menu HISTORY tab: a debounced search field over HistoryBloc's
// newest-first list (filter by URL/method/status code) with day-group
// headers (TODAY / YESTERDAY / 'MON, JUL 20' / EARLIER via
// groupHistoryByDay), immediate row deletion and confirmed bulk clear.
// Undo is offered after storage acknowledges a change. Interrupted reads
// retain the search and last usable snapshot with a Retry action. Tapping an
// entry opens its saved response via AddTab.fromHistory with the stored,
// templated config under a FRESH config id (withId — local script approvals are
// keyed by config id, so two opens of the same entry must never alias each
// other's rules) — re-sending stays free to pick up whatever environment
// is active. Zero-history first-run shows guidance copy, distinct from the
// search-miss 'NO RESULTS FOUND'. See history_position.dart for retaining
// the visible entry across snapshots, search and sidebar size changes.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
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
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:getman/l10n/network_failure_copy.dart';

part 'package:getman/features/history/presentation/widgets/history_position.dart';

typedef _HistoryInput = ({
  List<HttpRequestConfigEntity> history,
  bool watchFailed,
  String query,
  DateTime day,
  AppLocalizations strings,
  MaterialLocalizations dates,
});

class HistoryList extends StatefulWidget {
  const new({this.session, super.key});

  final HistoryListSession? session;

  @override
  State<HistoryList> createState() => _HistoryListState();
}

class _HistoryListState extends State<HistoryList> {
  late final HistoryListSession _session =
      widget.session ?? HistoryListSession();
  late final _query = ValueNotifier<String>(_session.query);
  ({_HistoryInput input, Widget child})? _projection;
  late final _searchController = SidebarSearchController(
    (query) => _query.value = query,
    session: _session,
  );

  @override
  void dispose() {
    _query.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _confirmClearAll(BuildContext context) {
    final bloc = context.read<HistoryBloc>();
    if (bloc.state.history.isEmpty || bloc.state.watchFailed) return;
    unawaited(
      ConfirmDialog.show(
        context,
        title: context.l10n.clearHistory,
        message: context.l10n.clearHistoryQuestion,
        confirmLabel: context.l10n.clear,
        onConfirm: () {
          if (!context.mounted || bloc.isClosed) return;
          // Include entries received during the dialog, but never clear
          // later sends that the user could not undo.
          final current = bloc.state;
          if (current.watchFailed || current.history.isEmpty) return;
          final captured = List<HttpRequestConfigEntity>.of(current.history);
          unawaited(_HistoryActions(context).remove(captured, all: true));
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
          before.isLoading != after.isLoading ||
          before.watchFailed != after.watchFailed ||
          before.writeUnconfirmed != after.writeUnconfirmed,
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
                        onPressed: state.history.isEmpty || state.watchFailed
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
            Expanded(child: _buildBody(context, state)),
          ],
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, HistoryState state) {
    if (state.history.isEmpty) _projection = null;
    if (state.history.isEmpty && state.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    // Keep one quiet message in the sidebar. A read can be retried.
    // An unconfirmed recording can only be acknowledged, never replayed.
    final notice = state.watchFailed
        ? _HistoryRetry(busy: state.isLoading)
        : state.writeUnconfirmed
        ? const _HistoryUnconfirmed()
        : null;
    if (state.history.isEmpty && notice != null) {
      return Center(child: notice);
    }
    return LayoutBuilder(
      builder: (context, bounds) => Column(
        children: [
          if (notice != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: bounds.maxHeight / 2),
              child: notice,
            ),
          Expanded(
            child: ValueListenableBuilder<String>(
              valueListenable: _query,
              builder: (context, query, _) => _buildList(context, state, query),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList(BuildContext context, HistoryState state, String rawQuery) {
    // Repeated sidebar layouts should not filter or regroup the entire
    // history. The cache uses list identity and exists only while mounted.
    final now = DateTime.now();
    final input = (
      history: state.history,
      watchFailed: state.watchFailed,
      query: rawQuery,
      day: DateTime(now.year, now.month, now.day),
      strings: context.l10n,
      dates: MaterialLocalizations.of(context),
    );
    final current = _projection;
    if (current != null && current.input == input) return current.child;
    final child = _results(context, input);
    _projection = (input: input, child: child);
    return child;
  }

  Widget _results(BuildContext context, _HistoryInput input) {
    final place = _session._forQuery(input.query);
    final history = input.history;
    final items = filterHistory(history, input.query);

    if (items.isEmpty) {
      if (history.isEmpty) return _buildFirstRunEmptyState(context);
      return PaneEmptyState(
        icon: Icons.search_off,
        title: context.l10n.noResults,
        hint: context.l10n.historySearchMiss,
      );
    }

    final strings = input.strings;
    final groups = groupHistoryByDay(
      items,
      input.day,
      todayLabel: strings.today,
      yesterdayLabel: strings.yesterday,
      earlierLabel: strings.earlier,
      formatDate: (day) => input.dates.formatMediumDate(day).toUpperCase(),
    );
    final rows = <_HistoryRow>[
      for (final group in groups) ...[
        _HeaderRow(group.label),
        for (final config in group.entries) _EntryRow(config),
      ],
    ];

    return _HistoryViewport(
      key: ObjectKey(place),
      place: place,
      rows: rows,
      builder: (context, index) => switch (rows[index]) {
        _HeaderRow(:final label) => _DayHeader(
          key: ValueKey('history_group_$label'),
          label: label,
        ),
        _EntryRow(:final config) => _HistoryItemWidget(
          key: ValueKey(config.id),
          config: config,
          onTap: () {
            final entry = context.read<HistoryBloc>().state.entryById(
              config.id,
            );
            if (entry == null) return;
            context.read<TabsBloc>().add(AddTab.fromHistory(entry));
            Scaffold.maybeOf(context)?.closeDrawer();
          },
          onDelete: input.watchFailed
              ? null
              : () => unawaited(
                  _HistoryActions(context).remove([config], all: false),
                ),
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

class _HistoryUnconfirmed extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(horizontal: layout.controlSpacing),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                context.l10n.historyWriteUnconfirmed,
                style: TextStyle(fontSize: layout.fontSizeSmall),
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('history_dismiss_notice'),
            tooltip: context.l10n.historyDismissNotice,
            onPressed: () =>
                context.read<HistoryBloc>().add(const DismissHistoryNotice()),
            icon: Icon(Icons.close, size: layout.iconSize),
          ),
        ],
      ),
    );
  }
}

class _HistoryRetry extends StatelessWidget {
  const new({this.busy = false});
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(horizontal: layout.controlSpacing),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: layout.tabSpacing,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              context.l10n.historyWatchFailed,
              textAlign: TextAlign.center,
            ),
          ),
          TextButton(
            key: const ValueKey('history_retry'),
            onPressed: busy
                ? null
                : () => context.read<HistoryBloc>().add(const RetryHistory()),
            child: Text(context.l10n.persistenceRetry),
          ),
        ],
      ),
    );
  }
}

// The request can finish after the sidebar has closed. Keep the messenger,
// localized labels and bloc, never the originating row's BuildContext.
class _HistoryActions {
  new(BuildContext context)
    : _bloc = context.read<HistoryBloc>(),
      _messenger = ScaffoldMessenger.of(context),
      _strings = context.l10n;

  final HistoryBloc _bloc;
  final ScaffoldMessengerState _messenger;
  final AppLocalizations _strings;

  Future<void> remove(
    List<HttpRequestConfigEntity> entries, {
    required bool all,
  }) async {
    final order = reserveAppUndo(_messenger);
    final result = Completer<HistoryResult>();
    _bloc.add(
      all
          ? ClearHistory(
              ids: {for (final row in entries) row.id},
              completion: result,
            )
          : DeleteHistoryEntry(entries.single.id, completion: result),
    );
    final status = await result.future;
    if (_bloc.isClosed || status == HistoryResult.skipped) return;
    if (status == HistoryResult.failed) {
      showAppSnackBarVia(
        _messenger,
        all ? _strings.historyClearFailed : _strings.historyDeleteFailed,
      );
      return;
    }
    showAppSnackBarVia(
      _messenger,
      all ? _strings.historyCleared : _strings.entryDeleted,
      actionLabel: _strings.undo,
      undoOrder: order,
      duration: const Duration(seconds: 5),
      onAction: () => unawaited(_restore(entries)),
    );
  }

  Future<void> _restore(List<HttpRequestConfigEntity> entries) async {
    if (_bloc.isClosed) return;
    final result = Completer<HistoryResult>();
    _bloc.add(RestoreHistoryEntries(entries, completion: result));
    final status = await result.future;
    if (_bloc.isClosed || status != HistoryResult.failed) return;
    showAppSnackBarVia(
      _messenger,
      _strings.historyRestoreFailed,
      actionLabel: _strings.persistenceRetry,
      retry: true,
      duration: const Duration(seconds: 5),
      onAction: () => unawaited(_restore(entries)),
    );
  }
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
  final VoidCallback? onDelete;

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
    final showDelete =
        widget.onDelete != null &&
        (context.useDrawerNav || _hovered || _focused);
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
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: MethodBadge(
                          method: widget.config.method,
                          small: true,
                        ),
                      ),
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
