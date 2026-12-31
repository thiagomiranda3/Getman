// Classify native transport causes without retaining their addresses, paths,
// error strings or raw OS messages. Unrecognized socket errors stay generic.
import 'dart:io';

import 'package:getman/core/error/failures.dart';

NetworkFailureType? transportFailure(
  Object? error, {
  required bool connecting,
}) {
  if (error is TlsException) {
    if (error.message.startsWith('Client certificate load failed')) {
      return NetworkFailureType.clientCertificate;
    }
    if (error is CertificateException ||
        error.message.contains('CERTIFICATE_VERIFY_FAILED') ||
        (error.osError?.message.contains('CERTIFICATE_VERIFY_FAILED') ??
            false)) {
      return NetworkFailureType.badCertificate;
    }
    return NetworkFailureType.tlsHandshake;
  }
  if (error is HttpException) {
    return error.message.startsWith('Connection closed')
        ? NetworkFailureType.connectionClosed
        : NetworkFailureType.badResponse;
  }
  if (error is! SocketException) return null;
  for (final message in [error.message, error.osError?.message]) {
    if (message == null) continue;
    final type = NetworkFailureType.socketReason(message);
    if (type != null) return type;
  }
  return NetworkFailureType.connectionError;
}
