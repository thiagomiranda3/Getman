// Migration review for individual files. Until confirmation
// the candidate tree exists only in memory and no events are dispatched.
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/core/utils/openapi/import_selection.dart';
import 'package:getman/core/utils/postman/bruno_directory.dart'
    if (dart.library.io) 'package:getman/core/utils/postman/bruno_directory_io.dart';
import 'package:getman/core/utils/postman/migration_preview.dart';
import 'package:getman/core/utils/workspace/workspace_picker.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/features/collections/presentation/widgets/collection_import.dart';
import 'package:getman/l10n/l10n.dart';

MigrationPreview _readDirectory(String path) =>
    previewBruno(readBrunoDirectory(path));

MigrationPreview _readPostmanV3(String path) =>
    previewPostmanV3(readPostmanDirectory(path));

Future<void> showMigration(BuildContext context, String client) async {
  final strings = context.l10n;
  final attempt = FileImportAttempt(context);
  final origin = CollectionActionOrigin.of(context);
  bool current() => attempt.current && origin.current();
  try {
    final MigrationPreview result;
    final directory = client == 'bruno' || client == 'postman3';
    if (directory) {
      final folder = await pickWorkspaceDirectory();
      if (folder == null || !context.mounted || !current()) return;
      result = await compute(
        client == 'bruno' ? _readDirectory : _readPostmanV3,
        folder.path,
      );
    } else {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: client == 'insomnia' ? ['yaml', 'yml'] : ['json'],
      );
      if (file == null || !context.mounted || !current()) return;
      final content = await readPickedFile(file);
      if (!context.mounted || !current()) return;
      if (content == null) throw const FormatException();
      result = await compute(
        client == 'insomnia' ? previewInsomnia : previewPostman,
        content,
      );
    }
    if (!context.mounted || !current()) return;
    await showMigrationPreview(context, result, directory: directory);
  } on Object {
    if (context.mounted && current()) {
      showAppSnackBar(context, strings.migrationBad);
    }
  }
}

Future<void> showMigrationPreview(
  BuildContext context,
  MigrationPreview result, {
  required bool directory,
}) async {
  final strings = context.l10n;
  final origin = CollectionActionOrigin.of(context);
  final count = collectLeafIds(result.root).length;
  final message = [
    '${result.root.name} · $count ${strings.migrationRequests}',
    ...result.environments.map((e) => '• ${e.name}'),
    strings.migrationHint,
    if (result.skipped.isNotEmpty) ...[
      '${strings.migrationSkipped} (${result.skipped.length})',
      ...result.skipped,
    ],
  ].join('\n\n');
  if (count == 0) {
    await ConfirmDialog.show(
      context,
      title: strings.migrationBad,
      message: message,
      destructive: false,
      onConfirm: () {},
      confirmLabel: strings.close,
    );
    return;
  }
  await ConfirmDialog.show(
    context,
    title: strings.importAction,
    message: message,
    destructive: false,
    confirmLabel: strings.importAction,
    onConfirm: () => unawaited(
      importCollectionsWithFeedback(
        context,
        [result.root],
        origin: origin,
        sourceOrder: directory ? sourceOrderFor(result.root) : const {},
        environments: result.environments,
        warning: result.skipped.isEmpty
            ? null
            : '${strings.migrationSkipped} (${result.skipped.length})',
      ),
    ),
  );
}
