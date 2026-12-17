// THE Postman-compatible JSON import/export plumbing: file pickers, snackbar
// feedback, and save/import helpers shared by the collections and
// environments features.
//
// Gotchas: slugFilename / saveJsonFileWithFeedback /
// importJsonFilesWithFeedback are the canonical entry points — don't
// reimplement picker/snackbar logic per feature. saveJsonFileWithFeedback
// (and the underlying saveTextFileWithFeedback) take an `allowedExtensions`
// param (default `['json']`); the response body's Save action passes
// `['json','txt']`. The picker writes the bytes on all platforms.

import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/l10n/l10n.dart';

/// Shared plumbing for the Postman-compatible JSON import/export flows
/// (collections and environments). Both features pick `.json` files, map them
/// through a parser, and report success/failures through a snackbar — keep
/// that behavior in one place.

/// Filesystem-safe lowercase slug for an export filename.
String slugFilename(String name) {
  final trimmed = name.trim().toLowerCase();
  final slug = trimmed
      .replaceAll(RegExp('[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  return slug.isEmpty ? 'untitled' : slug;
}

/// One-line user-facing summary of an import run, or null when there is
/// nothing to report (no files imported, no failures).
String? importSummaryMessage({
  required int importedCount,
  required List<String> failures,
  required String noun,
  AppLocalizations? localizations,
}) {
  final strings = localizations ?? english;
  if (failures.isNotEmpty) {
    return importedCount == 0
        ? strings.importFailed(failures.join('; '))
        : strings.importedWithFailures(
            importedCount,
            failures.join('; '),
            noun,
          );
  }
  if (importedCount > 0) return strings.imported(importedCount, noun);
  return null;
}

/// Read through the platform adapter, including browser blobs and content URIs.
Future<String?> readPickedFile(PlatformFile file) async {
  try {
    final bytes = await file.readAsBytes();
    return bytes.length <= 64 * 1024
        ? utf8.decode(bytes)
        : await compute(_decodeUtf8, bytes, debugLabel: 'import.decodeText');
    // A platform adapter can expose a selection without a byte reader.
    // ignore: avoid_catching_errors
  } on UnsupportedError {
    return null;
  }
}

Future<String?> _saveFile({
  required String dialogTitle,
  required String fileName,
  required List<String> allowedExtensions,
  required Uint8List bytes,
}) async {
  final uri = await FilePicker.saveFile(
    dialogTitle: dialogTitle,
    fileName: fileName,
    bytes: bytes,
    darwinOptions: DarwinOptions(saveExtensions: allowedExtensions),
    windowsOptions: WindowsOptions(saveExtensions: allowedExtensions),
    linuxOptions: LinuxOptions(saveExtensions: allowedExtensions),
  );
  if (uri == null) return null;
  // A browser data URI may contain the entire export, including secrets.
  return uri.scheme == 'file' ? uri.toFilePath() : fileName;
}

/// Prompts for a destination and writes [content] there. Shows the outcome in a
/// snackbar. No-op when the user cancels the picker. Content-type agnostic.
Future<void> saveTextFileWithFeedback(
  BuildContext context, {
  required FutureOr<String> content,
  required String fileName,
  required String dialogTitle,
  List<String> allowedExtensions = const ['json'],
}) async {
  final strings = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final text = await content;
    final bytes = text.length <= 64 * 1024
        ? utf8.encode(text)
        : await compute(_encodeUtf8, text, debugLabel: 'export.encodeText');
    final path = await _saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName,
      allowedExtensions: allowedExtensions,
      bytes: bytes,
    );
    if (path == null) return;
    if (messenger != null) {
      showAppSnackBarVia(messenger, strings.exportedTo(path));
    }
  } on Object catch (e) {
    debugPrint(strings.exportFailed(e));
    if (messenger != null) {
      showAppSnackBarVia(messenger, strings.exportFailed(e));
    }
  }
}

/// Back-compat JSON wrapper around [saveTextFileWithFeedback].
Future<void> saveJsonFileWithFeedback(
  BuildContext context, {
  required FutureOr<String> jsonString,
  required String fileName,
  required String dialogTitle,
  List<String> allowedExtensions = const ['json'],
}) {
  return saveTextFileWithFeedback(
    context,
    content: jsonString,
    fileName: fileName,
    dialogTitle: dialogTitle,
    allowedExtensions: allowedExtensions,
  );
}

/// Prompts for a destination and writes raw [bytes] there, reporting via
/// snackbar. Mirrors saveTextFileWithFeedback but for binary content.
Future<void> saveBytesFileWithFeedback(
  BuildContext context, {
  required Uint8List bytes,
  required String fileName,
  required String dialogTitle,
  List<String> allowedExtensions = const ['bin'],
}) async {
  final strings = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final path = await _saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName,
      allowedExtensions: allowedExtensions,
      bytes: bytes,
    );
    if (path == null) return;
    if (messenger != null) {
      showAppSnackBarVia(messenger, strings.savedTo(path));
    }
  } on Object catch (e) {
    debugPrint(strings.saveFailed(e));
    if (messenger != null) {
      showAppSnackBarVia(messenger, strings.saveFailed(e));
    }
  }
}

/// Lets the user pick one or more `.json` files, runs each through [parse]
/// (a top-level/static callback, which may yield several entities per file),
/// parses large inputs in a worker on native platforms, reports failures in
/// a snackbar, and hands all successfully parsed entities to [onImported].
Future<void> importJsonFilesWithFeedback<T>(
  BuildContext context, {
  required List<T> Function(String content) parse,
  required void Function(List<T> imported) onImported,
  required String noun,
}) async {
  final strings = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final List<PlatformFile> result;
  try {
    result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
  } on Object catch (e) {
    debugPrint(strings.pickerFailed(e));
    if (messenger != null) {
      showAppSnackBarVia(messenger, strings.importFailed(e));
    }
    return;
  }
  if (result.isEmpty) return;

  final imported = <T>[];
  final failures = <String>[];
  for (final file in result) {
    try {
      final content = await readPickedFile(file);
      if (content == null) {
        failures.add(strings.unreadable(file.name));
        continue;
      }
      imported.addAll(
        content.length <= 64 * 1024
            ? parse(content)
            : await compute(parse, content, debugLabel: 'import.parseJson'),
      );
    } on Object catch (e) {
      failures.add('${file.name}: $e');
    }
  }

  if (imported.isNotEmpty) {
    onImported(imported);
  }
  final message = importSummaryMessage(
    localizations: strings,
    importedCount: imported.length,
    failures: failures,
    noun: noun,
  );
  if (message != null && messenger != null) {
    showAppSnackBarVia(messenger, message);
  }
}

// Top-level entry points keep widget contexts out of worker messages.
String _decodeUtf8(Uint8List bytes) => utf8.decode(bytes);
Uint8List _encodeUtf8(String text) => utf8.encode(text);
