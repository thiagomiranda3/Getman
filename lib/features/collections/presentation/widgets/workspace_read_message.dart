// Keep recovery steps consistent at startup, after Git and on manual reload.
// Never forward the exception, which can contain a path or request content.
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/l10n/l10n.dart';

void showWorkspaceReadFailure(
  ScaffoldMessengerState? messenger,
  AppLocalizations strings,
  String summary,
  Object error,
) {
  if (messenger == null) {
    debugPrint(summary);
    return;
  }
  final check = error is FormatException
      ? strings.workspaceCheckData
      : strings.workspaceCheckAccess;
  final remedy = error is WorkspaceOverlap
      ? strings.workspaceOverlap
      : '$check ${strings.workspaceReadRetry}';
  showAppSnackBarVia(
    messenger,
    '$summary $remedy',
    duration: const Duration(seconds: 7),
  );
}
