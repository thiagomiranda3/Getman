// Editor for urlencoded/multipart form body fields (MultipartFieldEntity
// list on config.formFields); multipart rows can toggle to a file picker.
// Owns per-row controllers and echo-suppresses its own emissions like
// KeyValueListEditor. Form only shows text rows. Keep the multipart rows
// in their original positions when editing, saving or undoing a deletion.
import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/key_value_list_editor.dart'
    show KeyValueListEditor;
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
import 'package:getman/l10n/l10n.dart';

/// Editor for `urlencoded` / `multipart` form bodies. Backs the list of
/// [MultipartFieldEntity] on `config.formFields`. When [allowFiles] is true
/// (multipart), each row can toggle to a file picker; otherwise (urlencoded)
/// rows are text-only.
///
/// Holds its own row controllers and suppresses echoes of its own emissions
/// (mirrors [KeyValueListEditor]) so typing never loses focus across the bloc
/// round-trip.
class FormDataEditor extends StatefulWidget {
  const new({required this.tabId, required this.allowFiles, super.key});
  final String tabId;
  final bool allowFiles;

  @override
  State<FormDataEditor> createState() => _FormDataEditorState();
}

const ListEquality<MultipartFieldEntity> _fieldListEquality =
    ListEquality<MultipartFieldEntity>();

class _FormDataEditorState extends State<FormDataEditor> {
  late List<_RowState> _rows;
  List<MultipartFieldEntity>? _lastEmitted;

  @override
  void initState() {
    super.initState();
    _initRows(_currentFields());
  }

  List<MultipartFieldEntity> _currentFields() =>
      context
          .read<TabsBloc>()
          .state
          .tabs
          .byId(widget.tabId)
          ?.config
          .formFields ??
      const [];

  void _initRows(List<MultipartFieldEntity> fields) {
    _rows = [for (final f in fields) _RowState.from(f), _RowState.empty()];
  }

  @override
  void didUpdateWidget(FormDataEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tabId != oldWidget.tabId) {
      _disposeRows();
      _initRows(_currentFields());
      _lastEmitted = null;
    } else if (!widget.allowFiles && oldWidget.allowFiles) {
      // A nameless picker can be the last row when switching modes.
      _ensureTextEntry();
    }
  }

  void _ensureTextEntry() {
    if (_rows.isEmpty ||
        _rows.last.isFile ||
        _rows.last.nameController.text.isNotEmpty) {
      _rows.add(_RowState.empty());
    }
  }

  void _disposeRows() {
    for (final r in _rows) {
      r.dispose();
    }
  }

  @override
  void dispose() {
    _disposeRows();
    super.dispose();
  }

  void _emit() {
    final fields = <MultipartFieldEntity>[
      for (final r in _rows)
        if (r.nameController.text.isNotEmpty) r.toEntity(),
    ];
    _lastEmitted = fields;
    final bloc = context.read<TabsBloc>();
    final tab = bloc.state.tabs.byId(widget.tabId);
    if (tab == null) return;
    bloc.add(
      UpdateTab(tab.copyWith(config: tab.config.copyWith(formFields: fields))),
    );
  }

  void _delete(_RowState row) {
    final index = _rows.indexOf(row);
    if (index < 0) return;
    final rows = _rows;
    final saved = rows
        .take(index)
        .where((r) => r.nameController.text.isNotEmpty)
        .length;
    final deleted = row.toEntity();
    final tabId = widget.tabId;
    final bloc = context.read<TabsBloc>();
    final requestId = bloc.state.findTab(tabId)?.config.id;
    setState(() {
      _rows.removeAt(index).dispose();
      _ensureTextEntry();
    });
    _emit();
    if (deleted.name.isEmpty &&
        deleted.value.isEmpty &&
        deleted.filePath == null) {
      return;
    }
    final remaining = _lastEmitted;
    showAppSnackBar(
      context,
      context.l10n.formFieldDeleted,
      actionLabel: context.l10n.undo,
      duration: const Duration(seconds: 5),
      onAction: () {
        if (bloc.isClosed) return;
        final tab = bloc.state.findTab(tabId);
        if (tab == null || tab.config.id != requestId) return;
        if (mounted && identical(_rows, rows)) {
          // Restore just this row, including duplicate names. Other rows
          // may contain new text, selections or still-unnamed drafts.
          setState(
            () => _rows.insert(
              index.clamp(0, _rows.length),
              _RowState.from(deleted),
            ),
          );
          _emit();
        } else if (deleted.name.isNotEmpty &&
            _fieldListEquality.equals(tab.config.formFields, remaining)) {
          // The editor was evicted or changed body type. An external
          // replacement of the form must always win over an old Undo.
          final fields = [...tab.config.formFields]..insert(saved, deleted);
          bloc.add(
            UpdateTab(
              tab.copyWith(config: tab.config.copyWith(formFields: fields)),
            ),
          );
        }
      },
    );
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
      _emit();
    },
  );

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;

    final visible = [
      for (final row in _rows)
        if (widget.allowFiles || !row.isFile) row,
    ];
    return TabVariableContextBuilder(
      tabId: widget.tabId,
      builder: (context, varContext) => BlocListener<TabsBloc, TabsState>(
        listenWhen: (prev, next) => !_fieldListEquality.equals(
          prev.tabs.byId(widget.tabId)?.config.formFields,
          next.tabs.byId(widget.tabId)?.config.formFields,
        ),
        listener: (context, state) {
          final fields =
              state.tabs.byId(widget.tabId)?.config.formFields ?? const [];
          if (_lastEmitted != null &&
              _fieldListEquality.equals(fields, _lastEmitted)) {
            return;
          }
          setState(() {
            _disposeRows();
            _initRows(fields);
            _lastEmitted = null;
          });
        },
        child: ListView.builder(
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
            onChanged: (_) => _emit(),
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
              _emit();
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
