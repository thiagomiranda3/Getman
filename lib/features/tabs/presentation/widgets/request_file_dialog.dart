// Import selection is explicit. HAR credentials are opt-in. A new collection
// gets fresh node IDs and imports never send a request.
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/request_files.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:uuid/uuid.dart';

Future<void> importRequests(BuildContext context, {required bool har}) async {
  final s = context.l10n;
  try {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: har ? ['har', 'json'] : ['http', 'rest'],
      withData: true,
    );
    if (files == null) return;
    final file = files.files.single;
    final text = await readPickedFile(file);
    if (text == null) throw const FormatException();
    final result = await compute(readRequests, (
      har: har,
      text: text,
      sensitive: false,
    ));
    if (result.items.isEmpty) throw const FormatException();
    if (!context.mounted) return;
    final selected = Set<int>.of(Iterable.generate(result.items.length));
    var allow = false;
    final title = har ? s.workHar : s.workHttp;
    final confirmed = await showResponsiveDialog<bool>(
      context,
      builder: (dialog) => StatefulBuilder(
        builder: (ctx, update) => ResponsiveDialogScaffold(
          title: Text(title),
          content: SizedBox(
            width: ctx.appLayout.settingsDialogWidth,
            height: ctx.appLayout.settingsDialogHeight,
            child: Column(
              children: [
                Text(s.workImportHint),
                if (har)
                  CheckboxListTile(
                    title: Text(s.workSensitive),
                    value: allow,
                    onChanged: (v) => update(() => allow = v!),
                  ),
                Wrap(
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
                Expanded(
                  child: ListView.builder(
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
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: Text('${s.importAction} (${selected.length})'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final items = allow
        ? (await compute(readRequests, (
            har: har,
            text: text,
            sensitive: true,
          ))).items
        : result.items;
    if (!context.mounted) return;
    const uuid = Uuid();
    context.read<CollectionsBloc>().add(
      ImportCollections([
        CollectionNodeEntity(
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
        ),
      ]),
    );
    showAppSnackBar(context, s.importedCollection(file.name));
  } on Object {
    if (context.mounted) showAppSnackBar(context, s.workUnsupported);
  }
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
