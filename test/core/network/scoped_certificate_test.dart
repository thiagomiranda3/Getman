// Exact destination matching and a real local HTTP request through the
// scoped adapter. Dummy paths ensure a broken binding fails before any I/O.
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/client_certificate.dart';
import 'package:getman/core/network/dio_adapter_config_io.dart';
import 'package:getman/core/network/network_config.dart';
import 'package:getman/core/network/web_socket_connector_io.dart';
import 'package:getman/features/settings/data/models/settings_model.dart';

void main() {
  const a = ClientCertificate(
    authority: 'example.org:443',
    certificate: '/missing.pem',
    privateKey: '/missing.key',
  );
  final b = a.copyWith(
    authority: 'example.org:8443',
    certificate: '/other.pem',
  );
  test('normalizes exact TLS origins with explicit or implied 443', () {
    expect(ClientCertificate.normalize('Example.ORG'), a.authority);
    expect(ClientCertificate.normalize('[::1]:8443'), '[::1]:8443');
    for (final input in [
      '',
      '*',
      'x:65536',
      'host/path',
      'https://example.org',
      'login@host',
      'host:0',
    ]) {
      expect(ClientCertificate.normalize(input), isNull, reason: input);
    }
    expect(a.matches(Uri.parse('https://example.org:443/a')), isTrue);
    expect(a.matches(Uri.parse('wss://example.org')), isTrue);
    expect(a.matches(Uri.parse('http://example.org:443')), isFalse);
    expect(a.matches(Uri.parse('https://foo.example.org')), isFalse);
    expect(a.matches(Uri.parse('https://example.org:8443')), isFalse);
    expect(b.matches(Uri.parse('wss://example.org:8443')), isTrue);
  });

  test(
    'migrates unscoped files to the draft and persists scoped identities',
    () {
      final legacy = SettingsModel.fromJson({
        'clientCertPath': 'a',
        'clientKeyPath': 'b',
      }).toEntity();
      expect(legacy.clientCertificates, isEmpty);
      final settings = legacy.copyWith(clientCertificates: [a, b]);
      expect(
        SettingsModel.fromJson(SettingsModel.fromEntity(settings).toJson())
            .toEntity(),
        settings,
      );
      expect(
        legacy.toNetworkConfig().sameAdapterConfig(settings.toNetworkConfig()),
        isFalse,
      );
    },
  );

  test('HTTPS and WSS both refuse a broken matching certificate', () async {
    const config = NetworkConfig(clientCertificates: [a]);
    final dio = Dio();
    addTearDown(dio.close);
    configureHttpAdapter(
      dio,
      verifySsl: true,
      clientCertificates: config.clientCertificates,
    );
    await expectLater(
      dio.get<void>('https://example.org'),
      throwsA(
        isA<DioException>().having(
          (e) => e.toString(),
          'message',
          contains('Client certificate load failed'),
        ),
      ),
    );
    expect(
      () => connectWebSocketChannel(Uri.parse('wss://example.org'), {}, config),
      throwsA(
        isA<TlsException>().having(
          (e) => e.message,
          'message',
          isNot(contains(a.authority)),
        ),
      ),
    );
  });
}
