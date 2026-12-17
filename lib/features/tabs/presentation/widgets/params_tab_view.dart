// PARAMS tab of the request editor: ordered key/value query parameters via
// KeyValueListEditor, with a BulkModeToggle for bulk-text editing and a
// per-row enable/disable checkbox (B1). Enabled rows derive from the URL
// (single source of truth); disabled rows are "parked" outside the URL in
// config.disabledParams and interleave at their remembered rowIndex, greyed
// and read-only (re-check to edit). Toggling updates URL + parked list in
// one UpdateTab via ParamRowComposer. Composed by RequestConfigSection
// (split view) and UnifiedRequestPanel (phone).
//
// B2: drag-reorder and duplicate operate on display indices over the
// composed (enabled + parked) row list. Reorder/duplicate touch only the
// enabled/URL sequence — a parked row has no live URL position, so an
// operation sourced from one is a no-op, and a parked row's rowIndex anchor
// is never recomputed from its new display position when an enabled row's
// drag crosses it.
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/query_param_entity.dart';
import 'package:getman/core/utils/param_row_composer.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/request_rows.dart';

const ListEquality<ParamRow> _paramRowListEquality = ListEquality<ParamRow>();
const ListEquality<ParkedParamEntity> _parkedListEquality =
    ListEquality<ParkedParamEntity>();

/// Ordered query-param editor. Duplicate keys allowed, order preserved —
/// the URL is the single source of truth for enabled rows, so edits
/// round-trip through it; parked rows ride config.disabledParams.
class ParamsTabView extends StatelessWidget {
  const ParamsTabView({required this.tabId, super.key});
  final String tabId;
  @override
  Widget build(BuildContext context) {
    return BlocBuilder<TabsBloc, TabsState>(
      buildWhen: (prev, next) {
        // URL carries the enabled query rows; disabledParams carries the
        // parked ones — together they capture any params change.
        final p = prev.tabs.byId(tabId)?.config;
        final n = next.tabs.byId(tabId)?.config;
        return p?.url != n?.url ||
            !_parkedListEquality.equals(p?.disabledParams, n?.disabledParams);
      },
      builder: (context, state) {
        final tab = state.tabs.byId(tabId);
        if (tab == null) return const SizedBox.shrink();

        final composed = ParamRowComposer.compose(
          params: tab.config.params,
          parked: tab.config.disabledParams,
        );

        List<(String, String)> decode(List<ParamRow> rows) => [
          for (final r in rows) (r.key, r.value),
        ];
        List<ParamRow> encode(List<(String, String)> rows) {
          final result = ParamRowComposer.decompose(
            rows: rows,
            parked: tab.config.disabledParams,
          );
          return ParamRowComposer.compose(
            params: result.params,
            parked: result.parked,
          );
        }

        final edits = _ParamEdits(context.read<TabsBloc>(), tabId);
        return RequestRows<List<ParamRow>>(
          tabId: tabId,
          header: false,
          items: composed,
          decode: decode,
          encode: encode,
          equals: _paramRowListEquality.equals,
          rowEnabled: (index) =>
              index >= composed.length || composed[index].enabled,
          onToggleEnabled: (index, key, {required enabled}) =>
              edits.toggle(index, enabled: enabled),
          onChanged: edits.emit,
          onReorder: edits.reorder,
          onDuplicate: edits.duplicate,
          bulkRows: () => [
            for (final r in composed)
              (key: r.key, value: r.value, disabled: !r.enabled),
          ],
          onBulk: (rows) => edits.emit([
            for (final r in rows)
              ParamRow(key: r.key, value: r.value, enabled: !r.disabled),
          ]),
        );
      },
    );
  }
}

class _ParamEdits {
  _ParamEdits(this.bloc, this.tabId);
  final TabsBloc bloc;
  final String tabId;
  void emit(List<ParamRow> rows) {
    final current = bloc.state.tabs.byId(tabId);
    if (current == null) return;
    bloc.add(
      UpdateTab(
        current.copyWith(
          config: current.config.copyWith(
            params: [
              for (final r in rows)
                if (r.enabled) QueryParamEntity(key: r.key, value: r.value),
            ],
            disabledParams: [
              for (final (i, r) in rows.indexed)
                if (!r.enabled)
                  ParkedParamEntity(
                    key: r.key,
                    value: r.value,
                    rowIndex: i,
                  ),
            ],
          ),
        ),
      ),
    );
  }

  void reorder(int oldIndex, int newIndex) =>
      _editEnabled(oldIndex, destination: newIndex);
  void duplicate(int index) => _editEnabled(index);

  // Disabled rows keep their display anchors. Only enabled rows appear in
  // the URL, so translate both display indices before editing that sequence.
  void _editEnabled(int index, {int? destination}) {
    final tab = bloc.state.tabs.byId(tabId);
    if (tab == null) return;
    final params = tab.config.params;
    final rows = ParamRowComposer.compose(
      params: params,
      parked: tab.config.disabledParams,
    );
    if (index < 0 || index >= rows.length || !rows[index].enabled) return;
    int position(int end) => rows.take(end).where((r) => r.enabled).length;
    final source = position(index);
    final edited = [...params];
    if (destination == null) {
      edited.insert(source + 1, params[source]);
    } else {
      final target = destination.clamp(0, rows.length - 1);
      // A destination beyond the source indexes the list after removal.
      final to = target > index ? position(target + 1) - 1 : position(target);
      final row = edited.removeAt(source);
      edited.insert(to, row);
    }
    bloc.add(
      UpdateTab(tab.copyWith(config: tab.config.copyWith(params: edited))),
    );
  }

  void toggle(int displayIndex, {required bool enabled}) {
    final current = bloc.state.tabs.byId(tabId);
    if (current == null) return;
    final result = enabled
        ? ParamRowComposer.unpark(
            params: current.config.params,
            parked: current.config.disabledParams,
            displayIndex: displayIndex,
          )
        : ParamRowComposer.park(
            params: current.config.params,
            parked: current.config.disabledParams,
            displayIndex: displayIndex,
          );
    // Single UpdateTab: URL rewrite + parked list change atomically.
    bloc.add(
      UpdateTab(
        current.copyWith(
          config: current.config.copyWith(
            params: result.params,
            disabledParams: result.parked,
          ),
        ),
      ),
    );
  }
}
