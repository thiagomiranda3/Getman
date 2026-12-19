// Explicit file selection only. Keep raw values out of the widget tree,
// notifications and logs, including when decoding or parsing fails.
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/smart_paste.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/l10n/l10n.dart';

Future<String?> _pick() async {
  final file = await FilePicker.pickFile();
  if (file == null) return null;
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.readAsByteStream()) {
    if (bytes.length + chunk.length > 1024 * 1024) {
      throw const FormatException();
    }
    bytes.add(chunk);
  }
  return utf8.decode(bytes.takeBytes());
}

class EnvFileImportButton extends StatefulWidget {
  const new({
    required this.environment,
    required this.onImport,
    this.pick = _pick,
    super.key,
  });
  final EnvironmentEntity environment;
  final ValueChanged<Map<String, String>> onImport;
  final Future<String?> Function() pick;

  @override
  State<EnvFileImportButton> createState() => _EnvFileImportButtonState();
}

class _EnvFileImportButtonState extends State<EnvFileImportButton> {
  bool _busy = false;
  Future<void> _import() async {
    final env = widget.environment;
    final s = context.l10n;
    setState(() => _busy = true);
    try {
      final text = await widget.pick();
      if (text == null || !mounted) return;
      final input = SmartPaste.parseAssignments(
        const LineSplitter().convert(text),
      );
      if (input == null) throw const FormatException();
      final keys = input.values.keys.toList();
      final selected = keys
          .where(
            (key) =>
                !env.variables.containsKey(key) &&
                !env.restricted.containsKey(key),
          )
          .toSet();
      final accepted = await showResponsiveDialog<bool>(
        context,
        builder: (context) => StatefulBuilder(
          builder: (context, update) => ResponsiveDialogScaffold(
            title: Text(s.envFileImport),
            content: SizedBox(
              width: context.appLayout.settingsDialogWidth,
              height: context.appLayout.settingsDialogHeight,
              child: ListView.builder(
                itemCount: keys.length + 1,
                itemBuilder: (_, index) {
                  if (index == 0) return Text(s.envFileHint);
                  final key = keys[index - 1];
                  final blocked = env.restricted.containsKey(key);
                  return CheckboxListTile(
                    title: Text(key),
                    subtitle: Text(
                      [
                        s.secret,
                        if (blocked)
                          s.envFileBlocked
                        else if (env.variables.containsKey(key))
                          if (selected.contains(key))
                            s.envFileReplace
                          else
                            s.envFileKeep,
                        if (input.duplicates.contains(key)) s.envFileDuplicate,
                      ].join(' · '),
                    ),
                    value: selected.contains(key),
                    onChanged: blocked
                        ? null
                        : (value) => update(() {
                            if (value ?? false) {
                              selected.add(key);
                            } else {
                              selected.remove(key);
                            }
                          }),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(s.cancel),
              ),
              FilledButton(
                onPressed: selected.isEmpty
                    ? null
                    : () => Navigator.pop(context, true),
                child: Text(s.importAction),
              ),
            ],
          ),
        ),
      );
      if (accepted != true || !mounted) return;
      var confirmed = false;
      await ConfirmDialog.show(
        context,
        title: s.envFileImport,
        message: s.envFileConfirm,
        confirmLabel: s.importAction,
        destructive: false,
        onConfirm: () => confirmed = true,
      );
      if (!mounted || !confirmed) return;
      // A script or another editor could have changed the destination
      // during review. Never silently turn a new key into an overwrite.
      final current = widget.environment;
      if (env.id != current.id ||
          selected.any(
            (k) =>
                env.variables[k] != current.variables[k] ||
                current.restricted.containsKey(k),
          )) {
        showAppSnackBar(context, s.envFileChanged);
        return;
      }
      widget.onImport({for (final key in selected) key: input.values[key]!});
    } on Object {
      if (mounted) showAppSnackBar(context, s.envFileError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: _busy ? null : _import,
    icon: const Icon(Icons.file_open_outlined),
    label: Text(context.l10n.envFileImport),
  );
}
