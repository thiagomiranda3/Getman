// Shared feedback for the desktop response pane and unified phone ribbon.
// Status zero carries a local diagnostic, not metrics from an HTTP exchange.
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/response_media.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:getman/l10n/network_failure_copy.dart';

/// One reason for the body, RAW view and action tooltips. Do not suggest
/// repeating the request or echo arbitrary body text as part of a notice.
String? omittedBodyNotice(
  AppLocalizations strings,
  HttpResponseEntity? response,
) {
  if (response == null) return null;
  switch (response.bodyIssue) {
    case null:
      return null;
    case ResponseBodyIssue.empty:
      return strings.noContent;
    case ResponseBodyIssue.historyLimit:
      return strings.bodyNotInHistory;
    case ResponseBodyIssue.storageLimit:
      return strings.bodyNotSaved;
    case ResponseBodyIssue.missingMedia:
      final details = storedMediaDetails(
        response.body,
        contentTypeOf(response.headers),
      );
      return details == null
          ? strings.notStored
          : strings.missingMedia(details);
    case ResponseBodyIssue.bufferLimit:
      final size = response.bufferLimitSize;
      return size == null
          ? strings.responseBufferLimit
          : '${strings.responseBufferLimit} $size';
    case ResponseBodyIssue.unsupportedEncoding:
      return strings.responseUnsupportedEncoding;
  }
}

extension ResponseFailureDisplay on HttpRequestTabEntity {
  // A time-travelled result must never inherit the latest send's failure.
  NetworkFailureType? get displayedFailure {
    if (response?.statusCode != 0) return null;
    return NetworkFailureType.fromStored(
      response?.body,
      live: viewedHistoryEntryId == null ? networkFailure : null,
    );
  }
}

class ResponseFeedback extends StatelessWidget {
  const new pending(
    ScriptExecutionPhase this.phase, {
    this.previous = false,
    super.key,
  }) : failureType = null;
  const new failure(NetworkFailureType this.failureType, {super.key})
    : phase = null,
      previous = false;

  final ScriptExecutionPhase? phase;
  final NetworkFailureType? failureType;
  final bool previous;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final colors = Theme.of(context).colorScheme;
    final strings = context.l10n;
    final (icon, label) = switch (phase) {
      null => (
        Icons.error_outline_rounded,
        strings.networkFailure(failureType!).title,
      ),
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
    final feedback = Semantics(
      liveRegion: true,
      label: previous ? label : null,
      child: Container(
        decoration: BoxDecoration(
          color: accent.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(context.appShape.inputRadius),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: layout.tabSpacing,
          vertical: previous
              ? layout.badgePaddingVertical
              : layout.inputPaddingVertical,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: layout.tabSpacing,
          children: [
            Icon(icon, size: layout.smallIconSize, color: colors.onSurface),
            Flexible(
              child: Text(
                previous ? strings.previousResponse : label,
                maxLines: previous ? 1 : null,
                overflow: previous ? TextOverflow.ellipsis : null,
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
    return previous
        ? Tooltip(message: label, excludeFromSemantics: true, child: feedback)
        : feedback;
  }
}
