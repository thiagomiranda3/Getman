// Domain entity for one time-travel history entry; see class doc below.
import 'package:equatable/equatable.dart';
import 'package:getman/core/network/http_response.dart';

/// Session-only provenance. Do not retain the request or resolved values.
typedef ResponseOrigin = ({
  int revision,
  String? environmentId,
  String? environmentName,
});

const _unchanged = Object();

/// One captured response in a tab's time-travel history.
///
/// [id] addresses the entry (e.g. for `ViewResponseHistoryEntry`); [capturedAt]
/// is epoch millis, used for display ordering. Entries are stored newest-first
/// in `HttpRequestTabEntity.responseHistory`. The in-session entry keeps the
/// full body; only the on-disk copy is capped (see persistence_limits.dart).
class ResponseHistoryEntry extends Equatable {
  const new({
    required this.id,
    required this.response,
    required this.capturedAt,
    this.origin,
  });

  final String id;
  final HttpResponseEntity response;
  final int capturedAt;
  final ResponseOrigin? origin;

  ResponseHistoryEntry copyWith({
    String? id,
    HttpResponseEntity? response,
    int? capturedAt,
    Object? origin = _unchanged,
  }) => ResponseHistoryEntry(
    id: id ?? this.id,
    response: response ?? this.response,
    capturedAt: capturedAt ?? this.capturedAt,
    origin: identical(origin, _unchanged)
        ? this.origin
        : origin as ResponseOrigin?,
  );

  @override
  List<Object?> get props => [id, response, capturedAt, origin];
}
