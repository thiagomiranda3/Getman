// Exercise the real send pipeline, settings and history worker. Network,
// pre-request runtime and failed preference writes are simulated.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/di/injection_container.dart' as di;
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/features/history/domain/repositories/history_repository.dart';
import 'package:getman/features/history/domain/usecases/history_usecases.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/scripting/domain/entities/script_input.dart';
import 'package:getman/features/scripting/domain/entities/script_limits.dart';
import 'package:getman/features/scripting/domain/entities/script_output.dart';
import 'package:getman/features/scripting/domain/logic/script_cancellation.dart';
import 'package:getman/features/scripting/domain/repositories/script_runtime_repository.dart';
import 'package:getman/features/scripting/domain/repositories/script_trust_repository.dart';
import 'package:getman/features/settings/data/models/settings_model.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';
import 'package:getman/features/tabs/domain/usecases/execute_request_use_case.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:hive_ce/hive.dart';

class _SlowHistory extends Fake implements AddToHistoryUseCase {
  final started = Completer<void>();
  final write = Completer<void>();
  int calls = 0;

  @override
  Future<void> call(HttpRequestConfigEntity config, int limit) {
    calls++;
    started.complete();
    return write.future;
  }
}

class _FailingSave extends Fake implements SaveSettingsUseCase {
  @override
  Future<void> call(SettingsEntity settings) async {
    throw const PersistenceFailure('Preferences unavailable');
  }
}

class _Script extends Fake implements ScriptRuntimeRepository {
  final started = Completer<void>();
  final reply = Completer<ScriptOutput>();

  @override
  Future<ScriptOutput> execute(
    ScriptInput input, {
    required ScriptCancellation cancellation,
    ScriptLimits limits = const ScriptLimits(),
  }) {
    started.complete();
    return reply.future;
  }
}

class _Network extends Fake implements NetworkService {
  Completer<void> started = Completer<void>();
  Completer<HttpResponseEntity> reply = Completer<HttpResponseEntity>();
  int calls = 0;

  void nextRequest() {
    started = Completer<void>();
    reply = Completer<HttpResponseEntity>();
  }

  @override
  Future<HttpResponseEntity> request({
    required String url,
    required String method,
    Map<String, dynamic>? queryParameters,
    Object? data,
    Map<String, dynamic>? headers,
    NetworkCancelHandle? cancelHandle,
  }) {
    calls++;
    if (!started.isCompleted) started.complete();
    return reply.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const request = HttpRequestConfigEntity(
    id: 'request',
    url: 'https://{{host}}/account',
    responseBody: 'previous',
    responseHeaders: {'old': 'previous'},
    statusCode: 401,
    durationMs: 12,
  );
  const response = HttpResponseEntity(
    statusCode: 201,
    body: 'new response',
    headers: {'x-test': 'new header'},
    durationMs: 22,
  );
  const initial = SettingsEntity(saveResponseInHistory: true);
  late _Network network;
  late SettingsBloc settings;
  late HistoryRepository history;
  late Directory temp;

  Future<void> boot([SettingsEntity saved = initial]) async {
    await di.initSettings(storageDirectoryOverride: temp.path);
    await Hive.box<SettingsModel>(HiveBoxes.settings)
        .put('current', SettingsModel.fromEntity(saved));
    await di.initServices(saved);
    network = _Network();
    di.sl
      ..pushNewScope()
      ..registerSingleton<SaveSettingsUseCase>(_FailingSave())
      ..registerSingleton<NetworkService>(network);
    settings = di.sl<SettingsBloc>();
    history = di.sl<HistoryRepository>();
    addTearDown(settings.close);
  }

  Future<void> changed(List<SettingsEvent> events) async {
    events.forEach(settings.add);
    await expectLater(
      settings.flushPendingSaves(),
      throwsA(isA<PersistenceFailure>()),
    );
    expect(settings.state.saveFailed, isTrue);
  }

  Future<HttpResponseEntity> send([HttpRequestConfigEntity config = request]) =>
      di.sl<SendRequestUseCase>()(
        config: config,
        envVars: const {'host': 'local.invalid'},
      );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('getman_history_settings');
  });
  tearDown(() async {
    await di.reset();
    await temp.delete(recursive: true);
  });

  test(
    'a slow history append cannot hold a completed POST behind Cancel',
    () async {
      await boot();
      final slow = _SlowHistory();
      di.sl.registerSingleton<AddToHistoryUseCase>(slow);
      final tabs = di.sl<TabsBloc>()..add(const LoadTabs());
      addTearDown(tabs.close);
      final loaded = await tabs.stream.firstWhere((s) => s.activeTab != null);
      final id = loaded.activeTab!.tabId;
      tabs.add(
        UpdateTab(
          loaded.activeTab!.copyWith(
            config: request.copyWith(
              method: 'POST',
              url: 'https://local.invalid/item',
            ),
          ),
        ),
      );
      await pumpEventQueue();
      tabs.add(SendRequest(tabId: id));
      await network.started.future;
      network.reply.complete(response);
      await slow.started.future;
      await pumpEventQueue();
      final beforeWrite = tabs.state.activeTab!;
      tabs.add(CancelRequest(id));
      await pumpEventQueue();
      slow.write.completeError(StateError('sensitive disk path /internal'));
      await pumpEventQueue();
      expect(beforeWrite.response, response);
      expect(beforeWrite.isSending, isFalse);
      expect(tabs.state.activeTab!.response, response);
      expect(tabs.state.activeTab!.responseHistory, hasLength(1));
      final historyBloc = di.sl<HistoryBloc>();
      addTearDown(historyBloc.close);
      expect(historyBloc.state.writeUnconfirmed, isTrue);
      expect(historyBloc.state.watchFailed, isFalse);
      expect(slow.calls, 1);
      expect(network.calls, 1);
    },
  );

  test('failed opt-out during HTTP drops old and new response data and '
      'applies the live history limit', () async {
    await boot();
    await history.addToHistory(request.copyWith(url: 'https://older.test'), 2);
    final pending = send();
    await network.started.future;
    await changed(const [
      UpdateSaveResponseInHistory(save: false),
      UpdateHistoryLimit(1),
    ]);
    expect(await di.sl<GetSettingsUseCase>()(), initial);
    network.reply.complete(response);
    expect(await pending, response);
    final records = await history.watchHistory().first;
    final saved = records.firstWhere((row) => row.url == request.url);
    expect(saved.responseBody, isNull);
    expect(saved.responseHeaders, isNull);
    expect(saved.statusCode, isNull);
    expect(saved.durationMs, isNull);
    expect(records, hasLength(1));
    expect(network.calls, 1);
  });

  test('a new opt-in applies to the next send even while settings '
      'cannot be saved', () async {
    await boot(const SettingsEntity());
    final first = send();
    await network.started.future;
    await changed(const [UpdateSaveResponseInHistory(save: true)]);
    network.reply.complete(response);
    await first;
    expect((await history.watchHistory().first).single.responseBody, isNull);
    await send();
    final saved = (await history.watchHistory().first).single;
    expect(saved.responseBody, response.body);
    expect(saved.responseHeaders, response.headers);
    expect(network.calls, 2);
  });

  test('a late reply cannot reuse a smaller history limit or a more '
      'permissive setting from an overlapping send', () async {
    await boot(const SettingsEntity(historyLimit: 1));
    final pending = send();
    final lateReply = network.reply;
    await network.started.future;
    await changed(const [
      UpdateHistoryLimit(2),
      UpdateSaveResponseInHistory(save: true),
    ]);

    final newer = request.copyWith(url: 'https://{{host}}/newer');
    network.nextRequest();
    network.reply.complete(response);
    await send(newer);
    lateReply.complete(response);
    expect(await pending, response);

    final records = await history.watchHistory().first;
    expect(records, hasLength(2));
    expect(
      records.singleWhere((r) => r.url == request.url).responseBody,
      isNull,
    );
    expect(
      records.singleWhere((r) => r.url == newer.url).responseBody,
      response.body,
    );
  });

  test('opting in during a pre-request script cannot grant permission '
      'to the pending send', () async {
    await boot(const SettingsEntity());
    final script = _Script();
    di.sl.registerSingleton<ScriptRuntimeRepository>(script);
    const scripts = RequestScripts(preRequest: '// prepare');
    await di.sl<ScriptTrustRepository>().trust(request.id, scripts);
    final pending = di.sl<ExecuteRequestUseCase>()(
      executionId: 'test',
      tabId: 'tab',
      config: request.copyWith(scripts: scripts),
      variables: ScriptVariableSnapshot(
        environmentVariables: const {'host': 'local.invalid'},
      ),
      cancellation: ScriptCancellation(),
    );
    await script.started.future;
    await changed(const [UpdateSaveResponseInHistory(save: true)]);
    script.reply.complete(ScriptOutput());
    network.reply.complete(response);
    expect((await pending).response, response);
    expect((await history.watchHistory().first).single.responseBody, isNull);
  });

  for (final atStart in [true, false]) {
    test('large body opt-out at dispatch or completion protects both '
        'histories, initially enabled=$atStart', () async {
      await boot(initial.copyWith(saveLargeResponsesInHistory: atStart));
      final tabs = di.sl<TabsBloc>()..add(const LoadTabs());
      addTearDown(tabs.close);
      final loaded = await tabs.stream.firstWhere((s) => s.activeTab != null);
      final id = loaded.activeTab!.tabId;
      final large = response.copyWithBody(
        'x' * (kLargeResponseViewerChars + 1),
      );
      network.reply.complete(large);
      Future<void> run() {
        final done = tabs.stream.firstWhere(
          (s) => s.activeTab?.response != null && !s.activeTab!.isSending,
        );
        tabs.add(SendRequest(tabId: id, saveLargeResponsesInHistory: atStart));
        return done;
      }

      await run();
      // The next send supersedes a full large entry. Switch preference
      // once HTTP has begun, before it returns its body.
      network.nextRequest();
      final pending = run();
      await network.started.future;
      await changed([UpdateSaveLargeResponsesInHistory(value: !atStart)]);
      network.reply.complete(large);
      await pending;
      final tab = tabs.state.activeTab!;
      expect(tab.response!.body.length, large.body.length);
      expect(tab.responseHistory.first.response.body.length, large.body.length);
      expect(
        isResponseBodyPlaceholder(tab.responseHistory.last.response.body),
        isTrue,
      );
      final saved = (await history.watchHistory().first).single;
      expect(isResponseBodyPlaceholder(saved.responseBody), isTrue);
      expect(saved.statusCode, 201);
      expect(saved.durationMs, 22);
      expect(saved.responseHeaders, response.headers);
    });
  }

  for (final depth in [0, 5]) {
    test('an opt-out at either end of HTTP disables the timeline and '
        'keeps the displayed response, initial limit=$depth', () async {
      await boot(initial.copyWith(responseHistoryLimit: depth));
      final tabs = di.sl<TabsBloc>()..add(const LoadTabs());
      addTearDown(tabs.close);
      final loaded = await tabs.stream.firstWhere((s) => s.activeTab != null);
      tabs.add(
        SendRequest(
          tabId: loaded.activeTab!.tabId,
          responseHistoryLimit: depth,
        ),
      );
      await network.started.future;
      await changed([UpdateResponseHistoryLimit(depth == 0 ? 5 : 0)]);
      final done = tabs.stream.firstWhere((s) => s.activeTab?.response != null);
      network.reply.complete(response);
      final tab = (await done).activeTab!;
      expect(tab.response, response);
      expect(tab.responseHistory, isEmpty);
      expect(
        (await history.watchHistory().first).single.responseBody,
        response.body,
      );
    });
  }
}
