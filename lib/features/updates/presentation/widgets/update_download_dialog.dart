// Blocking "DOWNLOADING UPDATE…" progress dialog for the Windows/Linux
// in-app update flow; deliberately non-dismissible — the user already
// confirmed Getman will close when the download finishes.

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/l10n/l10n.dart';

/// Modal progress dialog shown while the update installer
/// downloads. No actions and no dismissal ([PopScope] blocks Escape/back and
/// the barrier is non-dismissible): the update gate pops it on download
/// failure, and on success the app quits with it still up. Signed downloads
/// report assembled bytes. The compatibility flow has no progress stream.
class UpdateDownloadDialog extends StatelessWidget {
  const new({this.progress, super.key});

  final ValueListenable<double?>? progress;

  /// Shows the dialog; the returned future completes when the update gate
  /// pops it (download failure) — on success the app exits first.
  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const UpdateDownloadDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return PopScope(
      canPop: false,
      child: ResponsiveDialogScaffold(
        title: Text(context.l10n.downloading),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (progress case final value?)
              ValueListenableBuilder<double?>(
                valueListenable: value,
                builder: (_, fraction, _) =>
                    CircularProgressIndicator(value: fraction),
              )
            else
              const CircularProgressIndicator(),
            SizedBox(width: layout.tabSpacing),
            Flexible(
              child: Text(
                context.l10n.updateWillClose,
                style: TextStyle(fontSize: layout.fontSizeNormal),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
