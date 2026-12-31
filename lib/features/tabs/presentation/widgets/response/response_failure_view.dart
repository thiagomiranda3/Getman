// A local result has no HTTP payload. Both the screen and exports are built
// from translated guidance and a stable code, never raw exception text.
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_controls.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:getman/l10n/network_failure_copy.dart';

class ResponseFailureView extends StatelessWidget {
  const new({required this.tabId, required this.type, super.key});
  final String tabId;
  final NetworkFailureType type;

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final layout = context.appLayout;
    final copy = strings.networkFailure(type);
    final text = '${copy.title}\n${copy.hint}\n${type.code}';
    return SingleChildScrollView(
      padding: EdgeInsets.all(layout.controlSpacing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: layout.tabSpacing,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: layout.tabSpacing,
            children: [
              SelectableText(
                type.code,
                style: TextStyle(
                  fontFamily: context.appTypography.codeFontFamily,
                  fontSize: layout.fontSizeCode,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              ResponseBodyControls(
                tabId: tabId,
                getCopyableText: () => text,
                onSaveToFile: () => saveTextFileWithFeedback(
                  context,
                  content: text,
                  fileName: 'diagnostic.txt',
                  dialogTitle: strings.saveResponseTitle,
                  allowedExtensions: const ['txt'],
                ),
              ),
            ],
          ),
          SelectableText(
            copy.hint,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}
