// Shared root and nested folder prompts. Validate the workspace again at
// dispatch and reject a missing parent before the tree is changed.
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/l10n/l10n.dart';

Future<void> showNewFolderDialog(
  BuildContext context,
  CollectionsBloc bloc, {
  String? parentId,
  String? confirmLabel,
  bool notify = false,
}) {
  final strings = context.l10n;
  final origin = CollectionActionOrigin.capture(context, bloc);
  final messenger = notify ? ScaffoldMessenger.of(context) : null;
  return NamePromptDialog.show(
    context,
    title: parentId == null ? strings.newFolder : strings.addSubfolder,
    hintText: parentId == null ? strings.folderName : null,
    confirmLabel: parentId == null ? confirmLabel : strings.add,
    beforeConfirm: (name) => origin.confirm(
      strings.collectionDraftConflict,
      (current, accepted) => AddFolder(
        name,
        parentId: parentId,
        canApply: current,
        accepted: accepted,
      ),
    ),
    onConfirm: (name) {
      if (messenger != null) {
        showAppSnackBarVia(
          messenger,
          strings.folderCreated(name),
          routine: true,
        );
      }
    },
  );
}
