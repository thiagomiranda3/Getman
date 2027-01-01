// Rename/delete popup menu for a single saved example (desktop + phone). Delete is instant with a 5s UNDO snackbar (A1) — no confirm.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/action_menu_item.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/features/collections/presentation/widgets/delete_node_with_undo.dart';
import 'package:getman/l10n/l10n.dart';

/// Rename/delete menu for a single saved example (works on desktop + phone).
class ExampleMenu extends StatelessWidget {
  const new({
    required this.nodeId,
    required this.exampleId,
    required this.exampleName,
    super.key,
  });
  final String nodeId;
  final String exampleId;
  final String exampleName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    return PopupMenuButton<VoidCallback>(
      icon: Icon(
        Icons.more_vert,
        size: layout.smallIconSize,
        color: theme.colorScheme.onSurface,
      ),
      color: theme.colorScheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(context.appShape.panelRadius),
        side: BorderSide(color: theme.dividerColor, width: layout.borderThick),
      ),
      onSelected: (apply) => apply(),
      itemBuilder: (context) {
        final origin = CollectionActionOrigin.capture(
          context,
          context.read<CollectionsBloc>(),
        );
        // The popup route outlives its row during an incoming workspace
        // snapshot. Return the action that belonged to this opening.
        void guarded(VoidCallback apply) {
          if (!context.mounted) return;
          if (!origin.current()) {
            showAppSnackBar(context, context.l10n.collectionActionChanged);
            return;
          }
          apply();
        }

        return [
          actionMenuItem<VoidCallback>(
            context,
            () => guarded(() => _rename(context, origin)),
            context.l10n.rename,
            Icons.edit_outlined,
          ),
          actionMenuItem<VoidCallback>(
            context,
            () => guarded(
              () => deleteExampleWithUndo(context, nodeId, exampleId),
            ),
            context.l10n.delete,
            Icons.delete_outline,
            destructive: true,
          ),
        ];
      },
    );
  }

  void _rename(BuildContext context, CollectionActionOrigin origin) {
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.l10n;
    unawaited(
      NamePromptDialog.show(
        context,
        title: context.l10n.renameExample,
        initialText: exampleName,
        beforeConfirm: (name) => origin.confirm(
          strings.collectionDraftConflict,
          (current, accepted) => RenameExample(
            nodeId,
            exampleId,
            name,
            canApply: current,
            accepted: accepted,
          ),
        ),
        onConfirm: (name) {
          showAppSnackBarVia(messenger, strings.renamed(name), routine: true);
        },
      ),
    );
  }
}
