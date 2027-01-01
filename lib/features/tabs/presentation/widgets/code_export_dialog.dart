// "Generate code" dialog (cURL/JS/Node/Python/Go/Java) for the active
// request; env/collection vars are resolved before rendering so the output
// snippet is runnable outside Getman.
import 'dart:async';

import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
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
      handleEscape: true,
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

  late FutureOr<String?> _snippet = _generate();

  // A rejected conversion can contain values from the original request. Keep
  // the same private failure message for inline and worker conversions, even
  // if the user switches targets before a worker finishes.
  FutureOr<String?> _generate() {
    try {
      final snippet = generateRequestSnippet(
        widget.config,
        _target,
        variables: widget.vars,
        inheritedScripts: widget.inheritedScripts,
      );
      if (snippet is String) return snippet;
      return snippet.then<String?>(
        (value) => value,
        onError: (Object _) => null,
      );
    } on Object {
      return null;
    }
  }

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
    if (code is String?) return _dialog(context, code);
    // Changing targets drops the previous snapshot and disables stale copies.
    return FutureBuilder<String?>(
      key: ObjectKey(code),
      future: code,
      builder: (context, result) => _dialog(
        context,
        result.data,
        pending: result.connectionState != ConnectionState.done,
      ),
    );
  }

  Widget _dialog(BuildContext context, String? code, {bool pending = false}) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return ResponsiveDialogScaffold(
      title: DialogHeading(Icons.code, context.l10n.generateCode),
      content: SizedBox(
        width: context.isDialogFullscreen
            ? double.infinity
            : layout.settingsDialogWidth,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: layout.settingsDialogHeight),
          // A single scroll area leaves the actions in view even when the
          // target label wraps or the notice fills a short viewport.
          child: SingleChildScrollView(
            primary: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButton<CodeGenTarget>(
                  key: const ValueKey('code_gen_target_dropdown'),
                  value: _target,
                  isExpanded: true,
                  itemHeight: null,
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
                if (code != null) ...[
                  SizedBox(height: layout.controlSpacing),
                  Text(
                    context.l10n.codeCopyNotice,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                SizedBox(height: layout.sectionSpacing),
                Container(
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
                  child: pending
                      ? const Center(child: CircularProgressIndicator())
                      : code == null
                      ? Text(context.l10n.codeGenerationFailed)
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
              ],
            ),
          ),
        ),
      ),
      actions: [
        CopyFeedback(
          source: code,
          builder: (copy, status) => TextButton.icon(
            onPressed: code == null
                ? null
                : () => copy(code, context.l10n.codeCopied),
            icon: Icon(
              status ?? Icons.copy_outlined,
              size: layout.smallIconSize,
            ),
            label: Text(
              context.l10n.copy,
              style: TextStyle(fontWeight: context.appTypography.titleWeight),
            ),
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
