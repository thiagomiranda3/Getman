// Display the latest response and retain a bounded timeline. Never discard
// the current body. Older large entries can retain metadata only.
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:uuid/uuid.dart';

HttpRequestTabEntity recordResponse(
  HttpRequestTabEntity tab,
  HttpResponseEntity response,
  int limit, {
  required bool saveLarge,
  ResponseOrigin? origin,
}) {
  final history = <ResponseHistoryEntry>[
    if (limit > 0) ...[
      ResponseHistoryEntry(
        id: const Uuid().v4(),
        response: response,
        origin: origin,
        capturedAt: DateTime.now().millisecondsSinceEpoch,
      ),
      // Trim before touching bodies or allocating placeholder copies.
      for (final entry in tab.responseHistory.take(limit - 1))
        if (saveLarge) entry else _withoutLargeBody(entry),
    ],
  ];
  return tab.copyWith(
    isSending: false,
    scriptExecutionPhase: ScriptExecutionPhase.idle,
    response: response,
    responseHistory: history,
    responseOrigin: origin,
    viewedHistoryEntryId: null,
  );
}

// Media may carry a large buffer alongside a short text placeholder.
bool isLargeHistoryResponse(HttpResponseEntity response) =>
    response.body.length > kLargeResponseViewerChars ||
    response.bodyBytes != null;

ResponseHistoryEntry _withoutLargeBody(ResponseHistoryEntry entry) {
  final response = entry.response;
  if (!isLargeHistoryResponse(response)) return entry;
  return entry.copyWith(
    response: response.copyWithBody(
      kHistoryBodyNotKeptPlaceholder,
      keepBytes: false,
      bodyIssue: ResponseBodyIssue.historyLimit,
    ),
  );
}
