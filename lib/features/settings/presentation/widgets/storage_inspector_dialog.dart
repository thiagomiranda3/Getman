// Read-only aggregate view with a single, explicitly scoped history action.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/features/settings/domain/repositories/storage_inspector.dart';
import 'package:getman/features/settings/domain/repositories/vault_repository.dart';
import 'package:getman/l10n/l10n.dart';

class StorageInspectorDialog extends StatefulWidget {
  const new({required this.inspector, required this.vault, super.key});
  final StorageInspector inspector;
  final VaultRepository vault;

  @override
  State<StorageInspectorDialog> createState() => _StorageInspectorDialogState();
}

class _StorageInspectorDialogState extends State<StorageInspectorDialog> {
  late Future<List<StorageEntry>> _snapshot = widget.inspector.inspect();
  bool _busy = false;

  Future<void> _clear() async {
    final s = context.l10n;
    var confirmed = false;
    await ConfirmDialog.show(
      context,
      title: s.clearHistory,
      message: s.clearHistoryQuestion,
      confirmLabel: s.clear,
      onConfirm: () => confirmed = true,
    );
    if (!mounted || !confirmed) return;
    setState(() => _busy = true);
    try {
      await widget.inspector.clearHistory();
      if (mounted) showAppSnackBar(context, s.historyCleared);
    } on Object {
      if (mounted) showAppSnackBar(context, s.storageError);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _snapshot = widget.inspector.inspect();
        });
      }
    }
  }

  String _label(StorageCategory category, AppLocalizations s) =>
      switch (category) {
        StorageCategory.environments => s.environments,
        StorageCategory.collections => s.collections,
        StorageCategory.tabsMeta => s.storageMeta,
        StorageCategory.tabs => s.tabs,
        StorageCategory.panels => s.panels,
        StorageCategory.requestJournal => s.storageJournal,
        StorageCategory.history => s.history,
        StorageCategory.cookies => s.cookies,
        StorageCategory.bodyFieldDictionary => s.storageDictionary,
        StorageCategory.scriptTrust => s.storageTrust,
        StorageCategory.settings => s.settings,
        StorageCategory.pendingRestore => s.storagePending,
      };

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final vault = widget.vault;
    return FutureBuilder<List<StorageEntry>>(
      future: _snapshot,
      builder: (context, snapshot) {
        final entries = snapshot.data ?? const [];
        return ResponsiveDialogScaffold(
          title: Text(s.storageInspect),
          content: DialogList([
            Text(
              vault.pending
                  ? s.vaultPending
                  : vault.enabled
                  ? s.storageUnlocked
                  : s.storageOff,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(s.storageCounts),
            if (snapshot.hasError)
              Text(s.storageError)
            else if (snapshot.connectionState != ConnectionState.done)
              const LinearProgressIndicator(),
            for (final row in entries)
              ListTile(
                key: ValueKey(row.category),
                leading: Icon(
                  row.protected ? Icons.lock_outline : Icons.lock_open,
                  size: context.appLayout.iconSize,
                ),
                title: Text(_label(row.category, s)),
                subtitle: Text(
                  [
                    if (row.protected) s.storageEncrypted else s.storagePlain,
                    if (row.bytes != null) formatBytes(row.bytes!),
                  ].join(' · '),
                ),
                trailing: Text('${row.records}'),
              ),
            const Divider(),
            Text(s.storageExternal),
          ]),
          actions: [
            TextButton(
              onPressed:
                  _busy ||
                      !entries.any(
                        (row) =>
                            row.category == StorageCategory.history &&
                            row.records > 0,
                      )
                  ? null
                  : _clear,
              child: Text(s.clearHistory),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(s.close),
            ),
          ],
        );
      },
    );
  }
}
