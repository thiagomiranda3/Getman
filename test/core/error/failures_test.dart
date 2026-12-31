import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/failures.dart';

void main() {
  group('PersistenceFailure', () {
    test('equal for the same message (Equatable props)', () {
      expect(
        const PersistenceFailure('disk full'),
        const PersistenceFailure('disk full'),
      );
    });

    test('not equal for different messages', () {
      expect(
        const PersistenceFailure('disk full'),
        isNot(const PersistenceFailure('corrupt box')),
      );
    });

    test('is an Exception so it can cross a throw boundary', () {
      expect(const PersistenceFailure('x'), isA<Exception>());
    });
  });

  group('NetworkFailure', () {
    test('diagnostic codes round-trip and legacy text stays private', () {
      for (final type in NetworkFailureType.values) {
        expect(NetworkFailureType.fromStored(type.code), type);
      }
      for (final (body, type) in [
        ('Connection refused', NetworkFailureType.connectionRefused),
        ('Connection failed', NetworkFailureType.connectionError),
        ('Bad response', NetworkFailureType.badResponse),
        ('Bad certificate', NetworkFailureType.badCertificate),
        ('Send timeout', NetworkFailureType.sendTimeout),
        ('Receive timeout', NetworkFailureType.receiveTimeout),
        (
          'DioException [unknown]: null\nError: HandshakeException: failed',
          NetworkFailureType.tlsHandshake,
        ),
        (
          'TlsException: Client certificate load failed for private.invalid',
          NetworkFailureType.clientCertificate,
        ),
        ('Could not read file: /private/token', NetworkFailureType.fileRead),
        (
          'The request took longer than 0:00:30 to receive data.',
          NetworkFailureType.receiveTimeout,
        ),
        (
          'The request took longer than 0:00:30 to send data.',
          NetworkFailureType.sendTimeout,
        ),
        (
          'The request connection took longer than 0:01:00',
          NetworkFailureType.connectionTimeout,
        ),
        (
          'SocketException: Network is unreachable',
          NetworkFailureType.networkUnavailable,
        ),
        ('Unknown error https://secret.invalid', NetworkFailureType.unknown),
      ]) {
        expect(NetworkFailureType.fromStored(body), type);
      }
    });

    test('equal when message, type, and statusCode all match', () {
      expect(
        const NetworkFailure(
          'boom',
          type: NetworkFailureType.badResponse,
          statusCode: 500,
        ),
        const NetworkFailure(
          'boom',
          type: NetworkFailureType.badResponse,
          statusCode: 500,
        ),
      );
    });

    test('type participates in equality', () {
      expect(
        const NetworkFailure('boom', type: NetworkFailureType.sendTimeout),
        isNot(const NetworkFailure('boom', type: NetworkFailureType.cancelled)),
      );
    });

    test('statusCode participates in equality (null vs set)', () {
      expect(
        const NetworkFailure('boom', type: NetworkFailureType.badResponse),
        isNot(
          const NetworkFailure(
            'boom',
            type: NetworkFailureType.badResponse,
            statusCode: 404,
          ),
        ),
      );
    });

    test('statusCode defaults to null', () {
      const failure = NetworkFailure('boom', type: NetworkFailureType.unknown);
      expect(failure.statusCode, isNull);
      expect(failure.message, 'boom');
    });
  });
}
