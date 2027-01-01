// Editor dialog for a folder's collection-scoped variables, with per-row
// secret toggles (KeyValueListEditor). Local state is only committed to
// CollectionsBloc via UpdateNodeVariables when SAVE is pressed; stale
// secret flags for removed keys are pruned before dispatch.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/draft_exit_guard.dart';
import 'package:getman/core/ui/widgets/key_value_list_editor.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/l10n/l10n.dart';

/// Editor for a folder's collection-scoped variables (with per-row secret
/// toggles). Local state is committed on SAVE via [UpdateNodeVariables].
class CollectionVariablesDialog extends StatefulWidget {
  const new({required this.node, required this.origin, super.key});
  final CollectionActionOrigin origin;
  final CollectionNodeEntity node;

  static Future<void> show(BuildContext context, CollectionNodeEntity node) {
    final collectionsBloc = context.read<CollectionsBloc>();
    final origin = CollectionActionOrigin.capture(context, collectionsBloc);
    return showResponsiveDialog<void>(
      context,
      builder: (dialogContext) => BlocProvider<CollectionsBloc>.value(
        value: collectionsBloc,
        child: ScaffoldMessenger(
          child: CollectionVariablesDialog(node: node, origin: origin),
        ),
      ),
    );
  }

  @override
  State<CollectionVariablesDialog> createState() =>
      _CollectionVariablesDialogState();
}

typedef _VariableRows = List<(String, String)>;

class _CollectionVariablesDialogState extends State<CollectionVariablesDialog> {
  // Reparent the existing content when the dialog switches between a
  // full-screen page and a card. The child owns local drafts and Undo.
  final GlobalKey _content = GlobalKey();
  // The saved map cannot represent a value typed before its name.
  // Keep raw rows until Save, just like the folder header editor.
  late final _VariableRows _initial = [
    for (final e in widget.node.variables.entries) (e.key, e.value),
  ];
  late _VariableRows _rows = _initial;
  late Set<String> _secretKeys = widget.node.secretKeys;
  bool _hasConflict = false;
  bool _saving = false;

  bool _hasChanges() =>
      _hasConflict ||
      !const SetEquality<String>().equals(
        widget.node.secretKeys,
        _secretKeys,
      ) ||
      !const IterableEquality<(String, String)>().equals(
        _rows.where((row) => row != ('', '')),
        _initial.where((row) => row != ('', '')),
      );

  Future<void> _save() async {
    if (!mounted ||
        _hasConflict ||
        _saving ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final bloc = widget.origin.bloc;
    if (widget.origin.current()) {
      _saving = true;
      final accepted = Completer<bool>();
      final variables = {
        for (final (key, value) in _rows)
          if (key.trim().isNotEmpty) key.trim(): value,
      };
      bloc.add(
        UpdateNodeVariables(
          widget.node.id,
          variables,
          // Never persist secret flags for variables that no longer exist.
          _secretKeys.intersection(variables.keys.toSet()),
          canApply: widget.origin.current,
          expectedVariables: widget.node.variables,
          expectedSecretKeys: widget.node.secretKeys,
          accepted: accepted,
        ),
      );
      final saved = await accepted.future;
      _saving = false;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (saved) {
        dismissCurrentDialog(context);
        return;
      }
    }
    showAppSnackBar(context, context.l10n.collectionDraftConflict);
  }

  @override
  Widget build(BuildContext context) {
    final dialog = ResponsiveDialogScaffold(
      title: DialogHeading(
        Icons.data_object,
        context.l10n.variablesTitle(widget.node.name),
      ),
      content: SizedBox(
        key: _content,
        width: context.appLayout.settingsDialogWidth,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: context.appLayout.settingsDialogHeight,
          ),
          child: KeyValueListEditor<_VariableRows>(
            shrinkWrap: true,
            items: _rows,
            fieldPrefix: 'collection_var',
            decode: (rows) => rows,
            encode: (rows) => rows.lastOrNull == ('', '')
                ? rows.sublist(0, rows.length - 1)
                : rows,
            equals: const ListEquality<(String, String)>().equals,
            secretKeys: _secretKeys,
            onVariableConflictChanged: (conflict) =>
                setState(() => _hasConflict = conflict),
            onVariablesChanged: (rows, secrets) => setState(() {
              _rows = rows;
              _secretKeys = secrets;
            }),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => dismissCurrentDialog(context),
          child: Text(context.l10n.cancel),
        ),
        TextButton(
          onPressed: _hasConflict ? null : _save,
          child: Text(context.l10n.save),
        ),
      ],
    );
    return DraftExitGuard(
      hasChanges: _hasChanges,
      child: DialogFeedbackSurface(respectPopScope: true, child: dialog),
    );
  }
}
