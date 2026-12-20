// "Generate code" dialog (cURL/JS/Node/Python/Go/Java) for the active
// request; env/collection vars are resolved before rendering so the output
// snippet is runnable outside Getman.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/code_gen_service.dart';
import 'package:getman/core/utils/request_conversion.dart';
import 'package:getman/l10n/l10n.dart';

/// "Generate code" dialog: pick a target language and copy a request snippet.
/// The snippet contains RESOLVED values — the recipient has no access to the
/// user's environment, so [vars] (the same map the SEND button builds) is
/// substituted into URL / header values / auth / body, producing a runnable
/// snippet. Unknown variables are left verbatim.
class CodeExportDialog extends StatefulWidget {
  const new({
    required this.config,
    this.vars = const {},
    this.inheritedScripts = false,
    super.key,
  });
  final HttpRequestConfigEntity config;
  final bool inheritedScripts;

  /// Active environment (+ collection) variables, exactly as the SEND path
  /// constructs them. Substituted at generate time so the output is runnable.
  final Map<String, String> vars;

  static Future<void> show(
    BuildContext context,
    HttpRequestConfigEntity config, {
    Map<String, String> vars = const {},
    bool inheritedScripts = false,
  }) {
    return showResponsiveDialog(
      context,
      builder: (_) => CodeExportDialog(
        config: config,
        vars: vars,
        inheritedScripts: inheritedScripts,
      ),
    );
  }

  @override
  State<CodeExportDialog> createState() => _CodeExportDialogState();
}

class _CodeExportDialogState extends State<CodeExportDialog> {
  CodeGenTarget _target = CodeGenTarget.curl;

  late FutureOr<String> _snippet = _generate();

  FutureOr<String> _generate() => generateRequestSnippet(
    widget.config,
    _target,
    variables: widget.vars,
    inheritedScripts: widget.inheritedScripts,
  );

  @override
  void didUpdateWidget(CodeExportDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.inheritedScripts != widget.inheritedScripts ||
        !identical(oldWidget.config, widget.config) ||
        !identical(oldWidget.vars, widget.vars)) {
      _snippet = _generate();
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = _snippet;
    if (code is String) return _dialog(context, code);
    // Changing targets drops the previous snapshot and disables stale copies.
    return FutureBuilder<String>(
      key: ObjectKey(code),
      future: code,
      builder: (context, result) =>
          _dialog(context, result.data, error: result.error),
    );
  }

  Widget _dialog(BuildContext context, String? code, {Object? error}) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return ResponsiveDialogScaffold(
      title: DialogHeading(Icons.code, context.l10n.generateCode),
      content: SizedBox(
        width: context.isDialogFullscreen ? double.maxFinite : 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButton<CodeGenTarget>(
              key: const ValueKey('code_gen_target_dropdown'),
              value: _target,
              isExpanded: true,
              items: [
                for (final t in CodeGenTarget.values)
                  DropdownMenuItem(value: t, child: Text(t.label)),
              ],
              onChanged: (next) {
                if (next == null || next == _target) return;
                setState(() {
                  _target = next;
                  _snippet = _generate();
                });
              },
            ),
            SizedBox(height: layout.sectionSpacing),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: Container(
                width: double.infinity,
                padding: EdgeInsets.all(layout.pagePadding),
                decoration: BoxDecoration(
                  color: context.appPalette.codeBackground,
                  border: Border.all(
                    color: theme.dividerColor,
                    width: layout.borderThin,
                  ),
                  borderRadius: BorderRadius.circular(
                    context.appShape.panelRadius,
                  ),
                ),
                child: SingleChildScrollView(
                  child: error != null
                      ? Text(context.l10n.exportFailed(error.toString()))
                      : code == null
                      ? const Center(child: CircularProgressIndicator())
                      : SelectableText(
                          code,
                          key: const ValueKey('generated_code_text'),
                          style: TextStyle(
                            fontFamily: context.appTypography.codeFontFamily,
                            fontSize: layout.fontSizeCode,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: code == null
              ? null
              : () {
                  unawaited(Clipboard.setData(ClipboardData(text: code)));
                  showAppSnackBar(
                    context,
                    context.l10n.codeCopied,
                    backgroundColor: theme.colorScheme.secondary,
                  );
                },
          child: Text(
            context.l10n.copy,
            style: TextStyle(fontWeight: context.appTypography.titleWeight),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: Text(
            context.l10n.close,
            style: TextStyle(fontWeight: context.appTypography.titleWeight),
          ),
        ),
      ],
    );
  }
}
