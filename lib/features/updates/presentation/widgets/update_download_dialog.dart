// Blocking "DOWNLOADING UPDATE…" progress dialog for the Windows/Linux
// in-app update flow; deliberately non-dismissible — the user already
// confirmed Getman will close when the download finishes.

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/updates/domain/repositories/signed_update_session.dart';
import 'package:getman/l10n/l10n.dart';

/// Modal progress dialog shown while the update installer
/// downloads. No actions and no dismissal ([PopScope] blocks Escape/back and
/// the barrier is non-dismissible): the update gate pops it on download
/// failure, and on success the app quits with it still up. Signed downloads
/// report assembled bytes. The compatibility flow has no progress stream.
class UpdateDownloadDialog extends StatelessWidget {
  const new({this.progress, super.key});

  final ValueListenable<UpdateTransfer?>? progress;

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
    return PopScope(
      canPop: false,
      child: ResponsiveDialogScaffold(
        title: Text(context.l10n.downloading),
        content: progress == null
            ? _body(context, null)
            : ValueListenableBuilder<UpdateTransfer?>(
                valueListenable: progress!,
                builder: (context, sample, _) => _body(context, sample),
              ),
      ),
    );
  }

  String _size(int bytes) => bytes >= 1024 * 1024
      ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB'
      : bytes >= 1024
      ? '${(bytes / 1024).toStringAsFixed(1)} KiB'
      : '$bytes B';

  Widget _body(BuildContext context, UpdateTransfer? sample) {
    final layout = context.appLayout;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircularProgressIndicator(value: sample?.fraction),
        SizedBox(width: layout.tabSpacing),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (sample != null) ...[
                Text(
                  '${(sample.fraction * 100).floor()}% · '
                  '${_size(sample.assembled)} / ${_size(sample.total)}',
                ),
                if (sample.bytesPerSecond > 0)
                  Text('${_size(sample.bytesPerSecond)}/s'),
                if (sample.secondsLeft case final seconds?)
                  Text(context.l10n.updateEta(seconds)),
                if (sample.saved > 0)
                  Text(context.l10n.updateSaved(_size(sample.saved))),
                SizedBox(height: layout.tabSpacing),
              ],
              Text(
                context.l10n.updateWillClose,
                style: TextStyle(fontSize: layout.fontSizeNormal),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
