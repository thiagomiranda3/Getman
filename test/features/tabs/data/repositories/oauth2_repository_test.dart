// Loopback integration tests. The provider and callback run on ephemeral ports.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/oauth2_config.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/network/oauth_callback_io.dart';
import 'package:getman/features/tabs/data/datasources/tabs_local_data_source.dart';
import 'package:getman/features/tabs/data/repositories/oauth2_repository_impl.dart';
import 'package:getman/features/tabs/data/repositories/tabs_repository_impl.dart';
import 'package:mocktail/mocktail.dart';

class _Local extends Mock implements TabsLocalDataSource {}

void main() {
  late HttpServer server;
  late String base;
  late OAuth2Config config;
  late List<Map<String, String>> forms;
  late List<String?> auth;
  late List<String> paths;
  late DateTime clock;
  late OAuth2RepositoryImpl oauth;
  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    forms = [];
    paths = [];
    auth = [];
    clock = DateTime.utc(2026);
    config = OAuth2Config(
      clientId: 'client',
      clientSecret: 'a:b',
      scope: 'read write',
      tokenUrl: '$base/token',
    );
    oauth = OAuth2RepositoryImpl(now: () => clock);
    server.listen((req) async {
      paths.add(req.uri.toString());
      auth.add(req.headers.value('authorization'));
      final response = req.response;
      response.headers.contentType = ContentType.json;
      if (req.uri.path == '/token') {
        final body = await utf8.decoder.bind(req).join();
        forms.add(Uri.splitQueryString(body));
        response.write(
          jsonEncode({
            'access_token': 'access${forms.length}',
            'refresh_token': 'new${forms.length}',
            'expires_in': 60,
          }),
        );
      } else if (req.uri.path == '/redirect') {
        response.statusCode = 307;
        response.headers.set('location', '$base/token');
      } else {
        response.write('{}');
      }
      await response.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
  });
  test(
    'send resolves templates, authenticates once and rotates on expiry',
    () async {
      final repo = TabsRepositoryImpl(
        networkService: NetworkService(dio: NetworkService.buildDio()),
        oauth: oauth,
        localDataSource: _Local(),
      );
      final request = HttpRequestConfigEntity(
        id: 'a',
        url: '{{host}}/api?tag=a&tag=b',
        auth: {
          'type': 'oauth2',
          ...config.copyWith(clientSecret: '{{secret}}').toMap(),
        },
      );
      final variables = {'host': '127.0.0.1:${server.port}', 'secret': 'a:b'};
      Future<void> send() async {
        await repo.sendRequest(request, envVars: variables);
      }

      await send();
      await send();
      expect(paths, ['/token', '/api?tag=a&tag=b', '/api?tag=a&tag=b']);
      expect(auth, [
        'Basic ${base64.encode(utf8.encode('client:a%3Ab'))}',
        'Bearer access1',
        'Bearer access1',
      ]);
      expect(forms.single, {
        'grant_type': 'client_credentials',
        'scope': 'read write',
      });
      expect(request.auth.values, isNot(contains('access1')));
      for (var i = 1; i <= 2; i++) {
        clock = clock.add(const Duration(minutes: 1));
        await send();
        expect(forms.last, {
          'grant_type': 'refresh_token',
          'refresh_token': 'new$i',
        });
      }
      expect(auth.last, 'Bearer access3');
      await repo.sendRequest(
        request.copyWith(headers: {'authorization': 'explicit'}),
        envVars: variables,
      );
      expect(auth.last, 'explicit');
      expect(forms, hasLength(3));
    },
  );
  test('destination, credentials and clear invalidate cached tokens', () async {
    final other = config.copyWith(basic: false);
    await Future.wait([
      for (var i = 0; i < 3; i++) oauth.tokenFor('a', base, other),
    ]);
    expect(forms.single['client_secret'], 'a:b');
    expect(auth.single, isNull);
    await oauth.tokenFor('a', 'https://other.example', other);
    await oauth.tokenFor('a', base, other.copyWith(clientId: 'changed'));
    oauth.clear('a');
    await oauth.tokenFor('a', base, other);
    expect(forms, hasLength(4));
  });
  test(
    'rejects insecure providers and never follows a token redirect',
    () async {
      for (final endpoint in ['http://example.org/token', '$base/redirect']) {
        await expectLater(
          oauth.tokenFor('a', base, config.copyWith(tokenUrl: endpoint)),
          throwsA(isA<NetworkFailure>()),
        );
      }
      expect(paths, ['/redirect']);
    },
  );
  test(
    'PKCE challenge matches verifier and callback ignores wrong state',
    () async {
      final socket = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final redirect = 'http://127.0.0.1:${socket.port}/callback';
      await socket.close();
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      late Uri login;
      oauth = OAuth2RepositoryImpl(
        authorize: (uri, callback, cancel) {
          login = uri;
          return requestAuthorizationCode(
            uri,
            callback,
            cancel,
            openBrowser: (url) async {
              final state = url.queryParameters['state']!;
              for (final nonce in ['wrong', state]) {
                final req = await client.getUrl(
                  callback.replace(
                    queryParameters: {
                      'state': nonce,
                      'code': nonce == 'wrong' ? 'bad' : 'ok',
                    },
                  ),
                );
                final response = await req.close();
                await response.drain<void>();
                expect(response.statusCode, nonce == state ? 200 : 400);
              }
              return true;
            },
          );
        },
      );
      final pkce = config.copyWith(
        pkce: true,
        clientSecret: '',
        authorizationUrl: '$base/login',
        redirectUri: redirect,
      );
      expect(await oauth.tokenFor('a', base, pkce), 'access1');
      final form = forms.single;
      expect(form['code'], 'ok');
      expect(form['client_id'], 'client');
      expect(form['grant_type'], 'authorization_code');
      expect(form['redirect_uri'], redirect);
      expect(login.queryParameters['code_challenge_method'], 'S256');
      final digest = sha256.convert(ascii.encode(form['code_verifier']!));
      expect(
        login.queryParameters['code_challenge'],
        base64Url.encode(digest.bytes).replaceAll('=', ''),
      );
    },
  );
}
