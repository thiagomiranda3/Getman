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
    this.enabled = true,
    super.key,
  });
  final EnvironmentEntity environment;
  final bool enabled;
  final ValueChanged<Map<String, String>> onImport;
  final Future<String?> Function() pick;

  @override
  State<EnvFileImportButton> createState() => _EnvFileImportButtonState();
}

enum _ImportStep { picking, reviewing, interrupted }

class _EnvFileImportButtonState extends State<EnvFileImportButton> {
  _ImportStep? _step;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A picker belongs to one uninterrupted visit. The subsequent review
    // and confirmation intentionally cover the editor with their own routes.
    if (_step == _ImportStep.picking &&
        ModalRoute.isCurrentOf(context) != true) {
      _step = _ImportStep.interrupted;
    }
  }

  @override
  void didUpdateWidget(EnvFileImportButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_step != null &&
        (!widget.enabled ||
            oldWidget.environment.id != widget.environment.id)) {
      _step = _ImportStep.interrupted;
    }
  }

  Future<void> _import() async {
    if (!mounted || _step != null || !widget.enabled) return;
    final owner = ModalRoute.of(context);
    if (owner == null || !owner.isCurrent) return;
    bool active() => owner.isCurrent && _step != _ImportStep.interrupted;
    final s = context.l10n;
    setState(() => _step = _ImportStep.picking);
    try {
      final text = await widget.pick();
      if (text == null) return;
      // At each handoff, let queued parent edits reach this button first.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !active()) return;
      final env = widget.environment;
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
      _step = _ImportStep.reviewing;
      final accepted = await showResponsiveDialog<Set<String>>(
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
                onPressed: () => dismissCurrentDialog(context),
                child: Text(s.cancel),
              ),
              FilledButton(
                onPressed: selected.isEmpty
                    ? null
                    : () => dismissCurrentDialog(
                        context,
                        Set<String>.unmodifiable(selected),
                      ),
                child: Text(s.importAction),
              ),
            ],
          ),
        ),
      );
      if (accepted == null || accepted.isEmpty) return;

      bool canApply() {
        if (!active()) return false;
        final current = widget.environment;
        // Recheck just the chosen names. Unrelated captures are safe, but
        // a new value, mask or restriction needs another review.
        if (accepted.any(
          (key) =>
              env.variables[key] != current.variables[key] ||
              env.secretKeys.contains(key) !=
                  current.secretKeys.contains(key) ||
              current.restricted.containsKey(key),
        )) {
          showAppSnackBar(context, s.envFileChanged);
          return false;
        }
        return true;
      }

      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !canApply()) return;
      var confirmed = false;
      await ConfirmDialog.show(
        context,
        title: s.envFileImport,
        message: s.envFileConfirm,
        confirmLabel: s.importAction,
        destructive: false,
        onConfirm: () => confirmed = true,
      );
      if (!confirmed) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !canApply()) return;
      widget.onImport({for (final key in accepted) key: input.values[key]!});
    } on Object {
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && active()) showAppSnackBar(context, s.envFileError);
    } finally {
      if (mounted) setState(() => _step = null);
    }
  }

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: _step != null || !widget.enabled ? null : _import,
    icon: const Icon(Icons.file_open_outlined),
    label: Text(context.l10n.envFileImport),
  );
}
