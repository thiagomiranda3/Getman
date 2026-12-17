// Local request checkpoints and reference responses, keyed by config ID.
// They never travel in a shared collection or a generated script.
import 'dart:convert';

import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/network/http_response.dart';

typedef RequestRevision = ({
  String? name,
  int capturedAt,
  HttpRequestConfigEntity config,
});
const maxRequestRevisions = 20;

HttpRequestConfigEntity requestOnly(HttpRequestConfigEntity config) =>
    config.copyWith(
      responseBody: null,
      responseHeaders: null,
      statusCode: null,
      durationMs: null,
      sentAt: null,
    );

bool canSetBaseline(HttpResponseEntity r) =>
    r.statusCode > 0 &&
    r.bodyBytes == null &&
    !isResponseBodyPlaceholder(r.body) &&
    !r.body.endsWith(' — too large to buffer; open externally]') &&
    !r.body.endsWith(' — open the PREVIEW tab to view]') &&
    r.body.length <= kMaxPersistedResponseBodyChars &&
    (r.body.length <= kMaxPersistedResponseBodyChars ~/ 3 ||
        utf8.encode(r.body).length <= kMaxPersistedResponseBodyChars);

abstract interface class RequestJournal {
  Future<List<RequestRevision>> revisions(String id);
  Future<void> checkpoint(HttpRequestConfigEntity config, {String? name});
  Future<void> clearRevisions(String id);
  Future<HttpResponseEntity?> baseline(String id);
  Future<void> setBaseline(String id, HttpResponseEntity? response);
}
