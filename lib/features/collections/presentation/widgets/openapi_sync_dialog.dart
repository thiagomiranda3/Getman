// File-only review of upstream changes to a linked OpenAPI collection.
// Recheck the source tree when the user confirms, after every asynchronous gap.
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/core/utils/openapi/import_selection.dart';
import 'package:getman/core/utils/openapi/operation_sync.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/l10n/l10n.dart';

Future<void> showOpenApiSync(BuildContext context) async {
  final bloc = context.read<CollectionsBloc>();
  final state = bloc.state;
  final links = state.library.operations;
  final roots = state.collections
      .where((r) => r.isFolder && collectLeafIds(r).any(links.containsKey))
      .toList();
  final s = context.l10n;
  if (roots.isEmpty) {
    showAppSnackBar(context, s.migrationNoSource);
    return;
  }
  final root = await showResponsiveDialog<CollectionNodeEntity>(
    context,
    builder: (dialog) => ResponsiveDialogScaffold(
      title: Text(s.migrationSync),
      content: SizedBox(
        width: dialog.appLayout.dialogWidth,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: roots.length,
          itemBuilder: (_, i) => ListTile(
            title: Text(roots[i].name),
            subtitle: Text(s.chooseFile),
            leading: const Icon(Icons.folder_outlined),
            onTap: () => Navigator.pop(dialog, roots[i]),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(s.cancel),
        ),
      ],
    ),
  );
  if (!context.mounted || root == null) return;
  try {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['yaml', 'yml', 'json'],
    );
    if (file == null) return;
    final content = await readPickedFile(file);
    if (content == null) throw const FormatException();
    final changes = await compute(planOperationSync, (
      root: root,
      baselines: links,
      spec: content,
    ));
    if (!context.mounted) return;
    if (changes.isEmpty) {
      showAppSnackBar(context, s.migrationNoDrift);
      return;
    }
    final ids = <String>{};
    final accepted = await showResponsiveDialog<bool>(
      context,
      builder: (dialog) => StatefulBuilder(
        builder: (_, refresh) => ResponsiveDialogScaffold(
          title: Text('${s.migrationSync} · ${root.name}'),
          content: SizedBox(
            width: dialog.appLayout.dialogWidth,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: changes.length,
              itemBuilder: (_, i) {
                final item = changes[i];
                final label = switch (item.kind) {
                  Drift.ambiguous => s.migrationAmbiguous,
                  Drift.removed => s.migrationRemoved,
                  Drift.added => s.migrationAdded,
                  Drift.changed => s.migrationChanged,
                };
                return CheckboxListTile(
                  value: ids.contains(item.id),
                  title: Text(item.route),
                  subtitle: Text(
                    [
                      label,
                      if (item.fields.isNotEmpty) item.fields.join(', '),
                      if (item.kept.isNotEmpty)
                        '${s.migrationConflict} · ${item.kept.join(", ")}',
                    ].join('\n'),
                  ),
                  onChanged: item.kind == Drift.ambiguous
                      ? null
                      : (selected) => refresh(() {
                          if (selected ?? false) {
                            ids.add(item.id);
                          } else {
                            ids.remove(item.id);
                          }
                        }),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(s.cancel),
            ),
            TextButton(
              onPressed: ids.isEmpty ? null : () => Navigator.pop(dialog, true),
              child: Text('${s.migrationSync} (${ids.length})'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || accepted != true) return;
    await ConfirmDialog.show(
      context,
      title: s.migrationSync,
      message: s.migrationApply,
      confirmLabel: s.migrationSync,
      destructive: false,
      onConfirm: () {
        if (!context.mounted) return;
        if (!identical(bloc.state.library.operations, links) ||
            !bloc.state.collections.any((r) => identical(r, root))) {
          showAppSnackBar(context, s.migrationStale);
          return;
        }
        final patch = applyOperationSync(
          root,
          changes.where((e) => ids.contains(e.id)),
        );
        bloc.add(
          ApplyOpenApiSync(root, patch.root, patch.updated, patch.detached),
        );
      },
    );
  } on Object catch (e) {
    if (context.mounted) showAppSnackBar(context, s.importFailed(e));
  }
}
