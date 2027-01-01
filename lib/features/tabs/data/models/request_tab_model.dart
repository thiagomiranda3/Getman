// Hive model for a request tab (box: 'tabs', typeId 2). The latest
// response is stored as four flat columns (statusCode/body/headers/
// durationMs); statusCode == null is the discriminator for "no response
// yet" — the entity keeps a nullable HttpResponseEntity, don't re-flatten.
//
// Gotchas:
// - responseHistory (HiveField 9) is the time-travel list, separate from
//   the flat response columns; null on tabs persisted before
//   this field existed (treated as empty on read via toEntity()).
import 'package:getman/core/network/http_response.dart';
import 'package:getman/features/history/data/models/request_config_model.dart';
import 'package:getman/features/tabs/data/models/stored_response_model.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:hive_ce/hive.dart';
import 'package:uuid/uuid.dart';

part 'request_tab_model.g.dart';

@HiveType(typeId: 2)
class HttpRequestTabModel extends HiveObject {
  new({
    required this.config,
    this.responseBody,
    this.responseHeaders,
    this.statusCode,
    this.durationMs,
    this.isSending = false,
    this.isPinned = false,
    this.timingUs,
    this.hasSampleBaseline = false,
    this.collectionNodeId,
    this.collectionName,
    String? tabId,
    this.responseHistory,
  }) : tabId = tabId ?? const Uuid().v4();

  factory fromEntity(HttpRequestTabEntity entity) => HttpRequestTabModel(
    config: HttpRequestConfig.fromEntity(entity.config),
    responseBody: entity.response?.body,
    responseHeaders: entity.response?.headers,
    statusCode: entity.response?.statusCode,
    durationMs: entity.response?.durationMs,
    isSending: entity.isSending,
    isPinned: entity.isPinned,
    timingUs: entity.response?.timingUs,
    hasSampleBaseline: entity.hasSampleBaseline,
    collectionNodeId: entity.collectionNodeId,
    collectionName: entity.collectionName,
    tabId: entity.tabId,
    responseHistory: entity.responseHistory
        .map(StoredResponseModel.fromEntity)
        .toList(),
  );
  @HiveField(0)
  HttpRequestConfig config;

  @HiveField(1)
  String? responseBody;

  @HiveField(2)
  Map<String, String>? responseHeaders;

  @HiveField(3)
  int? statusCode;

  @HiveField(4)
  int? durationMs;

  @HiveField(5)
  bool isSending;

  @HiveField(6)
  String? collectionNodeId;

  @HiveField(7)
  String? collectionName;

  @HiveField(8)
  String tabId;

  /// Time-travel history, newest-first. Null on tabs persisted before this
  /// field existed (treated as empty). The currently-displayed response is
  /// stored flat (fields 1–4); this list is the rest of the recent sends.
  @HiveField(9)
  List<StoredResponseModel>? responseHistory;

  @HiveField(10, defaultValue: false)
  bool isPinned;

  @HiveField(11)
  List<int>? timingUs;

  // An old tab with the same URL could be a user's draft.
  @HiveField(12, defaultValue: false)
  bool hasSampleBaseline;

  HttpRequestTabEntity toEntity() {
    final entries =
        responseHistory?.map((m) => m.toEntity()).toList() ??
        const <ResponseHistoryEntry>[];
    // Older builds could persist the selected historical body in the flat
    // columns without its selection id. The ordered timeline is definitive.
    final latest = entries.firstOrNull?.response;
    return HttpRequestTabEntity(
      config: config.toEntity(),
      response:
          latest ??
          (statusCode == null
              ? null
              : HttpResponseEntity(
                  statusCode: statusCode!,
                  body: responseBody ?? '',
                  headers: responseHeaders ?? const {},
                  durationMs: durationMs ?? 0,
                  timingUs: timingUs ?? const [],
                )),
      isSending: isSending,
      isPinned: isPinned,
      hasSampleBaseline: hasSampleBaseline,
      collectionNodeId: collectionNodeId,
      collectionName: collectionName,
      tabId: tabId,
      responseHistory: entries,
    );
  }
}
