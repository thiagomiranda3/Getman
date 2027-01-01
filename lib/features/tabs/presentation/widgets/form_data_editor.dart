// Editor for urlencoded/multipart form body fields (MultipartFieldEntity
// list on config.formFields); multipart rows can toggle to a file picker.
// Owns per-row controllers and reconciles only the latest model each
// frame. Form only shows text rows. Keep the multipart rows
// in their original positions when editing, saving or undoing a deletion.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/tab_variable_context_builder.dart';
import 'package:getman/core/ui/widgets/variable_highlight_controller.dart';
import 'package:getman/core/ui/widgets/variable_text_field.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/core/utils/path_utils.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/request_file_picker.dart';
import 'package:getman/features/tabs/presentation/widgets/request_input_scroll.dart';
import 'package:getman/l10n/l10n.dart';

/// Editor for `urlencoded` / `multipart` form bodies. Backs the list of
/// [MultipartFieldEntity] on `config.formFields`. When [allowFiles] is true
/// (multipart), each row can toggle to a file picker; otherwise (urlencoded)
/// rows are text-only.
///
/// Holds its own row controllers and ignores echoes of local edits so focus,
/// selections and unnamed drafts survive the bloc round-trip.
class FormDataEditor extends StatefulWidget {
  const new({required this.tabId, required this.allowFiles, super.key});
  final String tabId;
  final bool allowFiles;

  /// An evicted form cannot observe a switch to a non-form editor itself.
  static void discardDraft(TabsState state, String tabId) {
    final opening = state.openings[tabId];
    if (opening != null) _drafts[opening] = null;
  }

  @override
  State<FormDataEditor> createState() => _FormDataEditorState();
}

const ListEquality<MultipartFieldEntity> _fieldListEquality =
    ListEquality<MultipartFieldEntity>();

// The opening is a weak key. Nothing stored here refers to a tab, response,
// controller, focus node, file handle or the platform picker's bytes.
typedef _RowInput = ({
  TextEditingValue name,
  TextEditingValue value,
  bool isFile,
  String? filePath,
  String? fileName,
  String? contentType,
});

// Null slots are named fields without local edits.
bool _isNamed(_RowInput? input) => input == null || input.name.text.isNotEmpty;

typedef _RemovedRow = ({
  int index,
  _RowInput input,
  MultipartFieldEntity field,
});

typedef _FormDraft = ({
  _UndoTarget? undo,
  TabFormSource source,
  List<_RowInput?> rows,
  double offset,
});

final _drafts = Expando<_FormDraft>();

// A mounted editor can restore in place. While it is away, retain only
// the identity of its target in the draft. The snackbar owns the deleted
// input and must not keep a disposed editor or its other rows alive.
class _UndoTarget {
  ValueChanged<_RemovedRow>? insert;

  VoidCallback forRemoval(
    TabsBloc bloc,
    String tabId,
    Object? opening,
    _RemovedRow removed,
  ) => () {
    if (bloc.isClosed || !identical(bloc.state.openings[tabId], opening)) {
      return;
    }
    final active = insert;
    if (active != null) {
      active(removed);
      return;
    }
    if (opening == null) return;
    final draft = _drafts[opening];
    if (draft == null ||
        !identical(draft.undo, this) ||
        !draft.source.matches(bloc.state.findTab(tabId))) {
      return;
    }

    // The projection excludes local rows without a key. Mirror the same
    // insertion into both lists without serializing any unfinished fields.
    final rows = [...draft.rows];
    final index = removed.index.clamp(0, rows.length);
    var source = draft.source;
    if (removed.field.name.isNotEmpty) {
      final named = rows.take(index).where(_isNamed).length;
      final fields = [...source.fields]..insert(named, removed.field);
      bloc.add(
        EditTabForm(tabId, fields, origin: (opening: opening, source: source)),
      );
      source = source.withFields(fields);
    }
    rows.insert(index, removed.input);
    _drafts[opening] = (
      source: source,
      rows: rows,
      offset: draft.offset,
      undo: null,
    );
  };
}

class _FormDataEditorState extends State<FormDataEditor> {
  late RequestInputScrollController _scroll;
  late TabsBloc _tabs;
  Object? _opening;
  // Last model applied or emitted. Unnamed drafts stay out of this list.
  TabFormSource? _source;
  _UndoTarget? _undo;
  late List<_RowState> _rows;

  @override
  void initState() {
    super.initState();
    _tabs = context.read<TabsBloc>();
    _initRows();
  }

  // Most slots are null. Rebuild untouched named rows from their model.
  // Imported forms can already include nameless rows. Their exact positions
  // live in the draft, so never append them a second time from the model.
  List<_RowState> _restoreRows(_FormDraft draft) {
    final named = draft.source.fields.where((f) => f.name.isNotEmpty).iterator;
    final rows = <_RowState>[];
    for (final input in draft.rows) {
      if (_isNamed(input)) named.moveNext();
      rows.add(
        input == null
            ? _RowState.from(named.current)
            : _RowState.restore(input),
      );
    }
    return rows;
  }

  // The normal path only scans the current panel. Deactivation may occur
  // just after a panel switch or a move to another panel.
  HttpRequestTabEntity? _tabOf(TabsState state) =>
      state.tabs.byId(widget.tabId) ?? state.findTab(widget.tabId);

  void _initRows() {
    final state = _tabs.state;
    final tab = _tabOf(state);
    final opening = _opening = state.openings[widget.tabId];
    _source = tab == null ? null : TabFormSource.of(tab);
    final draft = opening == null ? null : _drafts[opening];
    if (opening != null) _drafts[opening] = null;
    final restore = draft != null && draft.source.matches(tab);
    _undo = restore ? draft.undo : null;
    _undo?.insert = _restoreDeleted;
    _rows = restore
        ? _restoreRows(draft)
        : [
            if (tab != null)
              for (final f in tab.config.formFields) _RowState.from(f),
            _RowState.empty(),
          ];
    _scroll = RequestInputScrollController(
      initialScrollOffset: restore ? draft.offset : 0,
      keepScrollOffset: false,
    );
  }

  // A local setState (for example adding a trailing row) can already
  // have scheduled a build when the BLoC rejects an obsolete edit. In
  // that case the provider skips didChangeDependencies for this frame.
  void _syncModel() {
    _tabs = context.read<TabsBloc>();
    final state = _tabs.state;
    final tab = _tabOf(state);
    if (tab != null &&
        identical(_opening, state.openings[widget.tabId]) &&
        _source?.matches(tab) == true) {
      _source = TabFormSource.of(tab);
      return;
    }
    _disposeRows();
    _initRows();
  }

  @override
  void didUpdateWidget(FormDataEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tabId != oldWidget.tabId ||
        widget.allowFiles != oldWidget.allowFiles) {
      _disposeRows();
      _initRows();
    }
  }

  @override
  void activate() {
    super.activate();
    final opening = _opening;
    if (opening != null) _drafts[opening] = null;
    _undo?.insert = _restoreDeleted;
  }

  // Deactivation precedes a replacement view's first frame. A model change
  // that removed this editor (including a body type change) must win.
  @override
  void deactivate() {
    _undo?.insert = null;
    final opening = _opening;
    if (opening != null) {
      final state = _tabs.state;
      final tab = _tabOf(state);
      if (tab != null &&
          identical(state.openings[widget.tabId], opening) &&
          _source?.matches(tab) == true) {
        final offset = _scroll.hasClients ? _scroll.offset : 0.0;
        _drafts[opening] =
            _undo != null || offset > 0 || _rows.any((row) => row.hasLocalInput)
            ? (
                undo: _undo,
                source: TabFormSource.of(tab),
                rows: [
                  for (final row in _rows)
                    if (row.nameController.text.isEmpty || row.hasLocalInput)
                      row.capture()
                    else
                      null,
                ],
                offset: offset,
              )
            : null;
      }
    }
    super.deactivate();
  }

  void _ensureTextEntry() {
    if (_rows.isEmpty ||
        _rows.last.isFile ||
        _rows.last.nameController.text.isNotEmpty) {
      _rows.add(_RowState.empty());
    }
  }

  void _disposeRows() {
    _undo?.insert = null;
    _scroll.dispose();
    for (final r in _rows) {
      r.dispose();
    }
  }

  @override
  void dispose() {
    _disposeRows();
    super.dispose();
  }

  Completer<bool>? _emit({_RowState? changedValue, bool deleting = false}) {
    // Editing a local value cannot replay an old set of named fields over
    // a replacement already in the queue.
    if (changedValue?.nameController.text.isEmpty == true) return null;
    final fields = <MultipartFieldEntity>[
      for (final r in _rows)
        if (r.nameController.text.isNotEmpty) r.toEntity(),
    ];
    final source = _source;
    if (source == null || _fieldListEquality.equals(source.fields, fields)) {
      return null;
    }
    // The next keystroke may arrive before this edit reaches the BLoC.
    _source = source.withFields(fields);
    final accepted = deleting ? Completer<bool>() : null;
    _tabs.add(
      EditTabForm(
        widget.tabId,
        fields,
        origin: (opening: _opening, source: source),
        accepted: accepted,
      ),
    );
    return accepted;
  }

  Future<void> _delete(_RowState row) async {
    final index = _rows.indexOf(row);
    if (index < 0 || _source == null || _tabs.isClosed) return;
    final removed = (index: index, input: row.capture(), field: row.toEntity());
    setState(() {
      _rows.removeAt(index).dispose();
      _ensureTextEntry();
    });
    final accepted = _emit(deleting: true);
    final input = removed.input;
    if (input.name.text.isEmpty &&
        input.value.text.isEmpty &&
        input.filePath == null) {
      return;
    }
    final bloc = _tabs;
    final tabId = widget.tabId;
    final opening = _opening;
    final target = _undo ??= _UndoTarget()..insert = _restoreDeleted;
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.l10n;
    final order = reserveAppUndo(messenger);
    // Local rows have no queued change. For named rows, matching the final
    // list cannot prove this gesture removed anything.
    if (accepted != null && !await accepted.future) return;
    if (bloc.isClosed || !identical(bloc.state.openings[tabId], opening)) {
      return;
    }
    showAppSnackBarVia(
      messenger,
      strings.formFieldDeleted,
      undoOrder: order,
      actionLabel: strings.undo,
      duration: const Duration(seconds: 5),
      onAction: target.forRemoval(bloc, tabId, opening, removed),
    );
  }

  void _restoreDeleted(_RemovedRow removed) {
    _undo?.insert = null;
    _undo = null;
    final row = _RowState.restore(removed.input);
    setState(() => _rows.insert(removed.index.clamp(0, _rows.length), row));
    _emit(changedValue: row);
  }

  Future<void> _pickFile(_RowState row) => pickRequestFile(
    context,
    widget.tabId,
    pathUnavailable: context.l10n.uploadNative,
    rowAvailable: () => widget.allowFiles && row.isFile && _rows.contains(row),
    onPicked: (path, name) {
      setState(() {
        row
          ..filePath = path
          ..fileName = name;
      });
      _emit(changedValue: row);
    },
  );

  @override
  Widget build(BuildContext context) {
    _syncModel();
    // Like UrlField, compare the final model against what is in the editor.
    // Replaying intermediate input echoes would dispose focused rows and
    // erase drafts that do not yet have a name.
    context.select<TabsBloc, Record>((bloc) {
      final state = bloc.state;
      final tab = _tabOf(state);
      return (
        state.openings[widget.tabId],
        tab?.collectionNodeId,
        _source?.matches(tab),
      );
    });
    final layout = context.appLayout;

    final visible = [
      for (final row in _rows)
        if (widget.allowFiles || !row.isFile) row,
    ];
    return TabVariableContextBuilder(
      tabId: widget.tabId,
      builder: (context, varContext) => ListView.builder(
        key: ObjectKey(_scroll),
        controller: _scroll,
        padding: EdgeInsets.all(layout.pagePadding),
        itemCount: visible.length,
        findChildIndexCallback: (key) {
          if (key case ObjectKey(value: final _RowState row)) {
            final index = visible.indexOf(row);
            return index < 0 ? null : index;
          }
          return null;
        },
        itemBuilder: (context, index) =>
            _buildRow(context, visible[index], varContext),
      ),
    );
  }

  Widget _buildRow(
    BuildContext context,
    _RowState row,
    LayeredVariableContext varContext,
  ) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final textStyle = TextStyle(
      fontSize: layout.fontSizeNormal,
      fontWeight: context.appTypography.titleWeight,
    );
    final fieldPadding = EdgeInsets.all(layout.isCompact ? 8 : 12);

    final nameField = requestTextField(
      key: ValueKey('name_${row.id}'),
      controller: row.nameController,
      focusNode: row.nameFocus,
      style: textStyle,
      decoration: InputDecoration(
        hintText: context.l10n.fieldKey,
        isDense: true,
        contentPadding: fieldPadding,
      ),
      onChanged: (val) {
        if (identical(row, _rows.last) && val.isNotEmpty) {
          setState(() => _rows.add(_RowState.empty()));
        }
        _emit();
      },
    );

    final valueWidget = row.isFile
        ? _FilePickButton(
            label: row.fileName ?? context.l10n.chooseFile,
            onTap: () => _pickFile(row),
          )
        : VariableTextField(
            fieldKey: ValueKey('val_${row.id}'),
            variables: varContext,
            controller: row.valueController,
            focusNode: row.valueFocus,
            onChanged: (_) => _emit(changedValue: row),
            style: textStyle,
            decoration: InputDecoration(
              hintText: context.l10n.value,
              isDense: true,
              contentPadding: fieldPadding,
            ),
          );

    final children = <Widget>[
      Expanded(child: nameField),
      SizedBox(width: layout.isCompact ? 8 : 12),
      Expanded(child: valueWidget),
    ];

    if (widget.allowFiles) {
      children.add(
        context.appDecoration.wrapInteractive(
          child: IconButton(
            icon: Icon(
              row.isFile ? Icons.text_fields : Icons.attach_file,
              size: layout.isCompact ? 20 : 24,
              color: theme.colorScheme.onSurface,
            ),
            tooltip: row.isFile
                ? context.l10n.useText
                : context.l10n.attachFile,
            onPressed: () {
              setState(() => row.isFile = !row.isFile);
              _emit(changedValue: row);
            },
          ),
        ),
      );
    }

    children.add(
      context.appDecoration.wrapInteractive(
        child: IconButton(
          icon: Icon(
            Icons.delete_outline,
            size: layout.isCompact ? 20 : 24,
            color: theme.colorScheme.error,
          ),
          tooltip: context.l10n.delete,
          onPressed: () => _delete(row),
        ),
      ),
    );

    return Padding(
      key: ObjectKey(row),
      padding: EdgeInsets.only(bottom: layout.isCompact ? 8.0 : 12.0),
      child: Row(children: children),
    );
  }
}

class _FilePickButton extends StatelessWidget {
  const new({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return context.appDecoration.wrapInteractive(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: layout.inputPadding,
          vertical: layout.inputPaddingVertical,
        ),
        decoration: BoxDecoration(
          border: Border.all(
            color: theme.dividerColor,
            width: layout.borderThin,
          ),
          borderRadius: BorderRadius.circular(context.appShape.inputRadius),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.upload_file,
              size: layout.smallIconSize,
              color: theme.colorScheme.secondary,
            ),
            SizedBox(width: layout.tabSpacing),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: layout.fontSizeNormal,
                  fontWeight: context.appTypography.titleWeight,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Per-row mutable UI state. [id] keys the row's widgets stably across
/// rebuilds.
class _RowState {
  new({
    required this.nameController,
    required this.valueController,
    required this.valueFocus,
    this.isFile = false,
    this.filePath,
    this.fileName,
    this.contentType,
  }) : id = _counter++;

  factory from(MultipartFieldEntity f) => _RowState(
    nameController: TextEditingController(text: f.name),
    valueController: VariableHighlightController(text: f.value),
    valueFocus: FocusNode(),
    isFile: f.isFile,
    filePath: f.filePath,
    fileName: f.filePath == null ? null : PathUtils.basename(f.filePath!),
    contentType: f.contentType,
  );

  factory restore(_RowInput input) => _RowState(
    nameController: TextEditingController.fromValue(input.name),
    valueController: VariableHighlightController()..value = input.value,
    valueFocus: FocusNode(),
    isFile: input.isFile,
    filePath: input.filePath,
    fileName: input.fileName,
    contentType: input.contentType,
  );

  factory empty() => _RowState(
    nameController: TextEditingController(),
    valueController: VariableHighlightController(),
    valueFocus: FocusNode(),
  );
  static int _counter = 0;
  final int id;
  final TextEditingController nameController;
  final FocusNode nameFocus = FocusNode();
  final VariableHighlightController valueController;
  final FocusNode valueFocus;
  bool isFile;
  String? filePath;
  String? fileName;
  // No UI input yet; preserved here so a content type set via import / the
  // workspace mirror survives an edit instead of being dropped on re-emit.
  String? contentType;

  bool get hasLocalInput =>
      nameController.selection.isValid ||
      valueController.selection.isValid ||
      nameController.text.isEmpty &&
          (isFile || valueController.text.isNotEmpty) ||
      (isFile ? valueController.text.isNotEmpty : filePath != null);

  // Keep inactive text when the picker is shown, and vice versa. A new IME
  // connection can reuse the selection but never a composing range.
  _RowInput capture() => (
    name: nameController.value.copyWith(composing: TextRange.empty),
    value: valueController.value.copyWith(composing: TextRange.empty),
    isFile: isFile,
    filePath: filePath,
    fileName: fileName,
    contentType: contentType,
  );

  MultipartFieldEntity toEntity() => MultipartFieldEntity(
    name: nameController.text,
    value: isFile ? '' : valueController.text,
    isFile: isFile,
    filePath: isFile ? filePath : null,
    contentType: isFile ? contentType : null,
  );

  void dispose() {
    nameController.dispose();
    nameFocus.dispose();
    valueController.dispose();
    valueFocus.dispose();
  }
}
