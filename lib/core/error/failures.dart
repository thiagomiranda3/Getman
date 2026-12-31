// The Failure hierarchy BLoCs are allowed to handle (never raw exceptions):
// PersistenceFailure for storage errors, and NetworkFailure with a typed
// NetworkFailureType enum + optional HTTP status code for send failures.

import 'package:equatable/equatable.dart';

abstract class Failure extends Equatable implements Exception {
  const new(this.message);
  final String message;

  @override
  List<Object?> get props => [message];
}

class PersistenceFailure extends Failure {
  const new(super.message);
}

/// Codes are stable across locales. Only these codes may enter a local
/// response body or its saved history. Old exception text is never replayed.
enum NetworkFailureType {
  connectionTimeout('CONNECT_TIMEOUT'),
  connectionError('CONNECTION_ERROR'),
  sendTimeout('SEND_TIMEOUT'),
  receiveTimeout('RECEIVE_TIMEOUT'),
  cancelled('CANCELLED'),
  badResponse('INVALID_RESPONSE'),
  badCertificate('TLS_CERTIFICATE'),
  hostLookup('DNS_LOOKUP_FAILED'),
  networkUnavailable('NETWORK_UNREACHABLE'),
  connectionRefused('CONNECTION_REFUSED'),
  connectionClosed('CONNECTION_CLOSED'),
  tlsHandshake('TLS_HANDSHAKE'),
  clientCertificate('CLIENT_CERTIFICATE'),
  redirectLimit('REDIRECT_LIMIT'),
  fileRead('UPLOAD_FILE_UNREADABLE'),
  graphqlVariables('GRAPHQL_VARIABLES_INVALID'),
  oauth('OAUTH_FAILED'),
  restrictedDestination('DESTINATION_BLOCKED'),
  invalidRequest('INVALID_REQUEST'),
  unknown('REQUEST_FAILED');

  new(this.code);
  final String code;

  static NetworkFailureType? fromCode(String code) {
    for (final type in values) {
      if (type.code == code) return type;
    }
    return null;
  }

  /// Recover a category for local results saved before stable codes. Read
  /// only a bounded prefix. No part of the old body enters the UI or Copy.
  static NetworkFailureType fromStored(
    String? body, {
    NetworkFailureType? live,
  }) {
    if (body == null) return live ?? unknown;
    final known = fromCode(body) ?? live;
    if (known != null) return known;
    var prefix = body.length > 256 ? body.substring(0, 256) : body;
    if (prefix.startsWith('DioException [unknown]')) {
      const separator = '\nError: ';
      final cause = prefix.indexOf(separator);
      if (cause >= 0) prefix = prefix.substring(cause + separator.length);
    }
    switch (prefix) {
      case 'Connection failed':
        return connectionError;
      case 'Send timeout':
        return sendTimeout;
      case 'Receive timeout':
        return receiveTimeout;
      case 'Bad certificate':
        return badCertificate;
      case 'Bad response':
        return badResponse;
    }
    if (prefix.startsWith('The request connection took longer') ||
        prefix.startsWith('Connection timed out')) {
      return connectionTimeout;
    }
    if (prefix.startsWith('The request took longer')) {
      if (prefix.contains(' to send data')) return sendTimeout;
      if (prefix.contains(' to receive data') ||
          prefix.contains(' to transform data')) {
        return receiveTimeout;
      }
    }
    if (prefix.startsWith('Could not read file:')) return fileRead;
    if (prefix.startsWith('GraphQL variables are not valid')) {
      return graphqlVariables;
    }
    if (prefix.startsWith('Redirect limit (')) return redirectLimit;
    if (prefix.startsWith('Restricted ')) return restrictedDestination;
    if (prefix.startsWith('OAuth 2.0')) return oauth;
    if (prefix.contains('CERTIFICATE_VERIFY_FAILED') ||
        prefix.startsWith('The certificate of the response')) {
      return badCertificate;
    }
    if (prefix.startsWith('TlsException: Client certificate load failed')) {
      return clientCertificate;
    }
    if (prefix.startsWith('HandshakeException') ||
        prefix.startsWith('TlsException')) {
      return tlsHandshake;
    }
    for (final start in ['The connection errored: ', 'SocketException: ']) {
      if (prefix.startsWith(start)) {
        return socketReason(prefix.substring(start.length)) ?? connectionError;
      }
    }
    return socketReason(prefix) ?? unknown;
  }

  /// Some sockets carry a generic top-level message and a precise OS cause.
  static NetworkFailureType? socketReason(String message) {
    final reason = message.toLowerCase();
    if (reason.startsWith('failed host lookup') ||
        reason.startsWith('name or service not known')) {
      return hostLookup;
    }
    if (reason.startsWith('connection refused')) return connectionRefused;
    if (reason.startsWith('network is unreachable') ||
        reason.startsWith('network is down') ||
        reason.startsWith('no route to host')) {
      return networkUnavailable;
    }
    if (reason.startsWith('connection reset') ||
        reason.startsWith('connection closed') ||
        reason.startsWith('broken pipe')) {
      return connectionClosed;
    }
    return null;
  }
}

class NetworkFailure extends Failure {
  const new(super.message, {required this.type, this.statusCode});
  new fromType(this.type, {this.statusCode}) : super(type.code);
  final NetworkFailureType type;
  final int? statusCode;

  @override
  List<Object?> get props => [message, type, statusCode];
}
