// PARAMS tab of the request editor: ordered key/value query parameters via
// KeyValueListEditor, with a BulkModeToggle for bulk-text editing and a
// per-row enable/disable checkbox (B1). Enabled rows derive from the URL
// (single source of truth); disabled rows are "parked" outside the URL in
// config.disabledParams and interleave at their remembered rowIndex, greyed
// and read-only (re-check to edit). Toggling updates URL + parked list in
// one event via ParamRowComposer. Composed by RequestConfigSection
// (split view) and UnifiedRequestPanel (phone).
//
// B2: drag-reorder and duplicate operate on display indices over the
// composed (enabled + parked) row list. Reorder/duplicate touch only the
// enabled/URL sequence — a parked row has no live URL position, so an
// operation sourced from one is a no-op, and a parked row's rowIndex anchor
// is never recomputed from its new display position when an enabled row's
// drag crosses it.
import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/param_row_composer.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tab_row_edits.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/widgets/live_tabs_builder.dart';
import 'package:getman/features/tabs/presentation/widgets/request_rows.dart';

const ListEquality<ParamRow> _paramRowListEquality = ListEquality<ParamRow>();
const ListEquality<ParkedParamEntity> _parkedListEquality =
    ListEquality<ParkedParamEntity>();

/// Ordered query-param editor. Duplicate keys allowed, order preserved —
/// the URL is the single source of truth for enabled rows, so edits
/// round-trip through it; parked rows ride config.disabledParams.
class ParamsTabView extends StatelessWidget {
  const new({required this.tabId, super.key});
  final String tabId;
  @override
  Widget build(BuildContext context) {
    return LiveTabsBuilder(
      buildWhen: (prev, next) {
        if (prev.openings[tabId] != next.openings[tabId]) return true;
        // URL carries the enabled query rows; disabledParams carries the
        // parked ones — together they capture any params change.
        final before = prev.tabs.byId(tabId);
        final after = next.tabs.byId(tabId);
        if (before?.collectionNodeId != after?.collectionNodeId) return true;
        final p = before?.config;
        final n = after?.config;
        return p?.id != n?.id ||
            p?.url != n?.url ||
            !_parkedListEquality.equals(p?.disabledParams, n?.disabledParams);
      },
      builder: (context, state) {
        final tab = state.tabs.byId(tabId);
        if (tab == null) return const SizedBox.shrink();
        final owner = (
          tabId: tabId,
          requestId: tab.config.id,
          nodeId: tab.collectionNodeId,
          opening: state.openings[tabId],
        );

        final composed = ParamRowComposer.compose(
          params: tab.config.params,
          parked: tab.config.disabledParams,
        );

        List<(String, String)> decode(List<ParamRow> rows) => [
          for (final r in rows) (r.key, r.value),
        ];
        var previous = composed;
        List<ParamRow> encode(List<(String, String)> rows) {
          final result = ParamRowComposer.decompose(
            rows: rows,
            preserveUnnamedParked: true,
            parked: [
              for (final (i, row) in previous.indexed)
                if (!row.enabled)
                  ParkedParamEntity(
                    key: row.key,
                    value: row.value,
                    rowIndex: i,
                  ),
            ],
          );
          return ParamRowComposer.compose(
            params: result.params,
            parked: result.parked,
          );
        }

        final bloc = context.read<TabsBloc>();
        // The next edit in this frame must see any earlier deletion too.
        return RequestRows<List<ParamRow>>(
          key: ValueKey(owner),
          owner: owner,
          header: false,
          items: composed,
          decode: decode,
          encode: encode,
          equals: _paramRowListEquality.equals,
          rowEnabled: (index) =>
              index >= composed.length || composed[index].enabled,
          onToggleEnabled: (index, key, {required enabled}) => bloc.add(
            SetTabParamEnabled(tabId, previous, index, enabled: enabled),
          ),
          onChanged: (rows) {
            bloc.add(EditTabParams(tabId, rows, previous: previous));
            previous = rows;
          },
          deleteRow: (index, _) {
            if (index < 0 || index >= previous.length) return null;
            final event = DeleteTabParam(
              tabId,
              owner.requestId,
              previous,
              index,
            );
            previous = [...previous]..removeAt(index);
            return event;
          },
          onReorder: (from, to) {
            final move = ArrangeTabParam.move(tabId, previous, from, to);
            bloc.add(move);
            previous = move.movedRows;
          },
          onDuplicate: (index) =>
              bloc.add(ArrangeTabParam.duplicate(tabId, previous, index)),
          bulkRows: () => [
            for (final r in composed)
              (key: r.key, value: r.value, disabled: !r.enabled),
          ],
          onBulk: (rows) => bloc.add(
            EditTabParams.bulk(tabId, [
              for (final r in rows)
                ParamRow(key: r.key, value: r.value, enabled: !r.disabled),
            ]),
          ),
        );
      },
    );
  }
}
