// Pure scanner for {{var}} tokens that will ship UNRESOLVED on the wire —
// feeds the pre-send warning chip (UnresolvedVarsChip) left of SEND. Scans
// only what send actually transmits: URL, ENABLED header keys+values
// (disabled rows and parked params never ship), raw/graphql bodies
// (+ graphqlVariables), form-field name+value for urlencoded/multipart
// bodies, and auth values. Header KEYS are never resolved at send, so any
// token there counts as unresolved even when defined. Reuses
// EnvironmentResolver's token grammar (findVariables) and resolution rules
// (map lookup wins, dynamic built-ins always resolve) — never fork the
// regex or the rules.

import 'package:flutter/foundation.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/processing/engine.dart';
import 'package:getman/core/utils/environment_resolver.dart';

/// Collects the `{{var}}` names a request will ship unresolved. Pure Dart.
/// De-duplicated, first-occurrence order; scan order is enabled header keys
/// (always-unresolved — send never resolves keys), then URL, enabled header
/// values, body, graphqlVariables, form fields (name then value per row),
/// auth values.
class UnresolvedVariableCollector {
  const new _();

  /// Body types whose `body` text field can carry `{{var}}` tokens: raw (any
  /// text/JSON) and graphql (query text; `graphqlVariables` is scanned
  /// separately). Urlencoded/multipart don't use `body` at all — their
  /// text lives in the active form rows. File paths are never resolved.
  static bool _scansBody(BodyType type) =>
      type == BodyType.raw || type == BodyType.graphql;

  static const int _threshold = 64 * 1024;

  static bool needsWorker(HttpRequestConfigEntity config) =>
      (_scansBody(config.bodyType) && config.body.length >= _threshold) ||
      (config.bodyType == BodyType.graphql &&
          config.graphqlVariables.length >= _threshold);

  // Large repetitive documents reduce to one token per distinct spelling.
  // Only this temporary copy is reduced. The request itself stays verbatim.
  static Future<List<String>> collectLarge({
    required HttpRequestConfigEntity config,
    required Map<String, String> variables,
    VariableWarningDocuments? documents,
  }) async {
    final cache = (documents ?? VariableWarningDocuments())..retain(config);
    final body = _scansBody(config.bodyType) ? config.body : '';
    final graphql = config.bodyType == BodyType.graphql
        ? config.graphqlVariables
        : '';
    // Snapshot both slots before awaiting. A newer edit may replace a slot
    // while the query is in flight, including an A → B → A transition.
    final query = cache._body;
    final arguments = cache._arguments;
    final compact = query == null ? body : await query.read();
    final fields = arguments == null ? graphql : await arguments.read();
    if (compact == null || fields == null) {
      return await compute(_scan, (
        config,
        variables,
      ), debugLabel: 'variables.scan');
    }
    return collect(
      config: config.copyWith(body: compact, graphqlVariables: fields),
      variables: variables,
    );
  }

  static List<String> _scan(
    (HttpRequestConfigEntity, Map<String, String>) input,
  ) => collect(config: input.$1, variables: input.$2);

  static List<String> collect({
    required HttpRequestConfigEntity config,
    required Map<String, String> variables,
  }) {
    // Only what actually hits the wire: enabledHeaders (send drops disabled
    // rows first) and NOT disabledParams (parked rows never ship) — warning
    // about a row the request won't send is noise, and staying silent about
    // one it will is a miss.
    final sources = <String>[
      config.url,
      ...config.enabledHeaders.values,
      if (_scansBody(config.bodyType)) config.body,
      if (config.bodyType == BodyType.graphql) config.graphqlVariables,
      for (final field in config.activeFormFields) ...[
        field.name,
        if (!field.isFile) field.value,
      ],
      ...config.auth.values,
    ];

    final seen = <String>{};
    final unresolved = <String>[];
    // Header KEYS are deliberately never resolved at send (resolveMap covers
    // values only — see environments-and-chaining.md), so ANY {{var}} in an
    // enabled header key ships as a literal, RFC-invalid header name — it is
    // unresolved on the wire even when the name is defined in the env.
    for (final key in config.enabledHeaders.keys) {
      for (final match in EnvironmentResolver.findVariables(key)) {
        if (seen.add(match.name)) unresolved.add(match.name);
      }
    }
    for (final source in sources) {
      for (final match in EnvironmentResolver.findVariables(source)) {
        final name = match.name;
        // Same resolution test as the URL highlighter's buildTextSpan.
        if (EnvironmentResolver.isDefined(name, variables)) continue;
        if (seen.add(name)) unresolved.add(name);
      }
    }
    return unresolved;
  }
}

/// Only the two live documents of a single editor. Never cache the names
/// that are unresolved, as URL, headers and environment can change separately.
class VariableWarningDocuments {
  new({Future<String?> Function(String)? extract})
    : _extract = extract ?? _tokens;

  final Future<String?> Function(String) _extract;
  String? _request;
  _VariableDocument? _body;
  _VariableDocument? _arguments;

  // On web even a token-free body would start a Worker and a timeout.
  // Bound the synchronous check. Repeated single braces can be expensive.
  static const int _preflightLimit = 128 * 1024;
  static Future<String?> _tokens(String source) {
    if (kIsWeb && source.length <= _preflightLimit && !source.contains('{{')) {
      return Future.syncValue('');
    }
    return processDocument<String>(DocumentTask.variableTokens, source);
  }

  /// Drop stale inputs immediately, even while a new scan is debounced.
  /// Constructing a slot does not inspect the text or start work.
  void retain(HttpRequestConfigEntity config) {
    final same = _request == config.id;
    _request = config.id;
    _VariableDocument? keep(_VariableDocument? previous, String source) {
      if (source.length < UnresolvedVariableCollector._threshold) return null;
      if (same && identical(previous?.source, source)) return previous;
      return _VariableDocument(source, _extract);
    }

    _body = UnresolvedVariableCollector._scansBody(config.bodyType)
        ? keep(_body, config.body)
        : null;
    _arguments = config.bodyType == BodyType.graphql
        ? keep(_arguments, config.graphqlVariables)
        : null;
  }
}

class _VariableDocument {
  new(this.source, this._extract);

  final String source;
  final Future<String?> Function(String) _extract;
  Future<String?>? _tokens;

  Future<String?> read() => _tokens ??= _load();

  Future<String?> _load() async {
    var reusable = false;
    try {
      // A synchronous startup error must also clear the pending slot after
      // read() assigns it, just like a later error or a null fallback.
      final result = await Future.sync(() => _extract(source));
      reusable = result != null;
      return result;
    } finally {
      if (!reusable) _tokens = null;
    }
  }
}
