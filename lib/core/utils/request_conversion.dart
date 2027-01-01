// Compute large conversions from immutable input. Never send a widget,
// bloc, resolver closure or cached response into a worker.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/code_gen_service.dart';
import 'package:getman/core/utils/curl_utils.dart';
import 'package:getman/core/utils/environment_resolver.dart';

const int _workerThreshold = 64 * 1024;

typedef _Snippet = ({
  HttpRequestConfigEntity config,
  CodeGenTarget target,
  Map<String, String>? variables,
  bool inheritedScripts,
});

String _generate(_Snippet input) {
  final vars = input.variables;
  if (vars == null) {
    return CodeGenService.generate(
      input.config,
      input.target,
      inheritedScripts: input.inheritedScripts,
    );
  }
  return CodeGenService.generate(
    input.config,
    input.target,
    inheritedScripts: input.inheritedScripts,
    resolve: (s) => EnvironmentResolver.resolve(s, vars),
  );
}

/// Preserve the synchronous first frame for ordinary requests. Null disables
/// substitution including dynamic built-ins, as requested by the MCP caller.
FutureOr<String> generateRequestSnippet(
  HttpRequestConfigEntity config,
  CodeGenTarget target, {
  Map<String, String>? variables,
  bool inheritedScripts = false,
}) {
  Iterable<String> sources() sync* {
    yield config.url;
    yield config.body;
    yield config.graphqlVariables;
    yield* config.enabledHeaders.values;
    yield* config.auth.values;
    for (final field in config.formFields) {
      yield field.name;
      yield field.value;
    }
  }

  if (!EnvironmentResolver.reachesTextBudget(
    sources(),
    variables,
    limit: _workerThreshold,
  )) {
    return _generate((
      config: config,
      target: target,
      variables: variables,
      inheritedScripts: inheritedScripts,
    ));
  }
  return compute(_generate, (
    config: config.copyWith(responseBody: null, responseHeaders: null),
    target: target,
    inheritedScripts: inheritedScripts,
    variables: kIsWeb && variables != null ? Map.of(variables) : variables,
  ), debugLabel: 'request.snippet');
}

HttpRequestConfigEntity? _parseCurl((String, String) input) =>
    CurlUtils.parse(input.$1, id: input.$2);

Future<HttpRequestConfigEntity?> importCurl(String text, String id) async {
  if (text.length < _workerThreshold) return CurlUtils.parse(text, id: id);
  return await compute(_parseCurl, (text, id), debugLabel: 'request.curl');
}
