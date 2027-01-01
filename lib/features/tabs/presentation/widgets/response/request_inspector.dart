// Inspect the captured HTTP hops without rebuilding or replaying a request.
import 'package:getman/core/network/request_inspection.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/developer_toolbox/presentation/contextual_toolbox.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/l10n/l10n.dart';

Future<void> showRequestInspector(
  BuildContext context,
  HttpRequestTabEntity tab,
) async {
  final trace = tab.inspection;
  if (trace == null || trace.hops.isEmpty || tab.viewedHistoryEntryId != null) {
    return;
  }
  var selected = trace.hops.length - 1;
  var reveal = false;
  await showResponsiveDialog<void>(
    context,
    handleEscape: true,
    builder: (_) => StatefulBuilder(
      builder: (context, setState) {
        final layout = context.appLayout;
        final s = context.l10n;
        String status(int code) => code == 0 ? s.noHttp : '$code';
        final hop = trace.display(
          selected,
          tab.scriptSecretValues,
          reveal: reveal,
        );
        final code = TextStyle(
          fontFamily: context.appTypography.codeFontFamily,
          fontSize: layout.fontSizeCode,
        );
        final gap = SizedBox(height: layout.sectionSpacing);
        return ResponsiveDialogScaffold(
          title: DialogHeading(Icons.manage_search, s.inspectorTitle),
          content: SizedBox(
            width: layout.settingsDialogWidth,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.inspectorHint,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.maskInspector),
                    value: !reveal,
                    onChanged: (mask) => setState(() => reveal = !mask),
                  ),
                  Wrap(
                    spacing: layout.tabSpacing,
                    runSpacing: layout.tabSpacing,
                    children: [
                      for (var i = 0; i < trace.hops.length; i++)
                        ChoiceChip(
                          label: Text(
                            '${i + 1} · ${trace.hops[i].method} '
                            '${status(trace.hops[i].status)}',
                          ),
                          selected: i == selected,
                          onSelected: (_) => setState(() => selected = i),
                        ),
                    ],
                  ),
                  gap,
                  SelectableText(
                    '${hop.method} ${hop.url}',
                    contextMenuBuilder: toolboxTextMenu,
                    style: code,
                  ),
                  gap,
                  Text(
                    s.headers,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  SizedBox(height: layout.tabSpacing),
                  SelectableText(
                    hop.headers.entries
                        .map((e) => '${e.key}: ${e.value}')
                        .join('\n'),
                    contextMenuBuilder: toolboxTextMenu,
                    style: code,
                  ),
                  if (hop.body.isNotEmpty) ...[
                    gap,
                    Text(s.body, style: Theme.of(context).textTheme.labelLarge),
                    SizedBox(height: layout.tabSpacing),
                    if (hop.previewOnly) Text(s.summaryOnly),
                    SelectableText(
                      hop.body,
                      contextMenuBuilder: toolboxTextMenu,
                      style: code,
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            if (!hop.previewOnly)
              CopyFeedback(
                source: hop,
                builder: (copy, status) => TextButton.icon(
                  onPressed: () =>
                      copy(RequestInspection.curl(hop), s.codeCopied),
                  icon: Icon(
                    status ?? Icons.copy_outlined,
                    size: layout.smallIconSize,
                  ),
                  label: Text(s.copyInspected),
                ),
              ),
            TextButton(
              onPressed: () => dismissCurrentDialog(context),
              child: Text(s.close),
            ),
          ],
        );
      },
    ),
  );
}
