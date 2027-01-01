import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/request_inspection.dart';
import 'package:getman/features/history/domain/usecases/history_usecases.dart';
import 'package:getman/features/scripting/domain/entities/script_output.dart';
import 'package:getman/features/scripting/domain/entities/script_patch.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/execute_request_use_case.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tab_request_run.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/script_execution_harness.dart';

class _Repository extends Mock implements TabsRepository;

class _History extends Mock implements AddToHistoryUseCase;

class _Bloc extends TabsBloc {
  new({
    required super.repository,
    required super.sendRequestUseCase,
    required super.executeRequestUseCase,
    super.timelinePreferences,
  });
  final completions = <Completer<void>>[];
  final canceled = Completer<void>();
  @override
  void onDone(TabsEvent event, [Object? error, StackTrace? stackTrace]) {
    super.onDone(event, error, stackTrace);
    if (event is SendRequest && completions.isNotEmpty) {
      completions.removeAt(0).complete();
    }
    if (event is CancelRequest && !canceled.isCompleted) canceled.complete();
  }
}

void main() {
  const created = HttpResponseEntity(
    statusCode: 201,
    body: 'created',
    headers: {'Location': '/item'},
    durationMs: 4,
  );
  setUpAll(() {
    registerFallbackValue(const HttpRequestConfigEntity(id: 'fallback'));
    registerFallbackValue(
      const HttpRequestTabEntity(
        config: HttpRequestConfigEntity(id: 'fallback'),
        tabId: 'fallback',
      ),
    );
    registerFallbackValue(
      const PanelEntity(
        id: 'fallback',
        name: 'Panel',
        tabs: [],
        activeTabId: '',
      ),
    );
  });
  late ScriptExecutionHarness h;
  late _Repository repository;
  late _Bloc bloc;
  Future<void> load({
    String pre = 'before',
    String post = '',
    String method = 'GET',
    AddToHistoryUseCase? history,
    ReadTimelinePreferences? preferences,
  }) async {
    h = ScriptExecutionHarness();
    repository = _Repository();
    when(() => repository.putTab(any())).thenAnswer((_) async {});
    when(() => repository.putPanel(any())).thenAnswer((_) async {});
    when(() => repository.savePanelMeta(any(), any())).thenAnswer((_) async {});
    when(() => repository.deleteTabs(any())).thenAnswer((_) async {});
    when(() => repository.getPanels()).thenAnswer(
      (_) async => [
        PanelEntity(
          id: 'panel',
          name: 'Panel',
          tabs: [
            HttpRequestTabEntity(
              tabId: 'tab',
              config: HttpRequestConfigEntity(
                id: 'request',
                method: method,
                scripts: RequestScripts(preRequest: pre, postResponse: post),
              ),
            ),
          ],
          activeTabId: 'tab',
        ),
      ],
    );
    when(() => repository.getActivePanelId()).thenAnswer((_) async => 'panel');
    final send = history == null
        ? h.network
        : SendRequestUseCase(
            tabsRepository: repository,
            addToHistoryUseCase: history,
            getSettingsUseCase: () async =>
                const SettingsEntity(saveResponseInHistory: true),
          );
    bloc = _Bloc(
      repository: repository,
      sendRequestUseCase: send,
      executeRequestUseCase: history == null
          ? h.execute
          : ExecuteRequestUseCase(
              sendRequest: send,
              runtime: h.runtime,
              environments: h.environment,
              trust: h.trust,
              registry: h.registry,
            ),
      timelinePreferences: preferences,
    )..add(const LoadTabs());
    await bloc.stream.firstWhere((s) => !s.isLoading && s.tabs.isNotEmpty);
  }

  for (final close in [false, true]) {
    test(
      '${close ? 'reopening' : 'stopping'} during post keeps the 201 once',
      () async {
        final history = _History();
        final recorded = <HttpRequestConfigEntity>[];
        when(() => history(any(), any())).thenAnswer((call) async {
          recorded.add(
            call.positionalArguments.first as HttpRequestConfigEntity,
          );
        });
        await load(pre: '', post: 'after', method: 'POST', history: history);
        final inspection = RequestInspection();
        var sends = 0;
        when(
          () => repository.sendRequest(
            any(),
            envVars: any(named: 'envVars'),
            cancelHandle: any(named: 'cancelHandle'),
          ),
        ).thenAnswer((call) async {
          sends++;
          (call.namedArguments[#cancelHandle] as NetworkCancelHandle)
                  .inspection =
              inspection;
          return created;
        });
        final output = Completer<ScriptOutput>();
        final started = Completer<void>();
        h.runtime.run = (input) {
          started.complete();
          return output.future;
        };
        final done = Completer<void>();
        bloc.completions.add(done);
        bloc.add(
          SendRequest(
            tabId: 'tab',
            variables: ScriptVariableSnapshot(
              environmentId: 'env',
              environmentName: 'Test',
              secretKeys: const {'token'},
              environmentVariables: const {'token': 'private'},
            ),
          ),
        );
        await started.future;
        final pending = bloc.state.tabs.single;
        expect(pending.scriptExecutionPhase, ScriptExecutionPhase.postResponse);
        expect(pending.isSending, isTrue);
        expect(recorded.single.method, 'POST');
        expect(recorded.single.statusCode, 201);
        if (close) {
          bloc.add(const RemoveTab('tab'));
          await bloc.stream.firstWhere((s) => s.tabs.isEmpty);
          bloc.add(const ReopenClosedTab());
          await bloc.stream.firstWhere((s) => s.findTab('tab') != null);
        } else {
          bloc.add(const CancelRequest('tab'));
          await bloc.canceled.future;
        }
        final stopped = bloc.state.tabs.single;
        output.complete(
          ScriptOutput(
            environmentPatch: ScriptPatch(sets: const {'late': 'bad'}),
          ),
        );
        await done.future;
        await bloc.flushPendingSaves();
        await bloc.close();
        expect(stopped.response, same(created));
        expect(stopped.isSending, isFalse);
        expect(stopped.scriptExecutionPhase, ScriptExecutionPhase.idle);
        expect(stopped.scriptExecutionResult?.cancelled, isTrue);
        expect(stopped.scriptExecutionResult?.postResponseStopped, isTrue);
        expect(stopped.scriptExecutionResult?.response, same(created));
        expect(stopped.scriptSecretValues, contains('private'));
        expect(stopped.inspection, same(inspection));
        expect(stopped.responseOrigin?.environmentName, 'Test');
        expect(stopped.responseHistory.single.response, same(created));
        expect(stopped.responseHistory.single.origin, stopped.responseOrigin);
        expect(pending.response, same(created));
        expect(
          pending.responseHistory.single.id,
          stopped.responseHistory.single.id,
        );
        expect(bloc.state.tabs.single, stopped);
        expect(recorded, hasLength(1));
        expect(sends, 1);
        expect(h.environment.ids, isEmpty);
        final saved = verify(() => repository.putTab(captureAny())).captured;
        expect(
          (saved.last as HttpRequestTabEntity).responseForStorage,
          created,
        );
      },
    );
  }

  for (final cancel in [true, false]) {
    test(
      'post keeps one entry and respects stricter limits, cancel=$cancel',
      () async {
        var limit = 3;
        await load(
          pre: '',
          post: 'after',
          preferences: () => (limit: limit, saveLarge: true),
        );
        h.network.network = () async => created;
        final output = Completer<ScriptOutput>();
        h.runtime.run = (_) => output.future;
        bloc.add(const SendRequest(tabId: 'tab'));
        await pumpEventQueue();
        final pending = bloc.state.tabs.single;
        bloc
          ..add(const SendRequest(tabId: 'tab'))
          ..add(const EditTabText('tab', TabTextField.body, 'revised'))
          ..add(const AddTab());
        await pumpEventQueue();
        limit = 0;
        final done = Completer<void>();
        bloc.completions.add(done);
        if (cancel) {
          bloc.add(const CancelRequest('tab'));
          await bloc.canceled.future;
        }
        output.complete(ScriptOutput());
        await done.future;
        final settled = bloc.state.findTab('tab')!;
        await bloc.close();
        expect(bloc.state.activeTab!.tabId, isNot('tab'));
        expect(bloc.state.activeTab!.response, isNull);
        expect(settled.isSending, isFalse);
        expect(settled.response, same(created));
        expect(settled.scriptExecutionResult?.cancelled, cancel);
        expect(settled.responseHistory, isEmpty);
        expect(settled.config.body, 'revised');
        expect(settled.editedSinceResponse, isTrue);
        expect(pending.responseHistory.single.response, same(created));
        expect(h.networkCalls, 1);
      },
    );
  }

  test(
    'a stopped post keeps the latest HTTP error and releases superseded media',
    () async {
      var saveLarge = true;
      await load(
        pre: '',
        post: 'after',
        preferences: () => (limit: 3, saveLarge: saveLarge),
      );
      final media = HttpResponseEntity(
        statusCode: 200,
        body: 'image',
        headers: const {},
        durationMs: 2,
        bodyBytes: Uint8List(8),
      );
      h.network.network = () async => media;
      bloc.add(const SendRequest(tabId: 'tab'));
      await pumpEventQueue();
      h.network.network = () async => created;
      bloc.add(const SendRequest(tabId: 'tab'));
      await pumpEventQueue();
      final older = bloc.state.tabs.single.responseHistory.last;
      bloc.add(ViewResponseHistoryEntry(tabId: 'tab', entryId: older.id));
      await pumpEventQueue();
      expect(bloc.state.tabs.single.response, same(media));

      const conflict = HttpResponseEntity(
        statusCode: 409,
        body: 'already exists',
        headers: {},
        durationMs: 5,
      );
      final output = Completer<ScriptOutput>();
      h.network.network = () async => conflict;
      h.runtime.run = (_) => output.future;
      bloc.add(const SendRequest(tabId: 'tab'));
      await pumpEventQueue();
      final pending = bloc.state.tabs.single;
      expect(pending.viewedHistoryEntryId, isNull);
      expect(pending.response, same(conflict));
      await bloc.flushPendingSaves();
      final saved = verify(() => repository.putTab(captureAny())).captured;
      expect(
        (saved.single as HttpRequestTabEntity).responseForStorage,
        same(conflict),
      );
      saveLarge = false;
      bloc.add(const CancelRequest('tab'));
      await bloc.canceled.future;
      output.complete(ScriptOutput());
      await bloc.close();
      final latest = bloc.state.tabs.single;
      expect(latest.response, same(conflict));
      expect(latest.responseHistory, hasLength(3));
      expect(latest.responseHistory.first, pending.responseHistory.first);
      expect(latest.responseHistory.last.id, older.id);
      expect(
        latest.responseHistory.last.response.body,
        kHistoryBodyNotKeptPlaceholder,
      );
      expect(latest.responseHistory.last.response.bodyBytes, isNull);
      final revised = verify(() => repository.putTab(captureAny())).captured;
      expect(
        (revised.single as HttpRequestTabEntity).responseHistory,
        latest.responseHistory,
      );
    },
  );

  test(
    'a previous receipt never makes an interrupted send look complete',
    () async {
      await load(pre: '', post: 'after');
      h.network.network = () async => created;
      bloc.add(const SendRequest(tabId: 'tab', responseHistoryLimit: 0));
      await pumpEventQueue();
      final pending = Completer<HttpResponseEntity>();
      h.network.network = () => pending.future;
      bloc.add(const SendRequest(tabId: 'tab'));
      await pumpEventQueue();
      expect(
        bloc.state.tabs.single.scriptExecutionPhase,
        ScriptExecutionPhase.network,
      );
      bloc.add(const CancelRequest('tab'));
      await bloc.canceled.future;
      pending.complete(created.copyWithBody('too late'));
      await bloc.close();
      final stopped = bloc.state.tabs.single;
      expect(stopped.response, same(created));
      expect(stopped.responseHistory, isEmpty);
      expect(stopped.scriptExecutionResult?.cancelled, isTrue);
      expect(stopped.scriptExecutionResult?.postResponseStopped, isFalse);
      expect(stopped.scriptExecutionResult?.response, isNull);
      expect(h.runtime.inputs, hasLength(1));
    },
  );

  test(
    'a late post cannot overwrite a resend with a value-equal response',
    () async {
      await load(pre: '', post: 'after');
      h.network.network = () async => created;
      final old = Completer<ScriptOutput>();
      h.runtime.run = (_) => old.future;
      bloc.add(const SendRequest(tabId: 'tab'));
      await pumpEventQueue();
      bloc.add(const CancelRequest('tab'));
      await bloc.canceled.future;
      final stopped = bloc.state.tabs.single;
      h.runtime.run = (_) async => ScriptOutput();
      bloc.add(const SendRequest(tabId: 'tab'));
      await pumpEventQueue();
      final latest = bloc.state.tabs.single;
      old.complete(ScriptOutput());
      await pumpEventQueue();
      await bloc.close();
      expect(h.networkCalls, 2);
      expect(latest.responseHistory, hasLength(2));
      expect(latest.responseHistory.last, stopped.responseHistory.single);
      expect(
        latest.responseHistory.first.id,
        isNot(latest.responseHistory.last.id),
      );
      expect(latest.scriptExecutionResult?.cancelled, isFalse);
      expect(latest.scriptExecutionResult?.postResponse, isNotNull);
      expect(bloc.state.tabs.single, latest);
    },
  );

  for (final close in [false, true]) {
    test(
      '${close ? 'closing' : 'canceling'} during pre prevents HTTP and results',
      () async {
        await load();
        final started = Completer<void>();
        final output = Completer<ScriptOutput>();
        h.runtime.run = (_) {
          started.complete();
          return output.future;
        };
        final done = Completer<void>();
        bloc.completions.add(done);
        bloc.add(const SendRequest(tabId: 'tab'));
        await started.future;
        if (close) {
          bloc.add(const RemoveTab('tab'));
          await bloc.stream.firstWhere(
            (s) => s.tabs.every((t) => t.tabId != 'tab'),
          );
        } else {
          bloc.add(const CancelRequest('tab'));
          await bloc.canceled.future;
          expect(bloc.state.tabs.single.isSending, isFalse);
        }
        output.complete(
          ScriptOutput(environmentPatch: ScriptPatch(sets: const {'x': '1'})),
        );
        await done.future;
        expect(h.networkCalls, 0);
        expect(h.environment.values, isEmpty);
        if (!close) {
          expect(
            bloc.state.tabs.single.scriptExecutionResult?.cancelled,
            isTrue,
          );
        }
        await bloc.close();
      },
    );
  }
  test(
    'pre results publish while HTTP is pending and phase remains sending',
    () async {
      await load();
      final network = Completer<HttpResponseEntity>();
      final observed = Completer<void>();
      h.network.network = () {
        observed.complete();
        return network.future;
      };
      h.runtime.run = (_) async => ScriptOutput();
      final done = Completer<void>();
      bloc.completions.add(done);
      bloc.add(const SendRequest(tabId: 'tab'));
      await observed.future;
      expect(bloc.state.tabs.single.isSending, isTrue);
      expect(
        bloc.state.tabs.single.scriptExecutionPhase,
        ScriptExecutionPhase.network,
      );
      expect(
        bloc.state.tabs.single.scriptExecutionResult?.preRequest,
        isNotNull,
      );
      bloc.add(const CancelRequest('tab'));
      await bloc.canceled.future;
      // A late network completion cannot publish into the canceled tab.
      network.completeError(StateError('late'));
      await done.future;
      expect(bloc.state.tabs.single.isSending, isFalse);
      expect(bloc.state.tabs.single.response, isNull);
      await bloc.close();
    },
  );
  test(
    'resend after cancel retains new result when old worker completes',
    () async {
      await load();
      final started = Completer<void>();
      final oldOutput = Completer<ScriptOutput>();
      h.runtime.run = (input) {
        if (input.source == 'before') {
          started.complete();
          return oldOutput.future;
        }
        return Future.syncValue(ScriptOutput());
      };
      final firstDone = Completer<void>();
      final secondDone = Completer<void>();
      bloc.completions.addAll([firstDone, secondDone]);
      bloc.add(const SendRequest(tabId: 'tab'));
      await started.future;
      final oldId = bloc.state.tabs.single.executionId;
      bloc.add(const CancelRequest('tab'));
      await bloc.canceled.future;
      bloc.add(
        UpdateTab(
          bloc.state.tabs.single.copyWith(
            config: bloc.state.tabs.single.config.copyWith(
              scripts: const RequestScripts(preRequest: 'after'),
            ),
          ),
        ),
      );
      await bloc.stream.firstWhere(
        (state) => state.tabs.single.config.scripts.preRequest == 'after',
      );
      bloc.add(const SendRequest(tabId: 'tab'));
      await firstDone.future;
      final currentId = bloc.state.tabs.single.executionId;
      expect(currentId, isNot(oldId));
      expect(bloc.state.tabs.single.response?.body, 'ok');
      oldOutput.complete(
        ScriptOutput(
          environmentPatch: ScriptPatch(sets: const {'stale': 'bad'}),
        ),
      );
      await secondDone.future;
      expect(bloc.state.tabs.single.executionId, currentId);
      expect(h.environment.values, isEmpty);
      expect(h.networkCalls, 1);
      await bloc.close();
    },
  );
}
