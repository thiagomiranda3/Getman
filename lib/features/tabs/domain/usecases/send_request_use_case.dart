// Couples a network send with best-effort history recording for one
// request.
//
// Gotchas:
// - History admission precedes publication. Disk acknowledgement is
//   asynchronous. A failure reports only a generic history notice.
// - NEVER resolve env vars in _record — history must keep the templated
//   (unresolved) config so re-sending later under a different environment
//   still substitutes correctly.
// - Bodies over kMaxPersistedResponseBodyChars are capped to
//   kResponseBodyTooLargePlaceholder before being written to history.
import 'dart:async';
import 'dart:developer';

import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/utils/perf_trace.dart';
import 'package:getman/features/history/domain/usecases/history_usecases.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/tabs/domain/logic/one_time_input.dart';
import 'package:getman/features/tabs/domain/logic/private_inputs.dart';
import 'package:getman/features/tabs/domain/logic/response_history.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';

typedef HistoryPermissions = ({bool response, bool large});

class SendRequestUseCase {
  new({
    required this.tabsRepository,
    required this.addToHistoryUseCase,
    required this.getSettingsUseCase,
    this.onHistoryFailure,
    this.prompt,
  });
  final PromptInput? prompt;
  final void Function()? onHistoryFailure;
  final TabsRepository tabsRepository;
  final AddToHistoryUseCase addToHistoryUseCase;
  final Future<SettingsEntity> Function() getSettingsUseCase;

  // Keep only permission flags across the network wait. A later opt-in is
  // for subsequent sends. Failure to read the policy cannot grant consent.
  Future<HistoryPermissions> historyPermissions() async {
    try {
      final settings = await getSettingsUseCase();
      return (
        response: settings.saveResponseInHistory,
        large: settings.saveLargeResponsesInHistory,
      );
    } on Object {
      return (response: false, large: false);
    }
  }

  Future<HttpResponseEntity> call({
    required HttpRequestConfigEntity config,
    Map<String, String> envVars = const {},
    Map<String, RestrictedSecret> restricted = const {},
    Set<String> secretKeys = const {},
    NetworkCancelHandle? cancelHandle,
    HttpRequestConfigEntity? historyConfig,
    bool Function()? canRecordHistory,
    Future<HistoryPermissions>? initialPermissions,
  }) async {
    bool admitted() =>
        !(cancelHandle?.isCancelled ?? false) &&
        (canRecordHistory?.call() ?? true);
    final capture = admitted()
        ? initialPermissions ?? historyPermissions()
        : null;
    final inputs = await collectInputs(config, envVars, prompt, cancelHandle);
    final values = privateInputs(
      config,
      envVars,
      restricted,
      secretKeys,
      inputs,
    );
    final masks = values.masks;
    final handle = masks.isEmpty
        ? cancelHandle
        : (cancelHandle ?? NetworkCancelHandle());
    if (masks.isNotEmpty) {
      handle!
        ..transientInput = true
        ..inspection = null
        ..secretDestinations = values.destinations;
    }
    final failureMessage = values.destinations != null
        ? 'Restricted request failed. Check the HTTPS destination, '
              'redirects and TLS verification. Restricted secrets require '
              'the native app.'
        : inputs.isEmpty
        ? 'Private request failed'
        : 'One-time input request failed';
    try {
      final received = await traceAsync(
        'send.request',
        () => tabsRepository.sendRequest(
          config,
          envVars: values.variables,
          cancelHandle: handle,
        ),
      );
      if (received.statusCode == 0) {
        throw NetworkFailure.fromType(
          NetworkFailureType.fromCode(received.body) ??
              NetworkFailureType.badResponse,
        );
      }
      final response = masks.isEmpty
          ? received
          : redactInputEchoes(received, masks);
      await _record(
        historyConfig ?? config,
        capture,
        response: response,
        admitted: admitted,
      );
      return response;
    } on NetworkFailure catch (f) {
      if (masks.isNotEmpty) {
        throw NetworkFailure(
          failureMessage,
          type: f.type,
          statusCode: f.statusCode,
        );
      }
      if (f.type != NetworkFailureType.cancelled) {
        await _record(
          historyConfig ?? config,
          capture,
          failure: f,
          admitted: admitted,
        );
      }
      rethrow;
    } on Object {
      if (masks.isEmpty) rethrow;
      throw NetworkFailure(failureMessage, type: NetworkFailureType.unknown);
    } finally {
      if (masks.isNotEmpty) {
        handle!
          ..inspection = null
          ..secretDestinations = null
          ..transientInput = false;
      }
    }
  }

  Future<void> _record(
    HttpRequestConfigEntity config,
    Future<HistoryPermissions>? capture, {
    required bool Function() admitted,
    HttpResponseEntity? response,
    NetworkFailure? failure,
  }) async {
    try {
      if (capture == null || !admitted()) return;
      final initial = await capture;
      if (!admitted()) return;
      final settings = await getSettingsUseCase();
      if (!admitted()) return;
      // Keep real HTTP response bodies intact, even on a 4xx/5xx.
      // An exception message may contain the resolved URL or request values.
      final rawBody = response?.body ?? failure?.type.code;
      final saveLarge = initial.large && settings.saveLargeResponsesInHistory;
      var cappedBody = rawBody;
      if (rawBody != null && rawBody.length > kMaxPersistedResponseBodyChars) {
        cappedBody = kResponseBodyTooLargePlaceholder;
      } else if (!saveLarge &&
          response != null &&
          isLargeHistoryResponse(response)) {
        cappedBody = kHistoryBodyNotKeptPlaceholder;
      }
      final historyConfig = initial.response && settings.saveResponseInHistory
          ? config.copyWith(
              responseBody: cappedBody,
              // Typed empty literal: `copyWith` casts to
              // `Map<String, String>?`, and a bare `const {}` is
              // `Map<dynamic, dynamic>` — which throws
              // on the failure path (response == null) and drops the record.
              responseHeaders: response?.headers ?? const <String, String>{},
              statusCode: response?.statusCode ?? failure?.statusCode ?? 0,
              durationMs: response?.durationMs ?? 0,
            )
          // Legacy configs can still carry old response fields. Explicit
          // nulls clear them even when this send is recorded without a body.
          : config.copyWith(
              responseBody: null,
              responseHeaders: null,
              statusCode: null,
              durationMs: null,
            );
      // The global limit trims *other* requests too. Use the current value
      // so a late reply cannot trim newer entries after a limit increase.
      // Submit to the storage owner's FIFO before returning the response.
      // A subsequent clear, backup, flush or close cannot overtake this call.
      // No future completion may cancel, mutate or replay the HTTP operation.
      unawaited(_append(historyConfig, settings.historyLimit));
    } on Object {
      _unconfirmed();
    }
  }

  Future<void> _append(HttpRequestConfigEntity entry, int limit) async {
    try {
      await traceAsync(
        'send.recordHistory',
        () => addToHistoryUseCase(entry, limit),
      );
    } on Object {
      _unconfirmed();
    }
  }

  void _unconfirmed() {
    // A trim can fail after the new row landed. Never claim the request
    // failed, replay its payload, or log a transport or storage diagnostic.
    log('Could not confirm a history update', name: 'getman.send');
    try {
      onHistoryFailure?.call();
    } on Object {
      // The owner may already have closed during shutdown.
      log('History notice unavailable', name: 'getman.send');
    }
  }
}
