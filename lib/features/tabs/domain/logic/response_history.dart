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
  final history = limit <= 0
      ? <ResponseHistoryEntry>[]
      : _boundedHistory(
          ResponseHistoryEntry(
            id: const Uuid().v4(),
            response: response,
            origin: origin,
            capturedAt: DateTime.now().millisecondsSinceEpoch,
          ),
          tab.responseHistory,
          limit,
          saveLarge: saveLarge,
        );
  return tab.copyWith(
    isSending: false,
    scriptExecutionPhase: ScriptExecutionPhase.idle,
    response: response,
    responseHistory: history,
    responseOrigin: origin,
    viewedHistoryEntryId: null,
  );
}

/// A user may tighten retention while a post-response script is still
/// running. Preserve the receipt ID and timestamp and never restore data
/// excluded when it arrived.
HttpRequestTabEntity finishPostResponse(
  HttpRequestTabEntity tab,
  ({int limit, bool saveLarge})? preferences,
) {
  final history = tab.responseHistory;
  if (preferences == null || history.isEmpty) return tab;
  final older = history.skip(1);
  if (history.length <= preferences.limit &&
      (preferences.saveLarge ||
          !older.any((e) => isLargeHistoryResponse(e.response)))) {
    return tab;
  }
  return tab.copyWith(
    responseHistory: _boundedHistory(
      history.first,
      older,
      preferences.limit,
      saveLarge: preferences.saveLarge,
    ),
  );
}

List<ResponseHistoryEntry> _boundedHistory(
  ResponseHistoryEntry newest,
  Iterable<ResponseHistoryEntry> older,
  int limit, {
  required bool saveLarge,
}) => [
  if (limit > 0) ...[
    newest,
    // Trim before touching bodies or allocating placeholder copies.
    for (final entry in older.take(limit - 1))
      if (saveLarge) entry else _withoutLargeBody(entry),
  ],
];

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
