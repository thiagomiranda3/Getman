// Readable script API reference: bounded desktop width, scrollable sections,
// and shared responsive dialog chrome for small windows and every theme.
import 'package:flutter/material.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/l10n/l10n.dart';

class ScriptHelpDialog extends StatelessWidget {
  const ScriptHelpDialog({super.key});

  static Future<void> show(BuildContext context) => showResponsiveDialog<void>(
    context,
    builder: (_) => const ScriptHelpDialog(),
  );

  List<(String, String)> _sections(BuildContext context) => [
    (
      context.l10n.whenScripts,
      context.l10n.scriptsIntro,
    ),
    (
      context.l10n.variables,
      context.l10n.scriptsVariables,
    ),
    (
      context.l10n.requestResponse,
      context.l10n.scriptsHttp,
    ),
    (
      context.l10n.jwtTests,
      context.l10n.scriptsJwt,
    ),
    (
      context.l10n.stageLimits,
      context.l10n.scriptLimits,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return ResponsiveDialogScaffold(
      title: Text(context.l10n.scriptHelp),
      content: SizedBox(
        width: layout.settingsDialogWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (title, body) in _sections(context))
                Padding(
                  padding: EdgeInsets.only(bottom: layout.pagePadding),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: context.appTypography.titleWeight,
                        ),
                      ),
                      SizedBox(height: layout.tabSpacing),
                      SelectableText(body),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.close),
        ),
      ],
    );
  }
}
