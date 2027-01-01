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

/// A transient handle for the precise list shown by Request Time Machine.
/// Only these two strings travel back to the storage owner on Clear.
typedef RevisionReceipt = ({String configId, String token});
typedef RevisionSnapshot = ({
  RevisionReceipt receipt,
  List<RequestRevision> items,
});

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
    r.hasCompleteBody &&
    r.body.length <= kMaxPersistedResponseBodyChars &&
    (r.body.length <= kMaxPersistedResponseBodyChars ~/ 3 ||
        utf8.encode(r.body).length <= kMaxPersistedResponseBodyChars);

abstract interface class RequestJournal {
  Future<List<RequestRevision>> revisions(String id);
  Future<RevisionSnapshot> revisionSnapshot(String id);
  Future<void> checkpoint(HttpRequestConfigEntity config, {String? name});

  /// Returns false if a new list replaced the one the user reviewed.
  Future<bool> clearRevisions(RevisionReceipt expected);
  Future<HttpResponseEntity?> baseline(String id);
  Future<void> setBaseline(String id, HttpResponseEntity? response);
}
