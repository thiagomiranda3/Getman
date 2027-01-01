// Shared row and bulk modes. Each host owns its ordering and key semantics.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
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
import 'package:getman/features/tabs/presentation/widgets/request_editor_layout.dart';
import 'package:getman/features/tabs/presentation/widgets/request_input_scroll.dart';
import 'package:getman/l10n/l10n.dart';

// Editing a shadowed header or a partial Bulk line can leave the request
// unchanged. The stack must still protect this editor's local text and Undo.
class RequestRowsEdited extends Notification {
  const new(this.tabId);

  final String tabId;
}

// Weakly scoped to this opening, never the tab id which Reopen can reuse.
// Saving a copy can replace the request without closing the tab.
typedef RequestRowsOwner = ({
  String tabId,
  String requestId,
  String? nodeId,
  Object? opening,
});

class _RowDraft {
  bool bulk = false;
  final rows = KeyValueListDraft();
  final text = BulkKvDraft();
}

class _Drafts {
  new(this.requestId, this._nodeId);

  final String requestId;
  String? _nodeId;
  final headers = _RowDraft();
  final params = _RowDraft();

  static final _open = Expando<_Drafts>();

  static _RowDraft forEditor(RequestRowsOwner owner, {required bool header}) {
    final key = owner.opening;
    if (key == null) return _RowDraft();
    var drafts = _open[key];
    if (drafts == null ||
        drafts.requestId != owner.requestId ||
        drafts._nodeId != null && drafts._nodeId != owner.nodeId) {
      _open[key] = drafts = _Drafts(owner.requestId, owner.nodeId);
    } else {
      // The first save attaches a node to the same request. Keep local
      // input through that transition. A later copy has its own identity.
      drafts._nodeId ??= owner.nodeId;
    }
    return header ? drafts.headers : drafts.params;
  }
}

class RequestRows<T extends Object> extends StatefulWidget {
  const new({
    required this.owner,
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
  final RequestRowsOwner owner;
  String get tabId => owner.tabId;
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
  late final _RowDraft _draft;
  final _scroll = RequestInputScrollController();
  bool _edited = false;

  void _recordEdit() {
    if (_edited) return;
    _edited = true;
    RequestRowsEdited(widget.tabId).dispatch(context);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _draft = _Drafts.forEditor(widget.owner, header: widget.header);
  }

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

  List<BulkKvRow>? _lastBulk;

  Widget _bulkEditor() {
    _draft.rows.reconcile(widget.items, widget.equals);
    const equality = ListEquality<BulkKvRow>();
    final rows = widget.bulkRows();
    final initial = BulkKvCodec.serializeRows(rows);
    // Skip a bare //, whitespace or a value without a key. Republishing the
    // unchanged rows would normalize the URL or replace a queued header.
    // Cache the latest projection across echoes and advance it synchronously
    // so a quick change back to the original text still reaches the host.
    var previous = equality.equals(rows, _lastBulk) ? _lastBulk : null;
    return BulkKvEditor(
      draft: _draft.text,
      fieldPrefix: _prefix,
      initialText: initial,
      canonicalize: (raw) =>
          BulkKvCodec.serializeRows(BulkKvCodec.parseRows(raw)),
      onChanged: (text) {
        _recordEdit();
        final before = previous ?? BulkKvCodec.parseRows(initial);
        final after = BulkKvCodec.parseRows(text);
        previous = _lastBulk = after;
        if (!equality.equals(before, after)) widget.onBulk(after);
      },
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      BulkModeToggle(
        bulk: _draft.bulk,
        onToggle: () => setState(() {
          _draft.bulk = !_draft.bulk;
          _lastBulk = null;
        }),
      ),
      Expanded(
        child: RequestEditorLayout(
          controls: widget.footer,
          below: true,
          reserve: 2 * context.appLayout.controlHeight,
          child: _draft.bulk
              ? _bulkEditor()
              : TabVariableContextBuilder(
                  tabId: widget.tabId,
                  builder: (context, variables) => KeyValueListEditor<T>(
                    scrollController: _scroll,
                    draft: _draft.rows,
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
                    onChanged: (rows) {
                      _recordEdit();
                      widget.onChanged(rows);
                    },
                    onDeleteRow: (index, key) => unawaited(_delete(index, key)),
                    onReorder: widget.onReorder,
                    onDuplicate: widget.onDuplicate,
                  ),
                ),
        ),
      ),
    ],
  );
}
