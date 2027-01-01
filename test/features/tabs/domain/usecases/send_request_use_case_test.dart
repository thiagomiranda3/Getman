import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/features/history/domain/usecases/history_usecases.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsRepository extends Mock implements TabsRepository;

class MockAddToHistoryUseCase extends Mock implements AddToHistoryUseCase;

class MockGetSettingsUseCase extends Mock implements GetSettingsUseCase;

class _FakeConfig extends Fake implements HttpRequestConfigEntity;

class _Variables extends MapView<String, String> {
  new(super.map);

  int scans = 0;
  @override
  Iterable<String> get values {
    scans++;
    return super.values;
  }
}

void main() {
  late MockTabsRepository repository;
  late MockAddToHistoryUseCase addToHistory;
  late MockGetSettingsUseCase getSettings;
  late SendRequestUseCase useCase;

  const config = HttpRequestConfigEntity(
    id: 'c1',
    method: 'POST',
    url: 'https://{{host}}/login',
    body: '{"user":"{{user}}"}',
  );
  const envVars = {'host': 'api.dev', 'user': 'thiago'};
  const response = HttpResponseEntity(
    statusCode: 201,
    body: '{"token":"x"}',
    headers: {'content-type': 'application/json'},
    durationMs: 12,
  );

  setUpAll(() {
    registerFallbackValue(_FakeConfig());
  });

  setUp(() {
    repository = MockTabsRepository();
    addToHistory = MockAddToHistoryUseCase();
    getSettings = MockGetSettingsUseCase();
    useCase = SendRequestUseCase(
      tabsRepository: repository,
      addToHistoryUseCase: addToHistory,
      getSettingsUseCase: getSettings.call,
    );
    when(() => getSettings.call())
        .thenAnswer((_) async => const SettingsEntity());
    when(() => addToHistory.call(any(), any())).thenAnswer((_) async {});
  });

  void stubSendSuccess([HttpResponseEntity received = response]) {
    when(
      () => repository.sendRequest(
        any(),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).thenAnswer((_) async => received);
  }

  test('a small template checks only reachable values for prompts', () async {
    stubSendSuccess();
    final variables = _Variables({
      'host': 'example.invalid',
      'user': '{{name}}',
      'name': 'sample',
      'other': 'a' * 65536,
    });
    await useCase(config: config, envVars: variables);
    expect(variables.scans, 0);
  });

  test('a large repeated input still prompts once through an alias', () async {
    stubSendSuccess();
    final prompts = <String>[];
    await useCase(
      config: config.copyWith(body: "${'{{x}}' * 10000}{{field}}{{field}}"),
      envVars: const {'x': 'row', 'field': r'{{$prompt:Name}}'},
      prompt: (label, _) async {
        prompts.add(label);
        return 'sample';
      },
    );
    expect(prompts, ['Name']);
  });

  test(
    'prompt names resolve once per dispatch and skip disabled rows',
    () async {
      final prompts = <String>[];
      final request = config.copyWith(
        body: r'{"one":"{{$prompt:OTP}}","two":"{{nested}}"}',
        headers: const {'ignored': r'{{$prompt:disabled}}'},
        disabledHeaderKeys: const {'ignored'},
      );
      when(() => getSettings.call()).thenAnswer(
        (_) async => const SettingsEntity(saveResponseInHistory: true),
      );
      when(
        () => repository.sendRequest(
          request,
          envVars: any(named: 'envVars'),
          cancelHandle: any(named: 'cancelHandle'),
        ),
      ).thenAnswer((call) async {
        final vars = call.namedArguments[#envVars]! as Map<String, String>;
        expect(vars[r'$prompt:OTP'], '54321');
        return response.copyWithBody('echo 54321');
      });
      for (var i = 0; i < 2; i++) {
        final result = await useCase(
          prompt: (name, host) async {
            prompts.add('$name@$host');
            return '54321';
          },
          config: request,
          envVars: {...envVars, 'nested': r'{{$prompt:OTP}}'},
        );
        expect(result.body, 'echo ***');
      }
      expect(prompts, ['OTP@api.dev', 'OTP@api.dev']);
      final records = verify(() => addToHistory.call(captureAny(), any()))
          .captured;
      for (final item in records.cast<HttpRequestConfigEntity>()) {
        expect(item.body, request.body);
        expect(item.responseBody, 'echo ***');
      }
    },
  );

  test('dismissing a prompt cancels before network and history', () async {
    await expectLater(
      useCase(
        config: config.copyWith(body: r'{{$prompt:code}}'),
        prompt: (_, _) async => null,
      ),
      throwsA(
        isA<NetworkFailure>().having(
          (e) => e.type,
          'reason',
          NetworkFailureType.cancelled,
        ),
      ),
    );
    verifyZeroInteractions(repository);
    verifyZeroInteractions(addToHistory);
  });

  test('returns the repository response and records history', () async {
    stubSendSuccess();

    final result = await useCase(config: config, envVars: envVars);

    expect(result, response);
    verify(() => addToHistory.call(any(), any())).called(1);
  });

  test('records the TEMPLATED config — env vars must never be resolved into '
      'history', () async {
    stubSendSuccess();

    await useCase(config: config, envVars: envVars);

    final recorded =
        verify(() => addToHistory.call(captureAny(), any())).captured.single
            as HttpRequestConfigEntity;
    expect(
      recorded.url,
      'https://{{host}}/login',
      reason:
          're-sending a history entry under a different environment must '
          'work',
    );
    expect(recorded.body, '{"user":"{{user}}"}');
  });

  test('respects historyLimit from settings', () async {
    stubSendSuccess();
    when(() => getSettings.call())
        .thenAnswer((_) async => const SettingsEntity(historyLimit: 7));

    await useCase(config: config, envVars: envVars);

    verify(() => addToHistory.call(any(), 7)).called(1);
  });

  test(
    'snapshots the response into history only when saveResponseInHistory is on',
    () async {
      stubSendSuccess();
      when(() => getSettings.call()).thenAnswer(
        (_) async => const SettingsEntity(saveResponseInHistory: true),
      );

      await useCase(config: config, envVars: envVars);

      final recorded =
          verify(() => addToHistory.call(captureAny(), any())).captured.single
              as HttpRequestConfigEntity;
      expect(recorded.statusCode, 201);
      expect(recorded.responseBody, '{"token":"x"}');
    },
  );

  test(
    'omits the response snapshot when saveResponseInHistory is off',
    () async {
      stubSendSuccess();

      await useCase(config: config, envVars: envVars);

      final recorded =
          verify(() => addToHistory.call(captureAny(), any())).captured.single
              as HttpRequestConfigEntity;
      expect(recorded.statusCode, isNull);
      expect(recorded.responseBody, isNull);
    },
  );

  group('stale response columns (privacy)', () {
    // A config opened from an older history entry still carries THAT entry's
    // response columns. With the toggle OFF they must be STRIPPED, not
    // copied through — otherwise the new history row leaks the old response
    // body and shows a stale status chip as this send's result.
    const staleConfig = HttpRequestConfigEntity(
      id: 'c1',
      method: 'POST',
      url: 'https://{{host}}/login',
      body: '{"user":"{{user}}"}',
      responseBody: '{"secret":"OLD-RESPONSE"}',
      responseHeaders: {'x-stale': 'yes'},
      statusCode: 500,
      durationMs: 999,
    );

    test(
      'toggle OFF clears stale columns from the recorded config (success)',
      () async {
        stubSendSuccess();

        await useCase(config: staleConfig, envVars: envVars);

        final recorded =
            verify(() => addToHistory.call(captureAny(), any())).captured.single
                as HttpRequestConfigEntity;
        expect(
          recorded.responseBody,
          isNull,
          reason:
              'the user turned the toggle off precisely to keep response '
              'data out of history',
        );
        expect(recorded.responseHeaders, isNull);
        expect(recorded.statusCode, isNull);
        expect(recorded.durationMs, isNull);
      },
    );

    test(
      'toggle OFF clears stale columns from the recorded config (failure)',
      () async {
        when(
          () => repository.sendRequest(
            any(),
            envVars: any(named: 'envVars'),
            cancelHandle: any(named: 'cancelHandle'),
          ),
        ).thenThrow(
          const NetworkFailure(
            'boom',
            type: NetworkFailureType.connectionError,
          ),
        );

        await expectLater(
          () => useCase(config: staleConfig, envVars: envVars),
          throwsA(isA<NetworkFailure>()),
        );

        final recorded =
            verify(() => addToHistory.call(captureAny(), any())).captured.single
                as HttpRequestConfigEntity;
        expect(recorded.responseBody, isNull);
        expect(recorded.responseHeaders, isNull);
        expect(recorded.statusCode, isNull);
        expect(recorded.durationMs, isNull);
      },
    );

    test(
      "toggle ON replaces stale columns with this send's response",
      () async {
        stubSendSuccess();
        when(() => getSettings.call()).thenAnswer(
          (_) async => const SettingsEntity(saveResponseInHistory: true),
        );

        await useCase(config: staleConfig, envVars: envVars);

        final recorded =
            verify(() => addToHistory.call(captureAny(), any())).captured.single
                as HttpRequestConfigEntity;
        expect(recorded.responseBody, '{"token":"x"}');
        expect(recorded.responseHeaders, {'content-type': 'application/json'});
        expect(recorded.statusCode, 201);
        expect(recorded.durationMs, 12);
      },
    );
  });

  test('records failed requests and rethrows', () async {
    when(
      () => repository.sendRequest(
        any(),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).thenThrow(
      const NetworkFailure('boom', type: NetworkFailureType.connectionError),
    );

    await expectLater(
      () => useCase(config: config, envVars: envVars),
      throwsA(isA<NetworkFailure>()),
    );
    verify(() => addToHistory.call(any(), any())).called(1);
  });

  test('records failed requests with saveResponseInHistory on '
      '(typed empty headers)', () async {
    // Regression: on the failure path `response` is null, so the recorded
    // config gets an empty header map. The fallback must be typed
    // (`Map<String, String>`) or copyWith's cast throws and history is
    // dropped.
    when(
      () => repository.sendRequest(
        any(),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).thenThrow(
      const NetworkFailure(
        'boom',
        type: NetworkFailureType.connectionError,
        statusCode: 500,
      ),
    );
    when(() => getSettings.call()).thenAnswer(
      (_) async => const SettingsEntity(saveResponseInHistory: true),
    );

    await expectLater(
      () => useCase(config: config, envVars: envVars),
      throwsA(isA<NetworkFailure>()),
    );

    final recorded =
        verify(() => addToHistory.call(captureAny(), any())).captured.single
            as HttpRequestConfigEntity;
    expect(recorded.statusCode, 500);
    // This is an exception with a status code, not a server body.
    expect(recorded.responseBody, 'CONNECTION_ERROR');
    expect(recorded.responseHeaders, isEmpty);
  });

  test(
    'local failures keep request details out of saved diagnostics',
    () async {
      when(
        () => repository.sendRequest(
          any(),
          envVars: any(named: 'envVars'),
          cancelHandle: any(named: 'cancelHandle'),
        ),
      ).thenThrow(
        const NetworkFailure(
          'https://private.invalid/?token=secret',
          type: NetworkFailureType.receiveTimeout,
        ),
      );
      when(() => getSettings.call()).thenAnswer(
        (_) async => const SettingsEntity(saveResponseInHistory: true),
      );
      await expectLater(
        useCase(config: config, envVars: envVars),
        throwsA(isA<NetworkFailure>()),
      );
      final saved =
          verify(() => addToHistory.call(captureAny(), any())).captured.single
              as HttpRequestConfigEntity;
      expect(saved.statusCode, 0);
      expect(saved.responseBody, 'RECEIVE_TIMEOUT');
    },
  );

  test('does NOT record cancelled requests', () async {
    when(
      () => repository.sendRequest(
        any(),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).thenThrow(
      const NetworkFailure('cancelled', type: NetworkFailureType.cancelled),
    );

    await expectLater(
      () => useCase(config: config, envVars: envVars),
      throwsA(isA<NetworkFailure>()),
    );
    verifyNever(() => addToHistory.call(any(), any()));
  });

  test('submit the write before returning without waiting for disk', () async {
    stubSendSuccess();
    final slow = Completer<void>();
    final submitted = Completer<void>();
    when(() => addToHistory.call(any(), any())).thenAnswer((_) {
      submitted.complete();
      return slow.future;
    });
    HttpResponseEntity? received;
    final result = useCase(config: config, envVars: envVars).then((value) {
      received = value;
    });
    await submitted.future;
    await pumpEventQueue();
    final visible = received;
    slow.complete();
    await result;
    expect(visible, response);
    verify(() => addToHistory.call(any(), any())).called(1);
  });

  test(
    'an unavailable notice never corrupts an HTTP result or replays a send',
    () async {
      stubSendSuccess();
      var notices = 0;
      final action = SendRequestUseCase(
        tabsRepository: repository,
        addToHistoryUseCase: addToHistory,
        getSettingsUseCase: getSettings.call,
        onHistoryFailure: () {
          notices++;
          throw StateError('closed');
        },
      );
      when(() => addToHistory.call(any(), any()))
          .thenThrow(StateError('private path'));
      expect(await action(config: config, envVars: envVars), response);
      await pumpEventQueue();
      expect(notices, 1);
      verify(
        () => repository.sendRequest(
          any(),
          envVars: any(named: 'envVars'),
          cancelHandle: any(named: 'cancelHandle'),
        ),
      ).called(1);
      verify(() => addToHistory.call(any(), any())).called(1);
    },
  );

  test('a history write failure never fails the request', () async {
    stubSendSuccess();
    when(() => addToHistory.call(any(), any()))
        .thenThrow(const PersistenceFailure('disk full'));

    final result = await useCase(config: config, envVars: envVars);

    expect(result, response);
  });

  test('a send excluded from history skips the preference lookup', () async {
    stubSendSuccess();
    expect(
      await useCase(config: config, canRecordHistory: () => false),
      response,
    );
    verifyNever(() => getSettings.call());
    verifyNever(() => addToHistory.call(any(), any()));
  });

  test('a failed initial permission lookup cannot enable recording '
      'the response', () async {
    stubSendSuccess();
    var reads = 0;
    when(() => getSettings.call()).thenAnswer((_) async {
      if (++reads == 1) throw const PersistenceFailure('Unavailable');
      return const SettingsEntity(saveResponseInHistory: true);
    });
    expect(await useCase(config: config), response);
    final saved =
        verify(() => addToHistory.call(captureAny(), any())).captured.single
            as HttpRequestConfigEntity;
    expect(saved.url, config.url);
    expect(saved.responseBody, isNull);
    expect(saved.statusCode, isNull);
  });

  group('response body cap (6c)', () {
    for (final media in [true, false]) {
      test('large opt-out keeps metadata and exactly-at-limit text, '
          'media=$media', () async {
        final received = media
            ? HttpResponseEntity(
                statusCode: 201,
                body: 'binary',
                bodyBytes: Uint8List(8),
                headers: const {'content-type': 'image/png'},
                durationMs: 10,
              )
            : response.copyWithBody('x' * kLargeResponseViewerChars);
        stubSendSuccess(received);
        when(() => getSettings.call()).thenAnswer(
          (_) async => const SettingsEntity(
            saveResponseInHistory: true,
            saveLargeResponsesInHistory: false,
          ),
        );
        expect(await useCase(config: config), same(received));
        final saved =
            verify(() => addToHistory.call(captureAny(), any())).captured.single
                as HttpRequestConfigEntity;
        expect(
          saved.responseBody,
          media ? kHistoryBodyNotKeptPlaceholder : received.body,
        );
        expect(saved.responseHeaders, received.headers);
        expect(saved.statusCode, received.statusCode);
        expect(saved.durationMs, received.durationMs);
      });
    }

    test('response body within limit is stored verbatim', () async {
      const smallBody = '{"ok":true}';
      when(
        () => repository.sendRequest(
          any(),
          envVars: any(named: 'envVars'),
          cancelHandle: any(named: 'cancelHandle'),
        ),
      ).thenAnswer(
        (_) async => const HttpResponseEntity(
          statusCode: 200,
          body: smallBody,
          headers: {},
          durationMs: 5,
        ),
      );
      when(() => getSettings.call()).thenAnswer(
        (_) async => const SettingsEntity(saveResponseInHistory: true),
      );

      await useCase(config: config, envVars: envVars);

      final recorded =
          verify(() => addToHistory.call(captureAny(), any())).captured.single
              as HttpRequestConfigEntity;
      expect(recorded.responseBody, smallBody);
    });

    test('response body over limit is replaced with the placeholder', () async {
      // Build a body that exceeds kMaxPersistedResponseBodyChars.
      final largeBody = 'x' * (kMaxPersistedResponseBodyChars + 1);
      when(
        () => repository.sendRequest(
          any(),
          envVars: any(named: 'envVars'),
          cancelHandle: any(named: 'cancelHandle'),
        ),
      ).thenAnswer(
        (_) async => HttpResponseEntity(
          statusCode: 200,
          body: largeBody,
          headers: const {},
          durationMs: 5,
        ),
      );
      when(() => getSettings.call()).thenAnswer(
        (_) async => const SettingsEntity(saveResponseInHistory: true),
      );

      await useCase(config: config, envVars: envVars);

      final recorded =
          verify(() => addToHistory.call(captureAny(), any())).captured.single
              as HttpRequestConfigEntity;
      expect(recorded.responseBody, kResponseBodyTooLargePlaceholder);
    });
  });
  test(
    'cancel during settings await prevents history write admission',
    () async {
      stubSendSuccess();
      final settingsPending = Completer<SettingsEntity>();
      final settingsStarted = Completer<void>();
      var reads = 0;
      when(() => getSettings.call()).thenAnswer((_) {
        if (++reads == 1) return Future.syncValue(const SettingsEntity());
        settingsStarted.complete();
        return settingsPending.future;
      });
      final handle = NetworkCancelHandle();
      final pending = useCase(config: config, cancelHandle: handle);
      await settingsStarted.future;
      handle.cancel();
      settingsPending.complete(const SettingsEntity());
      await pending;
      verifyNever(() => addToHistory.call(any(), any()));
    },
  );
}
