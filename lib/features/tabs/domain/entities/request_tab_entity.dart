// Domain entity for one request tab: request config, the currently displayed
// response (null = nothing sent, or the last send was cancelled), isSending,
// time-travel responseHistory, and viewedHistoryEntryId (which history entry
// the response was time-travelled to; null = viewing the latest — view state,
// never persisted). copyWith uses an internal sentinel so callers can
// explicitly clear response/collectionNodeId/collectionName/
// viewedHistoryEntryId back to null (vs. leaving them unchanged).
import 'package:collection/collection.dart';
import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/request_inspection.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';

// Sentinel used by copyWith to distinguish "not provided" from "explicitly
// null".
typedef PlaygroundSource = ({String tabId, String? nodeId});
const Object _unset = Object();

extension HttpRequestTabLookup on Iterable<HttpRequestTabEntity> {
  /// Shorthand for `firstWhereOrNull((t) => t.tabId == id)`.
  /// All tab addressing is by `tabId`, not list position (see
  /// docs/architecture/tabs-and-panels.md).
  HttpRequestTabEntity? byId(String id) =>
      firstWhereOrNull((t) => t.tabId == id);
}

extension HttpRequestTabDisplay on HttpRequestTabEntity {
  /// Title shown in the tab strip, switcher sheet, and phone tab chip.
  String get displayTitle => titleWithFallback('NEW REQUEST');

  String titleWithFallback(String untitled) =>
      collectionName ?? (config.url.isEmpty ? untitled : config.url);
}

class HttpRequestTabEntity extends Equatable {
  const HttpRequestTabEntity({
    required this.config,
    required this.tabId,
    this.response,
    this.inspection,
    this.networkFailure,
    this.executionId,
    this.scriptExecutionPhase = ScriptExecutionPhase.idle,
    this.scriptExecutionResult,
    this.scriptSecretValues = const {},
    this.isSending = false,
    this.isPinned = false,
    this.playground,
    this.collectionNodeId,
    this.collectionName,
    this.responseHistory = const [],
    this.viewedHistoryEntryId,
  });
  final HttpRequestConfigEntity config;

  /// Currently displayed response on this tab, or null when nothing has been
  /// sent (or the last send was cancelled before completing). Defaults to the
  /// newest send; time-travel (`ViewResponseHistoryEntry`) swaps it to an older
  /// [responseHistory] entry without mutating the history.
  final HttpResponseEntity? response;
  final RequestInspection? inspection;
  final NetworkFailureType? networkFailure;
  final bool isSending;
  final bool isPinned;
  final PlaygroundSource? playground;
  String? get variableNodeId => collectionNodeId ?? playground?.nodeId;
  final String? executionId;
  final ScriptExecutionPhase scriptExecutionPhase;
  final ExecuteRequestResult? scriptExecutionResult;
  final Set<String> scriptSecretValues;
  final String? collectionNodeId;
  final String? collectionName;
  final String tabId;

  /// Recent responses for time-travel, newest-first. Capped to the user's
  /// `responseHistoryLimit`. The head mirrors [response] after a fresh send.
  final List<ResponseHistoryEntry> responseHistory;

  /// Id of the [responseHistory] entry currently displayed via time-travel;
  /// null = viewing the latest response. Identity (not response value) is
  /// what the timeline highlights and what keeps a time-travel emission from
  /// being suppressed when two history entries hold value-equal responses.
  /// Pure view state — deliberately NOT persisted (the Hive model maps its
  /// fields explicitly and omits it, so a restored tab opens on the latest
  /// response).
  final String? viewedHistoryEntryId;

  HttpRequestTabEntity copyWith({
    HttpRequestConfigEntity? config,
    Object? response = _unset,
    Object? inspection = _unset,
    Object? networkFailure = _unset,
    bool? isSending,
    bool? isPinned,
    Object? playground = _unset,
    Object? executionId = _unset,
    ScriptExecutionPhase? scriptExecutionPhase,
    Object? scriptExecutionResult = _unset,
    Set<String>? scriptSecretValues,
    Object? collectionNodeId = _unset,
    Object? collectionName = _unset,
    String? tabId,
    List<ResponseHistoryEntry>? responseHistory,
    Object? viewedHistoryEntryId = _unset,
  }) {
    return HttpRequestTabEntity(
      config: config ?? this.config,
      networkFailure: identical(networkFailure, _unset)
          ? this.networkFailure
          : networkFailure as NetworkFailureType?,
      inspection: identical(inspection, _unset)
          ? this.inspection
          : inspection as RequestInspection?,
      response: identical(response, _unset)
          ? this.response
          : response as HttpResponseEntity?,
      isSending: isSending ?? this.isSending,
      isPinned: isPinned ?? this.isPinned,
      playground: identical(playground, _unset)
          ? this.playground
          : playground as PlaygroundSource?,
      executionId: identical(executionId, _unset)
          ? this.executionId
          : executionId as String?,
      scriptExecutionPhase: scriptExecutionPhase ?? this.scriptExecutionPhase,
      scriptSecretValues: scriptSecretValues ?? this.scriptSecretValues,
      scriptExecutionResult: identical(scriptExecutionResult, _unset)
          ? this.scriptExecutionResult
          : scriptExecutionResult as ExecuteRequestResult?,
      collectionNodeId: identical(collectionNodeId, _unset)
          ? this.collectionNodeId
          : collectionNodeId as String?,
      collectionName: identical(collectionName, _unset)
          ? this.collectionName
          : collectionName as String?,
      tabId: tabId ?? this.tabId,
      responseHistory: responseHistory ?? this.responseHistory,
      viewedHistoryEntryId: identical(viewedHistoryEntryId, _unset)
          ? this.viewedHistoryEntryId
          : viewedHistoryEntryId as String?,
    );
  }

  @override
  List<Object?> get props => [
    config,
    response,
    inspection,
    networkFailure,
    isSending,
    isPinned,
    playground,
    executionId,
    scriptExecutionPhase,
    scriptExecutionResult,
    scriptSecretValues,
    collectionNodeId,
    collectionName,
    tabId,
    responseHistory,
    viewedHistoryEntryId,
  ];
}
