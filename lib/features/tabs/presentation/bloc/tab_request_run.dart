// One asynchronous SEND. A late progress callback or result cannot modify
// a closed tab or a newer run. The bloc applies each edit to the live tab,
// which may have moved to a different panel during the request.
import 'dart:async';
import 'dart:developer';
import 'dart:math' show min;

import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';
import 'package:getman/features/tabs/domain/logic/response_history.dart';
import 'package:getman/features/tabs/domain/usecases/execute_request_use_case.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/request_manager.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:uuid/uuid.dart';

typedef ReadTimelinePreferences = ({int limit, bool saveLarge}) Function();

typedef TabEdit = HttpRequestTabEntity Function(HttpRequestTabEntity);

class TabRequestRun {
  new({
    required this.event,
    required this.requests,
    required this.isDone,
    required this.apply,
    required this.send,
    required this.execute,
    this.timelinePreferences,
  });
  final ReadTimelinePreferences? timelinePreferences;
  final SendRequest event;
  final RequestManager requests;
  final bool Function() isDone;
  final void Function(TabEdit) apply;
  final SendRequestUseCase send;
  final ExecuteRequestUseCase? execute;
  late final NetworkCancelHandle _handle;
  late final ResponseOrigin _origin;
  final String _executionId = const Uuid().v4();
  String get _id => event.tabId;
  bool get _current =>
      !isDone() && requests.isCurrent(_id, _handle) && !_handle.isCancelled;

  Future<void> start(HttpRequestTabEntity tab) async {
    _handle = requests.start(_id);
    _origin = (
      revision: tab.requestRevision,
      environmentId: event.variables?.environmentId,
      environmentName: event.variables?.environmentName,
    );
    try {
      apply(
        (live) => live.copyWith(
          isSending: true,
          inspection: null,
          networkFailure: null,
          executionId: _executionId,
          scriptExecutionResult: null,
          scriptSecretValues: const {},
          scriptExecutionPhase: ScriptExecutionPhase.preRequest,
        ),
      );
      final pipeline = execute;
      if (pipeline != null) return await _runScripts(pipeline, tab);
      if (tab.config.scripts.hasEnabledScripts ||
          (event.variables?.folders.hooks.isNotEmpty ?? false)) {
        throw StateError('Script pipeline is unavailable');
      }
      final effective =
          event.variables?.folders.apply(tab.config) ?? tab.config;
      final response = await send(
        config: effective,
        historyConfig: identical(effective, tab.config) ? null : tab.config,
        canRecordHistory: tab.playground == null ? null : () => false,
        envVars: event.variables?.resolved ?? event.envVars,
        restricted: event.variables?.restricted ?? const {},
        secretKeys: event.variables?.secretKeys ?? const {},
        cancelHandle: _handle,
      );
      if (!_current) return;
      apply((live) => _record(live, response));
    } on NetworkFailure catch (f) {
      if (!_current) return;
      if (f.type == NetworkFailureType.cancelled) {
        _stop();
        return;
      }
      _fail(f.type, status: f.statusCode);
    } on Object catch (error) {
      if (!_current) return;
      log('Unexpected send error (${error.runtimeType})', name: 'TabsBloc');
      _fail(NetworkFailureType.unknown);
    } finally {
      requests.finish(_id, handle: _handle);
    }
  }

  void _fail(NetworkFailureType type, {int? status}) {
    final diagnostic = HttpResponseEntity(
      statusCode: status ?? 0,
      body: type.code,
      headers: const {},
      durationMs: 0,
    );
    apply((live) => _record(live.copyWith(networkFailure: type), diagnostic));
  }

  void _stop() => apply(
    (live) => live.copyWith(
      isSending: false,
      scriptExecutionResult: const ExecuteRequestResult.cancelled(),
      scriptExecutionPhase: ScriptExecutionPhase.idle,
    ),
  );

  HttpRequestTabEntity _record(
    HttpRequestTabEntity live,
    HttpResponseEntity response,
  ) {
    // A long send can outlive a settings change. Respect both the choices
    // at dispatch and any tighter limits when the response is published.
    final current = timelinePreferences?.call();
    return recordResponse(
      live.copyWith(inspection: _handle.inspection),
      response,
      min(
        event.responseHistoryLimit,
        current?.limit ?? event.responseHistoryLimit,
      ),
      saveLarge:
          event.saveLargeResponsesInHistory && (current?.saveLarge ?? true),
      origin: _origin,
    );
  }

  Future<void> _runScripts(
    ExecuteRequestUseCase pipeline,
    HttpRequestTabEntity tab,
  ) async {
    final result = await pipeline(
      executionId: _executionId,
      tabId: _id,
      prompt: event.prompt,
      recordHistory: tab.playground == null,
      config: tab.config,
      variables:
          event.variables ??
          ScriptVariableSnapshot(environmentVariables: event.envVars),
      cancellation: requests.cancellationFor(_id),
      cancelHandle: _handle,
      onProgress: (progress) {
        if (_current) {
          apply(
            (live) => live.copyWith(
              scriptExecutionResult: progress,
              scriptSecretValues: progress.secretValues,
            ),
          );
        }
      },
      onPhase: (phase) {
        if (!_current) return;
        apply((live) {
          // The pipeline publishes the HTTP receipt before yielding to a
          // post hook. The hook can be stopped or fail independently.
          final progress = live.scriptExecutionResult;
          if (phase == ScriptExecutionPhase.postResponse &&
              !live.runningPostScript &&
              progress != null &&
              progress.hasHttpResponse) {
            return _record(
              live,
              progress.response!,
            ).copyWith(isSending: true, scriptExecutionPhase: phase);
          }
          return live.copyWith(scriptExecutionPhase: phase);
        });
      },
    );
    if (!_current) return;
    final response = result.response;
    apply((live) {
      final updated = live.runningPostScript
          ? finishPostResponse(live, timelinePreferences?.call())
          : response == null
          ? live
          : _record(live, response);
      return updated.copyWith(
        isSending: false,
        scriptExecutionPhase: ScriptExecutionPhase.idle,
        scriptExecutionResult: result,
        inspection: _handle.inspection,
        scriptSecretValues: result.secretValues,
      );
    });
  }
}
