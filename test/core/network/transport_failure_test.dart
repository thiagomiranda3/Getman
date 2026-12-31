// Native socket details are useful for classification only. Request values
// embedded in exception text must never become response or history content.
@TestOn('vm')
library;

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/network_service.dart';

void main() {
  final service = NetworkService(dio: Dio());
  const private = 'https://private.invalid?key=secret';
  NetworkFailure failure(
    Object cause, {
    DioExceptionType type = DioExceptionType.connectionError,
  }) => service.mapDioException(
    DioException(
      requestOptions: RequestOptions(path: private),
      type: type,
      error: cause,
      message: 'Could not send $private',
    ),
  );

  test('native connection faults have safe, specific reasons', () {
    for (final (cause, code) in [
      (
        const SocketException('Failed host lookup: private.invalid'),
        'DNS_LOOKUP_FAILED',
      ),
      (const SocketException('Connection refused'), 'CONNECTION_REFUSED'),
      (
        const SocketException(
          'Connection failed',
          osError: OSError('Network is unreachable'),
        ),
        'NETWORK_UNREACHABLE',
      ),
      (const SocketException('Connection reset by peer'), 'CONNECTION_CLOSED'),
      (const SocketException(private), 'CONNECTION_ERROR'),
    ]) {
      expect(failure(cause).message, code);
    }
  });
  test('unknown Dio causes can still identify a TLS failure', () {
    expect(
      failure(
        const HandshakeException('CERTIFICATE_VERIFY_FAILED $private'),
        type: DioExceptionType.unknown,
      ).message,
      'TLS_CERTIFICATE',
    );
    expect(
      failure(
        const HandshakeException('Handshake error $private'),
        type: DioExceptionType.unknown,
      ).message,
      'TLS_HANDSHAKE',
    );
    expect(
      failure(StateError(private), type: DioExceptionType.unknown).message,
      'REQUEST_FAILED',
    );
  });
  test('Dio timeout phases and cancellation win over nested causes', () {
    for (final (type, code) in [
      (DioExceptionType.connectionTimeout, 'CONNECT_TIMEOUT'),
      (DioExceptionType.sendTimeout, 'SEND_TIMEOUT'),
      (DioExceptionType.receiveTimeout, 'RECEIVE_TIMEOUT'),
      (DioExceptionType.badCertificate, 'TLS_CERTIFICATE'),
    ]) {
      expect(failure(const SocketException(private), type: type).message, code);
    }
    expect(
      failure(
        const SocketException(private),
        type: DioExceptionType.cancel,
      ).type,
      NetworkFailureType.cancelled,
    );
  });
}
