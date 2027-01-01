// Import selection is explicit. HAR credentials are opt-in. A new collection
// gets fresh node IDs and imports never send a request.
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/features/collections/presentation/widgets/collection_import.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/request_files.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:uuid/uuid.dart';

Future<void> importRequests(BuildContext context, {required bool har}) async {
  final s = context.l10n;
  final attempt = FileImportAttempt(context);
  final origin = CollectionActionOrigin.of(context);
  bool current() => attempt.current && origin.current();
  final CollectionNodeEntity root;
  final int skipped;
  try {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: har ? ['har', 'json'] : ['http', 'rest'],
    );
    if (file == null || !context.mounted || !current()) return;
    final text = await readPickedFile(file);
    if (!context.mounted || !current()) return;
    if (text == null) throw const FormatException();
    final result = await compute(readRequests, (
      har: har,
      text: text,
      sensitive: false,
    ));
    if (result.items.isEmpty) throw const FormatException();
    if (!context.mounted || !current()) return;
    final selection = await showImportSelection(context, result, har: har);
    if (selection == null || !context.mounted || !attempt.current) return;
    if (!origin.current()) {
      showAppSnackBar(context, s.importRejected);
      return;
    }
    final (:selected, :allow) = selection;
    final items = allow
        ? (await compute(readRequests, (
            har: har,
            text: text,
            sensitive: true,
          ))).items
        : result.items;
    if (!context.mounted || !attempt.current) return;
    const uuid = Uuid();
    skipped = result.skipped;
    root = CollectionNodeEntity(
      id: uuid.v4(),
      name: file.name,
      children: [
        for (final (i, item) in items.indexed)
          if (selected.contains(i))
            CollectionNodeEntity(
              id: uuid.v4(),
              name: item.name,
              isFolder: false,
              config: item.config,
            ),
      ],
    );
  } on Object {
    if (context.mounted && current()) {
      showAppSnackBar(context, s.workUnsupported);
    }
    return;
  }
  await importCollectionsWithFeedback(
    context,
    [root],
    origin: origin,
    warning: skipped == 0 ? null : '${s.workSkipped} · $skipped',
  );
}

Future<void> exportHttp(BuildContext context, HttpRequestTabEntity tab) async {
  final s = context.l10n;
  await ConfirmDialog.show(
    context,
    title: s.workExport,
    message: s.workExportHint,
    destructive: false,
    confirmLabel: s.workExport,
    onConfirm: () {
      try {
        final text = writeHttp([
          (name: tab.collectionName ?? s.newRequest, config: tab.config),
        ]);
        unawaited(
          saveTextFileWithFeedback(
            context,
            content: text,
            fileName: 'request.http',
            dialogTitle: s.workExport,
            allowedExtensions: ['http', 'rest'],
          ),
        );
      } on FormatException {
        showAppSnackBar(context, s.workUnsupported);
      }
    },
  );
}

/// Preview the parsed file before allowing any changes to the workspace.
Future<({Set<int> selected, bool allow})?> showImportSelection(
  BuildContext context,
  ImportedRequests result, {
  required bool har,
}) {
  final s = context.l10n;
  final selected = Set<int>.of(Iterable.generate(result.items.length));
  var allow = false;
  final title = har ? s.workHar : s.workHttp;
  return showResponsiveDialog<({Set<int> selected, bool allow})>(
    context,
    builder: (dialog) => StatefulBuilder(
      builder: (ctx, update) => ResponsiveDialogScaffold(
        title: DialogHeading(
          har ? Icons.archive_outlined : Icons.file_open_outlined,
          title,
        ),
        content: SizedBox(
          width: ctx.appLayout.settingsDialogWidth,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: ctx.appLayout.settingsDialogHeight,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: ctx.appLayout.tabSpacing,
              children: [
                Text(s.workImportHint),
                if (har)
                  CheckboxListTile(
                    title: Text(s.workSensitive),
                    value: allow,
                    onChanged: (v) => update(() => allow = v!),
                  ),
                Wrap(
                  spacing: ctx.appLayout.controlSpacing,
                  runSpacing: ctx.appLayout.tabSpacing,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      onPressed: () => update(() {
                        if (selected.length == result.items.length) {
                          selected.clear();
                        } else {
                          selected.addAll(
                            Iterable.generate(result.items.length),
                          );
                        }
                      }),
                      child: Text(
                        selected.length == result.items.length
                            ? s.deselectAll
                            : s.selectAll,
                      ),
                    ),
                    Text('${s.workSkipped} · ${result.skipped}'),
                  ],
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: result.items.length,
                    itemBuilder: (ctx, i) {
                      final r = result.items[i];
                      return CheckboxListTile(
                        value: selected.contains(i),
                        title: Text(
                          r.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(r.config.method),
                        onChanged: (v) => update(() {
                          if (v!) {
                            selected.add(i);
                          } else {
                            selected.remove(i);
                          }
                        }),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => dismissCurrentDialog(ctx),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: selected.isEmpty
                ? null
                : () {
                    if (selected.isEmpty) return;
                    dismissCurrentDialog(ctx, (
                      selected: Set<int>.unmodifiable(selected),
                      allow: allow,
                    ));
                  },
            child: Text('${s.importAction} (${selected.length})'),
          ),
        ],
      ),
    ),
  );
}
