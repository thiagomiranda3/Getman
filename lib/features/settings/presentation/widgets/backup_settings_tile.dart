// Encrypted backup controls. Keep file selection, confirmation and password
// fields in the UI. The repository validates and stages a cold-start restore.
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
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
  @override
  State<BackupSettingsTile> createState() => _BackupSettingsTileState();
}

class _BackupSettingsTileState extends State<BackupSettingsTile> {
  bool _busy = false;

  Future<void> _run(Future<void> Function(BackupRepository) task) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await task(context.read<BackupRepository>());
    } on Object {
      if (mounted) showAppSnackBar(context, context.l10n.backupError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _password({required bool create}) =>
      showResponsiveDialog<String>(
        context,
        builder: (_) => _PasswordDialog(create: create),
      );

  Future<void> _export(BackupRepository backups) async {
    final password = await _password(create: true);
    if (!mounted || password == null) return;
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
    if (!mounted) return;
    // A group change may have arrived while a different editor was saving.
    if (library != null && !identical(before, library.state.data)) {
      await library.flushPendingSaves();
      if (!mounted) return;
    }
    final bytes = await backups.export(settings.state.settings, password);
    if (!mounted) return;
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
    if (selected == null || !mounted) return;
    final file = await selected.readAsBytes();
    if (!mounted) return;
    final password = await _password(create: false);
    if (!mounted || password == null) return;
    var confirmed = false;
    await ConfirmDialog.show(
      context,
      title: context.l10n.importBackup,
      message: context.l10n.restoreWarning,
      confirmLabel: context.l10n.importBackup,
      onConfirm: () => confirmed = true,
    );
    if (!mounted || !confirmed) return;
    await backups.scheduleRestore(file, password);
    if (mounted) showAppSnackBar(context, context.l10n.restoreReady);
  }

  @override
  Widget build(BuildContext context) {
    final backups = context.read<BackupRepository?>();
    if (backups == null) return const SizedBox.shrink();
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
          Text(
            backups.restorePending ? strings.restoreReady : strings.backupHint,
            style: settingsDescriptionStyle(context),
          ),
          SizedBox(height: layout.controlSpacing),
          if (_busy) const LinearProgressIndicator(),
          Wrap(
            spacing: layout.controlSpacing,
            runSpacing: layout.tabSpacing,
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : () => unawaited(_run(_export)),
                icon: const Icon(Icons.download),
                label: Text(strings.exportBackup),
              ),
              if (backups.restorePending)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => unawaited(_run((repo) => repo.cancelRestore())),
                  child: Text(strings.cancelRestore),
                )
              else
                OutlinedButton.icon(
                  onPressed: _busy || (vault?.pending ?? false)
                      ? null
                      : () => unawaited(_run(_restore)),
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
                  onPressed: _busy || backups.restorePending
                      ? null
                      : () => unawaited(
                          _run((_) async {
                            final password = await showResponsiveDialog<String>(
                              context,
                              builder: (_) => _PasswordDialog(
                                create: true,
                                title: vault.enabled
                                    ? strings.vaultRotate
                                    : strings.vaultEnable,
                              ),
                            );
                            if (password != null && mounted) {
                              await vault.setPassword(password);
                            }
                          }),
                        ),
                ),
                if (inspector != null)
                  TextButton.icon(
                    icon: const Icon(Icons.storage),
                    label: Text(strings.storageInspect),
                    onPressed: _busy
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
