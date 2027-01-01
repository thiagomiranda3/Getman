// Ephemeral execution outcome; never serialized into request persistence.
import 'package:equatable/equatable.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/features/scripting/domain/entities/script_error.dart';
import 'package:getman/features/scripting/domain/entities/script_output.dart';

const _unchanged = Object();

enum ScriptExecutionPhase { idle, preRequest, network, postResponse }

class ExecuteRequestResult extends Equatable {
  const new({
    this.response,
    this.preRequest,
    this.postResponse,
    this.error,
    this.cancelled = false,
    this.inputInterrupted = false,
    this.secretValues = const {},
  });
  const new cancelled({this.inputInterrupted = false})
    : response = null,
      preRequest = null,
      postResponse = null,
      error = null,
      cancelled = true,
      secretValues = const {};
  final HttpResponseEntity? response;
  final ScriptOutput? preRequest;
  final ScriptOutput? postResponse;
  final ScriptError? error;
  final bool cancelled;
  final bool inputInterrupted;
  final Set<String> secretValues;

  /// A previous tab result or a local diagnostic (status zero) is not a
  /// receipt for this execution.
  bool get hasHttpResponse => (response?.statusCode ?? 0) > 0;
  bool get postResponseStopped => cancelled && hasHttpResponse;

  ExecuteRequestResult copyWith({
    Object? response = _unchanged,
    Object? preRequest = _unchanged,
    Object? postResponse = _unchanged,
    Object? error = _unchanged,
    bool? cancelled,
    bool? inputInterrupted,
    Set<String>? secretValues,
  }) => ExecuteRequestResult(
    response: identical(response, _unchanged)
        ? this.response
        : response as HttpResponseEntity?,
    preRequest: identical(preRequest, _unchanged)
        ? this.preRequest
        : preRequest as ScriptOutput?,
    postResponse: identical(postResponse, _unchanged)
        ? this.postResponse
        : postResponse as ScriptOutput?,
    error: identical(error, _unchanged) ? this.error : error as ScriptError?,
    cancelled: cancelled ?? this.cancelled,
    inputInterrupted: inputInterrupted ?? this.inputInterrupted,
    secretValues: Set.unmodifiable(secretValues ?? this.secretValues),
  );
  @override
  List<Object?> get props => [
    response,
    preRequest,
    postResponse,
    error,
    cancelled,
    inputInterrupted,
    secretValues,
  ];
}
