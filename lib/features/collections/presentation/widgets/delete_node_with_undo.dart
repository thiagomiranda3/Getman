// One deletion path for the tree, phone sheet and desktop commands. The
// workspace is captured before confirmation. The bloc captures the actual
// removed item in event order, before persistence. Trash stays independent
// of the temporary Undo action.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/l10n/l10n.dart';

/// Single requests delete instantly. Folders confirm before dispatch.
/// The phone action sheet closes on dispatch, independently of the receipt.
void deleteNodeWithUndo(
  BuildContext context,
  CollectionNodeEntity node, {
  VoidCallback? onDeleted,
}) {
  final deletion = _Deletion(context);
  void remove() {
    if (deletion.bloc.isClosed) return;
    final result = Completer<RestoreNodeSubtree?>();
    deletion.bloc.add(
      DeleteNode(node.id, canApply: deletion.current, undo: result),
    );
    unawaited(deletion.offer(result.future, target: node));
    onDeleted?.call();
  }

  if (!node.isFolder) {
    remove();
    return;
  }
  unawaited(
    ConfirmDialog.show(
      context,
      title: context.l10n.deleteFolder,
      message: context.l10n.deleteContents(node.name),
      onConfirm: remove,
    ),
  );
}

void deleteExampleWithUndo(
  BuildContext context,
  String nodeId,
  String exampleId,
) {
  final deletion = _Deletion(context);
  if (deletion.bloc.isClosed) return;
  final result = Completer<RestoreExample?>();
  deletion.bloc.add(
    DeleteExample(nodeId, exampleId, canApply: deletion.current, undo: result),
  );
  unawaited(deletion.offer(result.future));
}

class _Deletion {
  new(BuildContext context)
    : bloc = context.read<CollectionsBloc>(),
      _settings = context.read<SettingsBloc?>(),
      _strings = context.l10n,
      _messenger = ScaffoldMessenger.of(context) {
    _opening = bloc.state.workspaceOpening;
    _path = _settings?.state.settings.workspacePath;
  }

  final CollectionsBloc bloc;
  final SettingsBloc? _settings;
  final AppLocalizations _strings;
  final ScaffoldMessengerState _messenger;
  late final Object _opening;
  late final String? _path;

  // Settings can publish a new path before the workspace listener has
  // delivered its change to CollectionsBloc. Check both in the handler.
  bool current() =>
      !bloc.isClosed &&
      identical(bloc.state.workspaceOpening, _opening) &&
      _settings?.state.settings.workspacePath == _path;

  Future<void> offer(
    Future<CollectionsEvent?> result, {
    CollectionNodeEntity? target,
  }) async {
    final order = reserveAppUndo(_messenger);
    final event = await result;
    if (bloc.isClosed || !_messenger.mounted) return;
    if (event == null) {
      final gone =
          target != null &&
          CollectionsTreeHelper.findNode(bloc.state.collections, target.id) ==
              null;
      showAppSnackBarVia(
        _messenger,
        gone
            ? _strings.noLongerExists(target.name)
            : _strings.collectionDeleteChanged,
      );
      return;
    }
    if (!current()) return;
    final name = switch (event) {
      RestoreNodeSubtree(:final node) => node.name,
      RestoreExample(:final example) => example.name,
      _ => throw StateError('Unexpected collection deletion receipt'),
    };
    showAppSnackBarVia(
      _messenger,
      _strings.deletedNamed(name),
      actionOwner: _opening,
      undoOrder: order,
      actionLabel: _strings.undo,
      duration: const Duration(seconds: 5),
      onAction: () {
        if (current()) bloc.add(event);
      },
    );
  }
}
