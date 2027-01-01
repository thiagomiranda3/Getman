// Real HTTP serialization and redirect handling with an in-memory adapter.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/network_config.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/core/utils/request_variable_resolver.dart';
import 'package:getman/features/environments/data/models/environment_model.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/history/domain/usecases/history_usecases.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/tabs/data/repositories/tabs_repository_impl.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_persistence.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:mocktail/mocktail.dart';

class _Persistence extends Mock implements TabsPersistence;

class _History extends Mock implements AddToHistoryUseCase;

class _Settings extends Mock implements GetSettingsUseCase;

class _Capture implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  String? location;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final next = location;
    location = null;
    if (next != null) {
      return ResponseBody.fromString(
        '',
        307,
        headers: {
          'location': [next],
        },
      );
    }
    return ResponseBody.fromString(
      options.headers['X-Test'].toString(),
      200,
      headers: {
        'content-type': ['text/plain'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  const origin = 'https://a.test';
  const literal = 'dummy+key';
  final credential = RestrictedSecret(
    value: literal,
    destinations: const ['https://A.TEST:443/'],
  );
  final env = EnvironmentEntity(
    name: 'Test',
    variables: const {'outer': '{{inner}}', 'inner': '{{token}}'},
    restricted: {'token': credential},
  );
  final snapshot = RequestVariableResolver.snapshotFor(
    environments: [env],
    activeEnvironmentId: env.id,
    collections: const [],
    collectionNodeId: null,
  );
  late SendRequestUseCase send;
  late _Capture capture;
  late NetworkService network;
  late _History history;
  setUpAll(
    () => registerFallbackValue(const HttpRequestConfigEntity(id: 'fallback')),
  );
  setUp(() {
    final dio = NetworkService.buildDio();
    capture = _Capture();
    dio.httpClientAdapter = capture;
    addTearDown(dio.close);
    network = NetworkService(dio: dio);
    final settings = _Settings();
    when(settings.call).thenAnswer((_) async => const SettingsEntity());
    history = _History();
    when(() => history(any(), any())).thenAnswer((_) async {});
    send = SendRequestUseCase(
      tabsRepository: TabsRepositoryImpl(
        networkService: network,
        persistence: _Persistence(),
      ),
      addToHistoryUseCase: history,
      getSettingsUseCase: settings.call,
    );
  });
  const config = HttpRequestConfigEntity(
    id: 'req',
    url: '$origin/start',
    headers: {'X-Test': '{{outer}}'},
  );
  test(
    'only serializer receives bound values, even after storage round trip',
    () {
      final copy = EnvironmentModel.fromEntity(env).toEntity();
      expect(copy, env);
      expect(copy.variables.containsKey('token'), isFalse);
      expect(snapshot.environmentVariables['token'], '***');
      expect(
        EnvironmentResolver.resolve('{{outer}}', snapshot.resolved),
        '***',
      );
      expect(snapshot.restricted.toString(), isNot(contains(literal)));
      for (final invalid in [
        'http://a.test',
        'https://a.test/path',
        'https://a.test:0',
        'https://a.test:65536',
        'https://a.test?query',
        'https://*.test',
        'https://x@a.test',
        'https://a.test#fragment',
      ]) {
        expect(
          () => RestrictedSecret.parseDestination(invalid),
          throwsFormatException,
        );
      }
    },
  );
  test('same origin redirects are allowed and echoes stay private', () async {
    capture.location = '/next';
    final handle = NetworkCancelHandle();
    final result = await send(
      config: config,
      envVars: snapshot.resolved,
      restricted: snapshot.restricted,
      cancelHandle: handle,
    );
    expect(capture.requests, hasLength(2));
    expect(capture.requests.last.headers['X-Test'], literal);
    expect(result.body, '***');
    expect(handle.inspection, isNull);
    expect(handle.secretDestinations, isNull);
    final saved =
        verify(() => history(captureAny(), any())).captured.single
            as HttpRequestConfigEntity;
    expect(saved.headers, config.headers);
    expect(saved.responseBody, isNot(contains(literal)));
  });
  test('rejects an unapproved first hop and a disallowed redirect', () async {
    for (final url in [
      'https://b.test',
      'http://a.test',
      'https://a.test:8443',
    ]) {
      capture.requests.clear();
      await expectLater(
        send(
          config: config.copyWith(url: url),
          envVars: snapshot.resolved,
          restricted: snapshot.restricted,
        ),
        throwsA(isA<NetworkFailure>()),
      );
      expect(capture.requests, isEmpty);
      capture.location = url;
      await expectLater(
        send(
          config: config,
          envVars: snapshot.resolved,
          restricted: snapshot.restricted,
        ),
        throwsA(isA<NetworkFailure>()),
      );
      expect(capture.requests, hasLength(1));
    }
    verifyNever(() => history(any(), any()));
  });
  test('TLS verification and approved origins are both required', () async {
    network.applyConfig(const NetworkConfig(verifySsl: false));
    await expectLater(
      send(
        config: config,
        envVars: snapshot.resolved,
        restricted: snapshot.restricted,
      ),
      throwsA(isA<NetworkFailure>()),
    );
    expect(capture.requests, isEmpty);
  });
  test(
    'transformed secrets inherit the same destination and echo policy',
    () async {
      final encoded = config.copyWith(
        headers: const {'X-Test': r'{{$base64:outer}}'},
      );
      final response = await send(
        config: encoded,
        envVars: snapshot.resolved,
        restricted: snapshot.restricted,
      );
      expect(
        capture.requests.single.headers['X-Test'],
        base64Encode(utf8.encode(literal)),
      );
      expect(response.body, '***');
      await expectLater(
        send(
          config: encoded.copyWith(url: 'https://b.test'),
          envVars: snapshot.resolved,
          restricted: snapshot.restricted,
        ),
        throwsA(isA<NetworkFailure>()),
      );
      expect(capture.requests, hasLength(1));
    },
  );
  test(
    'unreferenced restricted secrets do not constrain ordinary requests',
    () async {
      await send(
        config: config.copyWith(
          url: 'http://other.test',
          headers: const {'X-Test': 'safe'},
        ),
        envVars: snapshot.resolved,
        restricted: snapshot.restricted,
      );
      expect(capture.requests.single.headers['X-Test'], 'safe');
    },
  );

  test(
    'a transformed alias with dynamic parts is masked after serialization',
    () async {
      final response = await send(
        config: config.copyWith(
          headers: const {'X-Test': r'{{$base64:mixed}}'},
        ),
        envVars: {...snapshot.resolved, 'mixed': r'{{token}}:{{$guid}}'},
        restricted: snapshot.restricted,
      );
      final value = capture.requests.single.headers['X-Test'] as String;
      expect(utf8.decode(base64Decode(value)), startsWith('$literal:'));
      expect(response.body, '***');
    },
  );
  test('multiple bindings require a common origin', () async {
    await expectLater(
      send(
        config: config.copyWith(
          headers: const {'X-Test': '{{token}} {{other}}'},
        ),
        envVars: {...snapshot.resolved, 'other': '***'},
        restricted: {
          ...snapshot.restricted,
          'other': RestrictedSecret(
            value: 'other-value',
            destinations: const ['https://b.test'],
          ),
        },
      ),
      throwsA(isA<NetworkFailure>()),
    );
    expect(capture.requests, isEmpty);
  });
}
