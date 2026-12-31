// Display diagnostics in the current language, including stored failures.
// Only the allowlisted failure type reaches the translated text.
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/l10n/l10n.dart';

extension NetworkFailureCopy on AppLocalizations {
  ({String title, String hint}) networkFailure(NetworkFailureType type) =>
      switch (type) {
        NetworkFailureType.connectionTimeout => (
          title: failureConnectionTimeout,
          hint: failureConnectionTimeoutHint,
        ),
        NetworkFailureType.connectionError => (
          title: failureConnectionError,
          hint: failureConnectionErrorHint,
        ),
        NetworkFailureType.sendTimeout => (
          title: failureSendTimeout,
          hint: failureSendTimeoutHint,
        ),
        NetworkFailureType.receiveTimeout => (
          title: failureReceiveTimeout,
          hint: failureReceiveTimeoutHint,
        ),
        NetworkFailureType.badResponse => (
          title: failureBadResponse,
          hint: failureBadResponseHint,
        ),
        NetworkFailureType.badCertificate => (
          title: failureBadCertificate,
          hint: failureBadCertificateHint,
        ),
        NetworkFailureType.hostLookup => (
          title: failureHostLookup,
          hint: failureHostLookupHint,
        ),
        NetworkFailureType.networkUnavailable => (
          title: failureNetworkUnavailable,
          hint: failureNetworkUnavailableHint,
        ),
        NetworkFailureType.connectionRefused => (
          title: failureConnectionRefused,
          hint: failureConnectionRefusedHint,
        ),
        NetworkFailureType.connectionClosed => (
          title: failureConnectionClosed,
          hint: failureConnectionClosedHint,
        ),
        NetworkFailureType.tlsHandshake => (
          title: failureTlsHandshake,
          hint: failureTlsHandshakeHint,
        ),
        NetworkFailureType.clientCertificate => (
          title: failureClientCertificate,
          hint: failureClientCertificateHint,
        ),
        NetworkFailureType.redirectLimit => (
          title: failureRedirectLimit,
          hint: failureRedirectLimitHint,
        ),
        NetworkFailureType.fileRead => (
          title: failureFileRead,
          hint: failureFileReadHint,
        ),
        NetworkFailureType.graphqlVariables => (
          title: failureGraphqlVariables,
          hint: failureGraphqlVariablesHint,
        ),
        NetworkFailureType.oauth => (
          title: failureOauth,
          hint: failureOauthHint,
        ),
        NetworkFailureType.restrictedDestination => (
          title: failureRestrictedDestination,
          hint: failureRestrictedDestinationHint,
        ),
        NetworkFailureType.invalidRequest => (
          title: failureInvalidRequest,
          hint: failureInvalidRequestHint,
        ),
        NetworkFailureType.cancelled ||
        NetworkFailureType.unknown => (title: noHttp, hint: failureUnknownHint),
      };

  String statusWithTime(HttpResponseEntity response) => response.statusCode == 0
      ? statusLabel(response.statusCode, response.body)
      : '${response.statusCode} · ${response.durationMs} ms';

  String statusLabel(int status, String? body) => status == 0
      ? networkFailure(NetworkFailureType.fromStored(body)).title
      : '$status';
}
