// Prompt values live in a single dispatch. Discover nested references without
// resolving random variables or exposing the entered values to script globals.
import 'dart:convert';

import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/core/utils/http_url.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';

/// The prompt would interrupt an unrelated interaction. Nothing was sent.
class InputInterrupted implements Exception {
  const new();
}

typedef PromptInput = Future<String?> Function(String name, String host);

// Only a dense template warrants scanning unrelated environment values.
// This crossover changes the cost of discovery, never the number of prompts.
const _probeAfterReferences = 64;
final _promptMarker = RegExp(r'\$prompt:');

Future<Map<String, String>> collectInputs(
  HttpRequestConfigEntity config,
  Map<String, String> variables,
  PromptInput? prompt,
  NetworkCancelHandle? handle,
) async {
  bool? environmentHasPrompt;
  final names = <String>{};
  final seen = <String, int>{};
  void visit(String text, int depth) {
    if (depth >= 10) return;
    // If a prompt is still possible, visit every occurrence in order.
    var references = 0;
    for (final match in EnvironmentResolver.findVariables(text)) {
      if (++references == _probeAfterReferences &&
          !_promptMarker.hasMatch(text)) {
        final possible = environmentHasPrompt ??= variables.values.any(
          _promptMarker.hasMatch,
        );
        if (!possible) return;
      }
      final key = EnvironmentResolver.sourceKey(match.name, variables);
      if (EnvironmentResolver.isPrompt(key)) {
        names.add(key);
      } else if ((seen[key] ?? 10) > depth && variables.containsKey(key)) {
        seen[key] = depth;
        visit(variables[key]!, depth + 1);
      }
    }
  }

  for (final text in requestStrings(config, active: true)) {
    visit(text, 0);
  }
  if (names.isEmpty) return const {};
  final host = Uri.tryParse(
    withHttpScheme(EnvironmentResolver.resolve(config.url, variables)),
  )?.host;
  final values = <String, String>{};
  for (final name in names) {
    final value = handle?.isCancelled == true
        ? null
        : await prompt?.call(name.substring(8).trim(), host ?? config.method);
    if (value == null ||
        value.isEmpty ||
        value.contains('{{') ||
        handle?.isCancelled == true) {
      throw const NetworkFailure(
        'Cancelled',
        type: NetworkFailureType.cancelled,
      );
    }
    values[name] = value;
  }
  return values;
}

// Suppress direct, JSON-escaped and percent-encoded echoes before the result
// reaches history, post-response scripts or the tab cache.
HttpResponseEntity redactInputEchoes(
  HttpResponseEntity response,
  Iterable<String> inputs,
) {
  final forms = <String>{};
  for (final input in inputs) {
    final encoded = jsonEncode(input);
    forms.addAll([
      input,
      Uri.encodeComponent(input),
      Uri.encodeQueryComponent(input),
      encoded.substring(1, encoded.length - 1),
    ]);
  }
  String mask(String input) {
    var text = input;
    for (final value in forms) {
      text = text.replaceAll(value, '***');
    }
    return text;
  }

  final body = mask(response.body);
  return HttpResponseEntity(
    statusCode: response.statusCode,
    durationMs: response.durationMs,
    timingUs: response.timingUs,
    media: response.media,
    bodyIssue: response.bodyIssue,
    body: body,
    textByteLength: body == response.body ? response.textByteLength : null,
    headers: response.headers.map(
      (key, value) => MapEntry(mask(key), mask(value)),
    ),
  );
}
