// Shared feedback for the desktop response pane and unified phone ribbon.
// Status zero carries a local diagnostic, not metrics from an HTTP exchange.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/l10n/l10n.dart';

class ResponseFeedback extends StatelessWidget {
  const new pending(ScriptExecutionPhase this.phase, {super.key});
  const new failure({super.key}) : phase = null;

  final ScriptExecutionPhase? phase;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final colors = Theme.of(context).colorScheme;
    final strings = context.l10n;
    final (icon, label) = switch (phase) {
      null => (Icons.error_outline_rounded, strings.noHttp),
      ScriptExecutionPhase.preRequest => (
        Icons.code_rounded,
        strings.runningPre,
      ),
      ScriptExecutionPhase.postResponse => (
        Icons.code_rounded,
        strings.runningPost,
      ),
      _ => (Icons.send_outlined, strings.sending),
    };
    final accent = phase == null ? colors.error : colors.primary;
    return Semantics(
      liveRegion: true,
      child: Container(
        decoration: BoxDecoration(
          color: accent.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(context.appShape.inputRadius),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: layout.tabSpacing,
          vertical: layout.inputPaddingVertical,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: layout.tabSpacing,
          children: [
            Icon(icon, size: layout.smallIconSize, color: colors.onSurface),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: layout.fontSizeNormal,
                  fontWeight: context.appTypography.titleWeight,
                  color: colors.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
