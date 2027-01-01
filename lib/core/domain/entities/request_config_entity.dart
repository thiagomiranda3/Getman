// HttpRequestConfigEntity: the shared request+response snapshot used by the
// tabs, collections, and history features (it lives in core, not one
// feature's domain, because all three reference it). Holds method/url/
// headers/body/auth plus the last response's columns (responseBody/
// responseHeaders/statusCode/durationMs — null discriminates "nothing sent
// yet"), and derives `params` from `url` (the query string is the single
// source of truth; params are never stored separately). Also carries
// row-disabling state: disabledParams (query params parked outside the URL
// with their row position for re-insertion when re-enabled) and
// disabledHeaderKeys (header keys flagged as disabled; rows stay in headers
// to preserve insertion order, but are skipped at send/code-gen). `sentAt`
// (nullable) is stamped by the history repository at send time and drives
// the HISTORY tab's day-group headers (D3); it's null for tab/collection
// configs and for history records persisted before the field existed.
//
// Gotchas: copyWith uses a private `_unset` sentinel to distinguish "leave
// unchanged" from "explicitly set to null" for the nullable response/body
// fields, so pass the value (even null) explicitly to clear one. withId()
// is a separate constructor path used when duplicating a tab: it does not
// go through copyWith's own-id default, since per-request state (local script
// approvals, saved collection nodes) is keyed by id and a duplicate must get a
// genuinely new one, never silently share the original's.

import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/query_param_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/utils/body_type_utils.dart';
import 'package:getman/core/utils/url_query_utils.dart';

// Sentinel used by copyWith to distinguish "not provided" from "explicitly
// null".
const Object _unset = Object();

class HttpRequestConfigEntity extends Equatable {
  const new({
    required this.id,
    this.method = 'GET',
    this.url = '',
    this.headers = const {'Content-Type': 'application/json', 'Accept': '*/*'},
    this.body = '',
    this.auth = const {},
    this.bodyType = BodyType.raw,
    this.formFields = const [],
    this.bodyFilePath,
    this.graphqlVariables = '',
    this.kind = RequestKind.http,
    this.responseBody,
    this.responseHeaders,
    this.statusCode,
    this.durationMs,
    this.sentAt,
    this.disabledParams = const [],
    this.disabledHeaderKeys = const {},
    this.scripts = const RequestScripts(),
  });

  /// Original script templates. Execution results and trust live elsewhere.
  final RequestScripts scripts;

  final String id;
  final String method;
  final String url;
  final Map<String, String> headers;
  final String body;
  final Map<String, String> auth;

  /// How [body] / [formFields] / [bodyFilePath] are serialized at send time.
  final BodyType bodyType;

  /// All draft rows, including attachments kept for a return to Multipart.
  final List<MultipartFieldEntity> formFields;

  /// Use this view for send, preflight and exported payloads. Use the full
  /// [formFields] to save, compare, rename across modes or restore a draft.
  Iterable<MultipartFieldEntity> get activeFormFields => switch (bodyType) {
    BodyType.urlencoded => formFields.where((field) => !field.isFile),
    BodyType.multipart => formFields,
    _ => const [],
  };

  /// Filesystem path for a `binary` body (desktop/mobile only).
  final String? bodyFilePath;

  /// Variables JSON text for a `graphql` body. Empty for other body types.
  /// The query itself reuses [body].
  final String graphqlVariables;

  /// The protocol this request speaks (HTTP / WebSocket / SSE).
  final RequestKind kind;

  final String? responseBody;
  final Map<String, String>? responseHeaders;
  final int? statusCode;
  final int? durationMs;

  /// When this config was recorded into history (stamped by the history
  /// repository at send time). Null for tab/collection configs and for
  /// history records persisted before the field existed. Drives the HISTORY
  /// tab's day-group headers (D3).
  final DateTime? sentAt;

  /// Query params currently disabled in the params editor: removed from
  /// [url] (which only ever carries *enabled* params) and parked here with
  /// the row position each re-inserts at when re-enabled.
  final List<ParkedParamEntity> disabledParams;

  /// Header keys currently disabled in the headers editor. The header row
  /// STAYS in [headers] (preserving insertion order); senders and code-gen
  /// skip keys listed here.
  final Set<String> disabledHeaderKeys;

  /// Derived view of the query params embedded in [url]. URL is the single
  /// source of truth — params are never stored separately. Duplicates are
  /// preserved in order.
  List<QueryParamEntity> get params => UrlQueryUtils.parseQuery(url);

  /// Type-safe view over the raw [auth] map. An empty map reads as
  /// [AuthType.none], so legacy records round-trip without migration.
  AuthConfig get authConfig => AuthConfig.fromMap(auth);

  /// [headers] minus the user-disabled rows ([disabledHeaderKeys]) — what
  /// SEND and code-gen actually put on the wire. Disabled headers stay in
  /// [headers] (editor order preserved); they are only skipped here.
  Map<String, String> get enabledHeaders => disabledHeaderKeys.isEmpty
      ? headers
      : {
          for (final e in headers.entries)
            if (!disabledHeaderKeys.contains(e.key)) e.key: e.value,
        };

  /// Rebuilds the entity. If [url] is supplied it wins. Otherwise, if [params]
  /// is supplied, the current URL's query portion is rewritten to match.
  HttpRequestConfigEntity copyWith({
    String? method,
    String? url,
    Map<String, String>? headers,
    List<QueryParamEntity>? params,
    String? body,
    Map<String, String>? auth,
    BodyType? bodyType,
    List<MultipartFieldEntity>? formFields,
    Object? bodyFilePath = _unset,
    String? graphqlVariables,
    RequestKind? kind,
    Object? responseBody = _unset,
    Object? responseHeaders = _unset,
    Object? statusCode = _unset,
    Object? durationMs = _unset,
    Object? sentAt = _unset,
    List<ParkedParamEntity>? disabledParams,
    Set<String>? disabledHeaderKeys,
    RequestScripts? scripts,
  }) {
    final resolvedUrl =
        url ??
        (params != null
            ? UrlQueryUtils.replaceQuery(this.url, params)
            : this.url);
    return HttpRequestConfigEntity(
      id: id,
      scripts: scripts ?? this.scripts,
      method: method ?? this.method,
      url: resolvedUrl,
      headers: headers ?? Map.from(this.headers),
      body: body ?? this.body,
      auth: auth ?? Map.from(this.auth),
      bodyType: bodyType ?? this.bodyType,
      formFields: formFields ?? this.formFields,
      bodyFilePath: identical(bodyFilePath, _unset)
          ? this.bodyFilePath
          : bodyFilePath as String?,
      graphqlVariables: graphqlVariables ?? this.graphqlVariables,
      kind: kind ?? this.kind,
      responseBody: identical(responseBody, _unset)
          ? this.responseBody
          : responseBody as String?,
      responseHeaders: identical(responseHeaders, _unset)
          ? this.responseHeaders
          : responseHeaders as Map<String, String>?,
      statusCode: identical(statusCode, _unset)
          ? this.statusCode
          : statusCode as int?,
      durationMs: identical(durationMs, _unset)
          ? this.durationMs
          : durationMs as int?,
      sentAt: identical(sentAt, _unset) ? this.sentAt : sentAt as DateTime?,
      disabledParams: disabledParams ?? this.disabledParams,
      disabledHeaderKeys: disabledHeaderKeys ?? this.disabledHeaderKeys,
    );
  }

  /// The body-type selector's switch: changes [bodyType] AND keeps the
  /// HEADERS tab's Content-Type row in step via
  /// [BodyTypeUtils.syncContentType] (absent/auto → the new type's default,
  /// user-chosen → untouched, none → auto row removed). A row that disappears
  /// is pruned from [disabledHeaderKeys]; a rewritten row keeps its flag.
  HttpRequestConfigEntity withBodyType(BodyType type) {
    final synced = BodyTypeUtils.syncContentType(headers, type);
    return copyWith(
      bodyType: type,
      headers: synced,
      disabledHeaderKeys: {
        for (final key in disabledHeaderKeys)
          if (synced.containsKey(key)) key,
      },
    );
  }

  /// An identical config under a different [id]. Used when duplicating a tab:
  /// per-request state (local script approvals, saved collection nodes) is
  /// keyed by
  /// config id, so a duplicate must not silently share the original's id —
  /// [copyWith] deliberately pins it.
  HttpRequestConfigEntity withId(String id) => HttpRequestConfigEntity(
    id: id,
    scripts: scripts,
    method: method,
    url: url,
    headers: Map.from(headers),
    body: body,
    auth: Map.from(auth),
    bodyType: bodyType,
    formFields: formFields,
    bodyFilePath: bodyFilePath,
    graphqlVariables: graphqlVariables,
    kind: kind,
    responseBody: responseBody,
    responseHeaders: responseHeaders,
    statusCode: statusCode,
    durationMs: durationMs,
    sentAt: sentAt,
    disabledParams: disabledParams,
    disabledHeaderKeys: disabledHeaderKeys,
  );

  @override
  List<Object?> get props => [
    id,
    method,
    url,
    headers,
    // Header ORDER is user-visible and user-editable (B2 row reorder).
    // Equatable's map equality is order-insensitive, so without this ordered
    // key view a pure reorder compares equal — the bloc suppresses the
    // emission and the new order is never rendered from state or persisted.
    headers.keys.toList(),
    body,
    auth,
    bodyType,
    formFields,
    bodyFilePath,
    graphqlVariables,
    kind,
    responseBody,
    responseHeaders,
    statusCode,
    durationMs,
    sentAt,
    disabledParams,
    disabledHeaderKeys,
    scripts,
  ];
}
