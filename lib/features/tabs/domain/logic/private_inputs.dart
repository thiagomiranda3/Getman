// Collect only credentials referenced by this effective HTTP request. Keep
// restricted values out of script globals, preview maps and recorded templates.
import 'dart:convert';

import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/core/utils/url_query_utils.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';

typedef PrivateInputs = ({
  Map<String, String> variables,
  Set<String>? destinations,
  Set<String> masks,
});

PrivateInputs privateInputs(
  HttpRequestConfigEntity config,
  Map<String, String> variables,
  Map<String, RestrictedSecret> restricted,
  Set<String> secretKeys,
  Map<String, String> prompted,
) {
  final masks = prompted.values.toSet();
  final merged = prompted.isEmpty ? variables : {...variables, ...prompted};
  if (restricted.isEmpty && secretKeys.isEmpty && prompted.isEmpty) {
    return (variables: merged, destinations: null, masks: masks);
  }
  Iterable<String> fields() sync* {
    yield* requestStrings(config, active: true);
    for (final row in UrlQueryUtils.parse(config.url).params) {
      yield row.key;
      yield row.value;
    }
  }

  // No extra large-body scan for ordinary requests with secret variables.
  bool transformed(String v) => v.contains(r'$base64:') || v.contains(r'$url:');
  if (restricted.isEmpty &&
      !merged.values.any(transformed) &&
      !fields().any(transformed)) {
    return (variables: merged, destinations: null, masks: masks);
  }
  final used = EnvironmentResolver.dependencies(fields(), merged);
  final granted = <String, String>{};
  Set<String>? allowed;
  for (final key in used) {
    final item = restricted[key];
    if (item == null) continue;
    granted[key] = item.value;
    masks.add(item.value);
    allowed = allowed?.intersection(item.destinations) ?? item.destinations;
  }
  if (allowed != null &&
      (allowed.isEmpty || config.authConfig.type == AuthType.oauth2)) {
    // OAuth can contact another endpoint before the HTTP redirect guard.
    throw const NetworkFailure(
      'Restricted secret requires a shared HTTPS destination '
      'and direct HTTP authentication',
      type: NetworkFailureType.restrictedDestination,
    );
  }
  // Resolve each sensitive transformation once. A nested dynamic variable
  // must have the same value on the wire as in the response redaction set.
  final wire = {...merged, ...granted};
  for (final name in used) {
    if (EnvironmentResolver.sourceKey(name, merged) == name) continue;
    final token = '{{$name}}';
    final keys = EnvironmentResolver.dependencies([token], merged);
    if (!keys.any(
      (key) =>
          secretKeys.contains(key) ||
          granted.containsKey(key) ||
          prompted.containsKey(key),
    )) {
      continue;
    }
    final encoded = EnvironmentResolver.resolve(token, wire);
    if (encoded.isNotEmpty && encoded != token) {
      wire[name] = encoded;
      masks.add(encoded);
    }
  }
  if (allowed != null && config.authConfig.type == AuthType.basic) {
    final auth = config.authConfig;
    final user = EnvironmentResolver.resolve(auth.username, wire);
    final password = EnvironmentResolver.resolve(auth.password, wire);
    masks.add(base64Encode(utf8.encode('$user:$password')));
  }
  return (variables: wire, destinations: allowed, masks: masks);
}
