// Encrypted backup controls. Keep file selection, confirmation and password
// fields in the UI. The repository validates and stages a cold-start restore.
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/ui/widgets/settings_section.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/settings/domain/repositories/backup_repository.dart';
import 'package:getman/features/settings/domain/repositories/storage_inspector.dart';
import 'package:getman/features/settings/domain/repositories/vault_repository.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/widgets/storage_inspector_dialog.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/l10n/l10n.dart';

class BackupSettingsTile extends StatefulWidget {
  const new({super.key});

  /// Only a user's attempt to revoke an approved restore changes exit policy.
  /// A queued restore on its own is a reason to restart the application.
  static bool cancellationUnconfirmed(BackupRepository? backups) {
    if (backups == null) return false;
    final status = _activity[backups]?.value;
    return status?.cancelling == true ||
        (status?.failure == _BackupTask.cancellation && backups.restorePending);
  }

  /// Observe the existing cancellation without retaining its Future. A
  /// timeout leaves the decision unresolved for the caller to review.
  static Future<void>? waitForCancellation(
    BackupRepository? backups,
    Duration timeout,
  ) {
    if (backups == null) return null;
    final activity = _activity[backups];
    if (activity == null || !activity.value.cancelling) return null;
    final done = Completer<void>();
    void changed() {
      if (!activity.value.cancelling && !done.isCompleted) done.complete();
    }

    activity.addListener(changed);
    return done.future
        .timeout(timeout, onTimeout: () {})
        .whenComplete(() => activity.removeListener(changed));
  }

  @override
  State<BackupSettingsTile> createState() => _BackupSettingsTileState();
}

// The repository outlives Workspace and the Settings route. Neither the
// operation nor any of its arguments are stored in this weak table.
final _activity = Expando<ValueNotifier<_BackupStatus>>();

enum _BackupTask { other, cancellation }

// Each transition has a fresh identity, so an old Cancel callback cannot
// target a later restore. Keep only presentation flags between visits.
class _BackupStatus {
  new({this.running, this.failure});

  final _BackupTask? running;
  final _BackupTask? failure;
  bool get busy => running != null;
  bool get cancelling => running == _BackupTask.cancellation;
}

class _BackupSettingsTileState extends State<BackupSettingsTile> {
  bool _current(BackupRepository backups) =>
      ModalRoute.of(context)?.isCurrent != false &&
      identical(context.read<BackupRepository?>(), backups);

  Future<String?> _password({required bool create}) =>
      showResponsiveDialog<String>(
        context,
        builder: (_) => _PasswordDialog(create: create),
      );

  Future<void> _export(BackupRepository backups) async {
    final password = await _password(create: true);
    if (!mounted || !_current(backups) || password == null) return;
    final settings = context.read<SettingsBloc>();
    final environments = context.read<EnvironmentsBloc>();
    final library = context.read<EditorLibraryCubit?>();
    final before = library?.state.data;
    await Future.wait([
      context.read<TabsBloc>().flushPendingSaves(),
      context.read<CollectionsBloc>().flushPendingSaves(),
      settings.flushPendingSaves(),
      environments.flushPendingSaves(),
      if (library != null) library.flushPendingSaves(),
    ]);
    if (!mounted || !_current(backups)) return;
    // A group change may have arrived while a different editor was saving.
    if (library != null && !identical(before, library.state.data)) {
      await library.flushPendingSaves();
      if (!mounted || !_current(backups)) return;
    }
    final bytes = await backups.export(settings.state.settings, password);
    if (!mounted || !_current(backups)) return;
    await saveBytesFileWithFeedback(
      context,
      bytes: bytes,
      fileName: 'getman-${DateTime.now().millisecondsSinceEpoch}.getman',
      dialogTitle: context.l10n.exportBackup,
      allowedExtensions: const ['getman'],
    );
  }

  Future<void> _restore(BackupRepository backups) async {
    final selected = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['getman'],
    );
    if (selected == null || !mounted || !_current(backups)) return;
    final file = await selected.readAsBytes();
    if (!mounted || !_current(backups)) return;
    final password = await _password(create: false);
    if (!mounted || !_current(backups) || password == null) return;
    var confirmed = false;
    await ConfirmDialog.show(
      context,
      title: context.l10n.importBackup,
      message: context.l10n.restoreWarning,
      confirmLabel: context.l10n.importBackup,
      onConfirm: () => confirmed = true,
    );
    if (!mounted || !_current(backups) || !confirmed) return;
    await backups.scheduleRestore(file, password);
  }

  @override
  Widget build(BuildContext context) {
    final backups = context.watch<BackupRepository?>();
    if (backups == null) return const SizedBox.shrink();
    final activity = _activity[backups] ??= ValueNotifier(_BackupStatus());
    return ListenableBuilder(
      listenable: activity,
      builder: (_, _) => _controls(backups, activity),
    );
  }

  Widget _controls(
    BackupRepository backups,
    ValueNotifier<_BackupStatus> activity,
  ) {
    final shown = activity.value;
    final pending = backups.restorePending;
    final cancelFailed = pending && shown.failure == _BackupTask.cancellation;

    VoidCallback? action(
      Future<void> Function(BackupRepository) task, {
      _BackupTask kind = _BackupTask.other,
    }) {
      if (shown.busy) return null;
      return () async {
        if (!mounted ||
            !_current(backups) ||
            !identical(shown, activity.value) ||
            pending != backups.restorePending) {
          return;
        }
        // Starting another action, such as export, never dismisses a
        // failed cancellation while the original restore is still queued.
        var failure = cancelFailed ? shown.failure : null;
        activity.value = _BackupStatus(running: kind, failure: failure);
        try {
          await task(backups);
          if (!backups.restorePending) {
            failure = null;
          } else if (kind == _BackupTask.cancellation) {
            failure = kind;
          }
        } on Object {
          failure ??= kind;
        }
        activity.value = _BackupStatus(failure: failure);
      };
    }

    final vault = context.read<VaultRepository?>();
    final inspector = context.read<StorageInspector?>();
    final strings = context.l10n;
    final layout = context.appLayout;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: layout.inputPadding,
        vertical: layout.tabSpacing,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsSectionHeading(
            Icons.inventory_2_outlined,
            strings.backupTitle,
          ),
          SizedBox(height: layout.tabSpacing),
          if (shown.cancelling || !cancelFailed)
            Semantics(
              liveRegion: pending || shown.cancelling,
              child: Text(
                shown.cancelling
                    ? strings.cancelRestoreWaiting(strings.importBackup)
                    : pending
                    ? strings.restoreReady
                    : strings.backupHint,
                style: settingsDescriptionStyle(context),
              ),
            ),
          if (!shown.cancelling && shown.failure != null)
            Semantics(
              liveRegion: true,
              child: Text(
                cancelFailed ? strings.cancelRestoreError : strings.backupError,
                style: settingsDescriptionStyle(context)
                    .copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ),
          SizedBox(height: layout.controlSpacing),
          if (shown.busy) const LinearProgressIndicator(),
          Wrap(
            spacing: layout.controlSpacing,
            runSpacing: layout.tabSpacing,
            children: [
              OutlinedButton.icon(
                onPressed: action(_export),
                icon: const Icon(Icons.download),
                label: Text(strings.exportBackup),
              ),
              if (pending)
                TextButton(
                  onPressed: action(
                    (repo) => repo.cancelRestore(),
                    kind: _BackupTask.cancellation,
                  ),
                  child: Text(strings.cancelRestore),
                )
              else
                OutlinedButton.icon(
                  onPressed: (vault?.pending ?? false)
                      ? null
                      : action(_restore),
                  icon: const Icon(Icons.restore),
                  label: Text(strings.importBackup),
                ),
            ],
          ),
          if (vault != null) ...[
            SizedBox(height: layout.tabSpacing),
            const Divider(),
            SizedBox(height: layout.tabSpacing),
            SettingsSectionHeading(Icons.lock_outline, strings.vaultTitle),
            SizedBox(height: layout.tabSpacing),
            Text(
              vault.pending
                  ? strings.vaultPending
                  : vault.enabled
                  ? strings.vaultReady
                  : strings.vaultHint,
              style: settingsDescriptionStyle(context),
            ),
            SizedBox(height: layout.controlSpacing),
            Wrap(
              spacing: layout.controlSpacing,
              runSpacing: layout.tabSpacing,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.key_outlined),
                  label: Text(
                    vault.enabled ? strings.vaultRotate : strings.vaultEnable,
                  ),
                  onPressed: pending
                      ? null
                      : action((_) async {
                          final password = await showResponsiveDialog<String>(
                            context,
                            builder: (_) => _PasswordDialog(
                              create: true,
                              title: vault.enabled
                                  ? strings.vaultRotate
                                  : strings.vaultEnable,
                            ),
                          );
                          if (password != null &&
                              mounted &&
                              _current(backups) &&
                              identical(
                                context.read<VaultRepository?>(),
                                vault,
                              )) {
                            await vault.setPassword(password);
                          }
                        }),
                ),
                if (inspector != null)
                  TextButton.icon(
                    icon: const Icon(Icons.storage),
                    label: Text(strings.storageInspect),
                    onPressed: shown.busy
                        ? null
                        : () => showResponsiveDialog<void>(
                            context,
                            builder: (_) => StorageInspectorDialog(
                              inspector: inspector,
                              vault: vault,
                            ),
                          ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const new({required this.create, this.title});
  final String? title;
  final bool create;
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  String _password = '';
  String _confirmation = '';
  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final title =
        widget.title ??
        (widget.create ? strings.exportBackup : strings.importBackup);
    final valid =
        _password.length >= 8 && (!widget.create || _password == _confirmation);
    return ResponsiveDialogScaffold(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: context.appLayout.inputPadding,
          children: [
            TextField(
              autofocus: true,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: InputDecoration(labelText: strings.backupPassword),
              onChanged: (s) => setState(() => _password = s),
            ),
            if (widget.create)
              TextField(
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: InputDecoration(labelText: strings.confirmPassword),
                onChanged: (s) => setState(() => _confirmation = s),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(strings.cancel),
        ),
        FilledButton(
          onPressed: valid ? () => Navigator.pop(context, _password) : null,
          child: Text(title),
        ),
      ],
    );
  }
}
