// Shared row and bulk modes. Each host owns its ordering and key semantics.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/bulk_kv_editor.dart';
import 'package:getman/core/ui/widgets/key_value_list_editor.dart';
import 'package:getman/core/ui/widgets/tab_variable_context_builder.dart';
import 'package:getman/core/utils/bulk_kv_codec.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/recent_values.dart';
import 'package:getman/features/tabs/presentation/bloc/tab_row_edits.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/widgets/bulk_mode_toggle.dart';
import 'package:getman/l10n/l10n.dart';

class RequestRows<T extends Object> extends StatefulWidget {
  const new({
    required this.tabId,
    required this.items,
    required this.decode,
    required this.encode,
    required this.equals,
    required this.onToggleEnabled,
    required this.onChanged,
    required this.onReorder,
    required this.onDuplicate,
    required this.deleteRow,
    required this.bulkRows,
    required this.onBulk,
    required this.header,
    this.rowEnabled,
    this.disabledKeys,
    this.footer,
    super.key,
  }) : assert(
         (rowEnabled == null) != (disabledKeys == null),
         'Provide exactly one way to determine whether a row is enabled.',
       );
  final Widget? footer;
  final String tabId;
  final T items;
  final List<(String, String)> Function(T) decode;
  final T Function(List<(String, String)>) encode;
  final bool Function(T, T) equals;
  final bool Function(int)? rowEnabled;
  final Set<String>? disabledKeys;
  final void Function(int, String, {required bool enabled}) onToggleEnabled;
  final ValueChanged<T> onChanged;
  final void Function(int, int) onReorder;
  final ValueChanged<int> onDuplicate;
  final DeleteTabRow? Function(int index, String key) deleteRow;
  final List<BulkKvRow> Function() bulkRows;
  final ValueChanged<List<BulkKvRow>> onBulk;
  final bool header;

  @override
  State<RequestRows<T>> createState() => _RequestRowsState<T>();
}

class _RequestRowsState<T extends Object> extends State<RequestRows<T>> {
  bool _bulk = false;
  String get _prefix => widget.header ? 'header' : 'param';

  List<String> _recent(String key) => RecentValues.lookup(
    history: context.read<HistoryBloc?>()?.state.history ?? const [],
    url:
        context.read<TabsBloc>().state.tabs.byId(widget.tabId)?.config.url ??
        '',
    key: key,
    header: widget.header,
  );

  // The editor can disappear while Bulk or another tab is active. Keep
  // the undo tied to the request and messenger that accepted the edit.
  Future<void> _delete(int index, String key) async {
    final event = widget.deleteRow(index, key);
    if (event == null) return;
    final bloc = context.read<TabsBloc>();
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.l10n;
    final id = event.tabId;
    if (bloc.isClosed) return;
    bloc.add(event);
    final undo = await event.removed.future;
    if (undo == null || bloc.isClosed) return;
    showAppSnackBarVia(
      messenger,
      strings.rowDeleted,
      duration: const Duration(seconds: 5),
      actionLabel: strings.undo,
      onAction: () {
        if (!bloc.isClosed) bloc.add(RestoreTabRow(id, undo));
      },
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      BulkModeToggle(
        bulk: _bulk,
        onToggle: () => setState(() => _bulk = !_bulk),
      ),
      Expanded(
        child: _bulk
            ? BulkKvEditor(
                fieldPrefix: _prefix,
                initialText: BulkKvCodec.serializeRows(widget.bulkRows()),
                canonicalize: (raw) =>
                    BulkKvCodec.serializeRows(BulkKvCodec.parseRows(raw)),
                onChanged: (text) => widget.onBulk(BulkKvCodec.parseRows(text)),
              )
            : TabVariableContextBuilder(
                tabId: widget.tabId,
                builder: (context, variables) => KeyValueListEditor<T>(
                  variableContext: variables,
                  fieldPrefix: _prefix,
                  disabledRowsReadOnly: !widget.header,
                  supportsRecentValues: (key) =>
                      RecentValues.supports(key, header: widget.header),
                  recentValues: _recent,
                  items: widget.items,
                  decode: widget.decode,
                  encode: widget.encode,
                  equals: widget.equals,
                  rowEnabled: widget.rowEnabled,
                  disabledKeys: widget.disabledKeys,
                  onToggleEnabled: (index, key, _, enabled) =>
                      widget.onToggleEnabled(index, key, enabled: enabled),
                  onChanged: widget.onChanged,
                  onDeleteRow: (index, key) => unawaited(_delete(index, key)),
                  onReorder: widget.onReorder,
                  onDuplicate: widget.onDuplicate,
                ),
              ),
      ),
      ?widget.footer,
    ],
  );
}
