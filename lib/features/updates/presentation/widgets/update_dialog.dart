// Update-available dialog (SKIP THIS VERSION / LATER / UPDATE NOW). UPDATE
// NOW branches on UpdateController.installsInApp: Windows/Linux confirm
// "close and update" then download in-app; macOS hands off to the browser.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:provider/provider.dart';

/// Themed dialog shown when an update is available. Shows the version line,
/// optional changelog, a note about how the download works, and three actions:
/// SKIP THIS VERSION, LATER, and UPDATE NOW. When
/// [UpdateController.installsInApp] is true (Windows/Linux) UPDATE NOW first
/// confirms via [ConfirmDialog] that Getman may close, then starts the in-app
/// download (see `update_gate_io.dart`); otherwise it opens the release
/// download in the user's browser, then saves tabs and quits after a successful
/// handoff. A failed browser launch keeps Getman open.
///
/// Normally opened via [UpdateDialog.show], which injects [UpdateController]
/// via [ChangeNotifierProvider] and [SettingsBloc] via [BlocProvider]. The
/// widget tolerates a missing [UpdateController] in the tree (render-only
/// tests): controller callbacks become no-ops.
class UpdateDialog extends StatelessWidget {
  const UpdateDialog({
    required this.latestVersion,
    required this.currentVersion,
    required this.changelog,
    super.key,
  });

  final String latestVersion;
  final String currentVersion;
  final String? changelog;

  /// Opens the dialog, injecting [controller] + [settingsBloc] into the tree.
  static Future<void> show(
    BuildContext context, {
    required String latestVersion,
    required String currentVersion,
    required String? changelog,
    required UpdateController controller,
    required SettingsBloc settingsBloc,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => ChangeNotifierProvider<UpdateController>.value(
        value: controller,
        child: BlocProvider.value(
          value: settingsBloc,
          child: UpdateDialog(
            latestVersion: latestVersion,
            currentVersion: currentVersion,
            changelog: changelog,
          ),
        ),
      ),
    );
  }

  /// Returns the [UpdateController] from the widget tree, or `null` if not
  /// present (e.g. in render-only tests).
  UpdateController? _controller(BuildContext context) {
    try {
      return context.read<UpdateController>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final controller = _controller(context);
    final installsInApp = controller?.installsInApp ?? false;

    return ResponsiveDialogScaffold(
      title: Text(context.l10n.updateAvailable),
      content: _DialogBody(
        latestVersion: latestVersion,
        currentVersion: currentVersion,
        changelog: changelog,
        layout: layout,
        installsInApp: installsInApp,
      ),
      actions: [
        TextButton(
          key: const ValueKey('update_skip_button'),
          onPressed: () {
            context.read<SettingsBloc>().add(
              SetSkippedUpdateVersion(latestVersion),
            );
            Navigator.pop(context);
          },
          child: Text(context.l10n.skipVersion),
        ),
        TextButton(
          key: const ValueKey('update_later_button'),
          onPressed: () {
            controller?.dismiss?.call();
            Navigator.pop(context);
          },
          child: Text(context.l10n.later),
        ),
        TextButton(
          key: const ValueKey('update_now_button'),
          onPressed: () {
            if (installsInApp) {
              unawaited(
                ConfirmDialog.show(
                  context,
                  title: context.l10n.closeUpdate,
                  message: context.l10n.updateConfirm,
                  confirmLabel: context.l10n.downloadClose,
                  destructive: false,
                  // ConfirmDialog pops itself before onConfirm, so `context`
                  // (the still-mounted update dialog) is safe to pop here.
                  onConfirm: () {
                    Navigator.pop(context);
                    unawaited(controller?.startUpdate?.call());
                  },
                ),
              );
            } else {
              unawaited(controller?.startUpdate?.call());
              Navigator.pop(context);
            }
          },
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.primary,
          ),
          child: Text(context.l10n.updateNow),
        ),
      ],
    );
  }
}

/// Stateless body content for [UpdateDialog].
class _DialogBody extends StatelessWidget {
  const _DialogBody({
    required this.latestVersion,
    required this.currentVersion,
    required this.changelog,
    required this.layout,
    required this.installsInApp,
  });

  final String latestVersion;
  final String currentVersion;
  final String? changelog;
  final AppLayout layout;
  final bool installsInApp;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.versionAvailable(currentVersion, latestVersion),
          style: TextStyle(fontSize: layout.fontSizeNormal),
        ),
        SizedBox(height: layout.tabSpacing),
        if (changelog != null && changelog!.trim().isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: SingleChildScrollView(
              child: Text(
                changelog!,
                style: TextStyle(fontSize: layout.fontSizeSmall),
              ),
            ),
          ),
        SizedBox(height: layout.tabSpacing),
        Text(
          installsInApp
              ? context.l10n.updateNative
              : context.l10n.updateBrowser,
          style: TextStyle(fontSize: layout.fontSizeSmall),
        ),
      ],
    );
  }
}
