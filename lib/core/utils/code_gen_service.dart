// Generates copy-pasteable request snippets (cURL, JavaScript fetch, Node
// axios, Python requests, Go net/http, Java OkHttp) from a request config,
// resolving {{vars}}, auth, and body-type content-type the same way the send
// path does.
//
// Gotchas: a new CodeGenTarget enum value automatically appears in
// code_export_dialog.dart (it iterates CodeGenTarget.values) — no dialog
// edit needed. All six emitters build over a shared private _Effective
// (vars resolved, auth applied, content-type set) computed once in
// _effective(), so per-language formatting can't drift from what an actual
// SEND puts on the wire. CurlUtils.generate() is a one-line delegate into
// this service's curl emitter (single source of truth for code generation).

import 'dart:convert';

import 'package:getman/core/domain/auth_application.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/body_type_utils.dart';
import 'package:getman/core/utils/header_utils.dart';
import 'package:getman/core/utils/http_url.dart';
import 'package:getman/core/utils/url_query_utils.dart';

part 'package:getman/core/utils/code_gen_axios.dart';
part 'package:getman/core/utils/code_gen_curl.dart';
part 'package:getman/core/utils/code_gen_fetch.dart';
part 'package:getman/core/utils/code_gen_go.dart';
part 'package:getman/core/utils/code_gen_java.dart';
part 'package:getman/core/utils/code_gen_python.dart';

/// Target language for generated request code.
enum CodeGenTarget {
  curl('cURL'),
  jsFetch('JavaScript — fetch'),
  nodeAxios('Node.js — axios'),
  pythonRequests('Python — requests'),
  goNetHttp('Go — net/http'),
  javaOkHttp('Java — OkHttp');

  new(this.label);

  final String label;
}

/// Generates copy-pasteable request snippets from a request config. The
/// generated code mirrors what an actual SEND would put on the wire: pass a
/// `resolve` backed by the active environment (+ collection) variables so the
/// recipient — who has no access to the user's environment — gets a runnable
/// snippet with concrete values. The default identity resolver leaves
/// `{{env vars}}` verbatim. Reflects auth (bearer/basic/api-key) and the chosen
/// body type. Pure — depends only on core/domain.
class CodeGenService {
  new _();

  static String generate(
    HttpRequestConfigEntity config,
    CodeGenTarget target, {
    String Function(String value) resolve = _identity,
    bool inheritedScripts = false,
  }) {
    final eff = _effective(config, resolve);
    final code = _generate(eff, target);
    if (config.scripts.isEmpty && !inheritedScripts) return code;
    final comment =
        target == CodeGenTarget.curl || target == CodeGenTarget.pythonRequests
        ? '#'
        : '//';
    return '$comment $scriptsOmittedWarning\n$code';
  }

  static const scriptsOmittedWarning =
      'Scripts are not included in generated code';

  static String _generate(_Effective eff, CodeGenTarget target) {
    switch (target) {
      case CodeGenTarget.curl:
        return _curl(eff);
      case CodeGenTarget.jsFetch:
        return _fetch(eff);
      case CodeGenTarget.nodeAxios:
        return _nodeAxios(eff);
      case CodeGenTarget.pythonRequests:
        return _python(eff);
      case CodeGenTarget.goNetHttp:
        return _goNetHttp(eff);
      case CodeGenTarget.javaOkHttp:
        return _javaOkHttp(eff);
    }
  }

  // ---- effective request (vars resolved, auth applied, content-type) ----

  static _Effective _effective(
    HttpRequestConfigEntity config,
    String Function(String value) resolve,
  ) {
    // Resolve header VALUES (not keys) — same scope as the send path
    // (TabsRepositoryImpl.sendRequest / RequestSerializer). enabledHeaders
    // drops user-disabled rows (B1), mirroring the send skip for all six
    // targets at once (every emitter reads this map).
    final headers = <String, String>{
      for (final e in config.enabledHeaders.entries) e.key: resolve(e.value),
    };
    var url = withHttpScheme(resolve(config.url));

    // Same auth decision as the send path (auth_application.dart); credential
    // values flow through the same resolver. hasQueryParam checks the
    // effective (resolved) URL's own query so a hand-written same-name param
    // wins over a query-located api-key — mirroring the send path's skip.
    final parts = UrlQueryUtils.parse(url);
    final auth = resolveAuthApplication(
      auth: config.authConfig,
      currentHeaders: headers,
      resolve: resolve,
      hasQueryParam: (name) => parts.params.any((p) => p.key == name),
    );
    headers.addAll(auth.headers);
    final apiKeyQuery = auth.queryParam;
    if (apiKeyQuery != null) {
      // Insert before the fragment. Rebuilding the existing query would
      // rewrite bare flags, plus signs and percent-encoded characters.
      final end = parts.fragment == null ? url.length : url.indexOf('#');
      final query = url.substring(parts.base.length, end);
      final sep = switch (query) {
        '' => '?',
        '?' => '',
        _ when query.endsWith('&') => '',
        _ => '&',
      };
      final name = Uri.encodeComponent(apiKeyQuery.key);
      final value = Uri.encodeComponent(apiKeyQuery.value);
      url = url.replaceRange(end, end, '$sep$name=$value');
    }

    // A binary panel with no selected path sends no data. An existing
    // explicit header still belongs to the user in that case.
    final type =
        config.bodyType == BodyType.binary &&
            (config.bodyFilePath ?? '').isEmpty
        ? BodyType.none
        : config.bodyType;
    if (type != BodyType.raw || config.body.isNotEmpty) {
      BodyTypeUtils.applyContentType(headers, type);
    }
    if (type == BodyType.multipart) {
      // Form encoders omit this header and supply their own boundary.
      HeaderUtils.setHeader(
        headers,
        BodyTypeUtils.contentTypeHeader,
        BodyTypeUtils.defaultContentType(BodyType.multipart)!,
      );
    }

    // Match RequestSerializer before resolving names. A real row whose
    // template resolves to an empty key is distinct from the spare row.
    final formFields = [
      for (final f in config.activeFormFields)
        if (f.name.isNotEmpty && (!f.isFile || (f.filePath ?? '').isNotEmpty))
          f.copyWith(
            name: resolve(f.name),
            value: f.isFile ? '' : resolve(f.value),
          ),
    ];

    return _Effective(
      method: config.method,
      url: url,
      headers: headers,
      bodyType: type,
      rawBody: switch (type) {
        BodyType.graphql => _graphqlEnvelope(
          resolve(config.body),
          resolve(config.graphqlVariables),
        ),
        BodyType.raw => resolve(config.body),
        _ => '',
      },
      formFields: formFields,
      binaryPath: config.bodyFilePath,
    );
  }

  /// Default resolver: pass `{{vars}}` through verbatim (template output).
  static String _identity(String value) => value;

  /// Builds the GraphQL wire body `{"query":...,"variables":...}` as a JSON
  /// string. Lenient (code-gen never fails): invalid/blank variables → `{}`.
  static String _graphqlEnvelope(String query, String variablesText) {
    Object? variables = const <String, dynamic>{};
    final t = variablesText.trim();
    if (t.isNotEmpty) {
      try {
        variables = jsonDecode(t);
      } on FormatException {
        variables = const <String, dynamic>{};
      }
    }
    return jsonEncode(<String, dynamic>{
      'query': query,
      'variables': variables,
    });
  }

  // ---- helpers ----
}

/// Writes `'key': 'value',` lines (single-quoted, escaped) at [indent].
void _writeHeaders(
  StringBuffer buffer,
  Map<String, String> headers,
  String indent, {
  bool javaScript = false,
}) {
  headers.forEach((k, v) {
    // A computed JS key stores __proto__ as a regular header. Even a
    // quoted key would be interpreted as a prototype setter here.
    final key = javaScript && k == '__proto__'
        ? "['__proto__']"
        : "'${_sq(k)}'";
    buffer.write("$indent$key: '${_sq(v)}',\n");
  });
}

String _contentTypeOf(Map<String, String> headers, String fallback) {
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == 'content-type') return entry.value;
  }
  return fallback;
}

/// Form-encodes name/value pairs exactly like the send path does (Dio's
/// transformer uses `Uri.encodeQueryComponent`) — the raw concatenation
/// diverged from the wire bytes and let a value like `a b&admin=true`
/// inject a second parameter into the generated curl/Go snippet.
String _urlEncodedString(List<MultipartFieldEntity> fields) {
  String pair(MultipartFieldEntity f) =>
      '${Uri.encodeQueryComponent(f.name)}'
      '=${Uri.encodeQueryComponent(f.value)}';
  return fields.map(pair).join('&');
}

/// Check the resolved names. Distinct templates can become the same field,
/// and an object or dict would then keep only the last value. In JS, avoid
/// prototype keys and the integer-key sorting of object enumeration too.
bool _needsFormPairs(
  List<MultipartFieldEntity> fields, {
  bool javaScript = false,
}) {
  final names = <String>{};
  for (final field in fields) {
    final name = field.name;
    if (!names.add(name)) return true;
    if (javaScript &&
        (_jsPrototypeKeys.contains(name) || _numericKey.hasMatch(name))) {
      return true;
    }
  }
  return false;
}

const _jsPrototypeKeys = {'__proto__', 'constructor', 'prototype'};
final _numericKey = RegExp(r'^[0-9]+$');

String _jsSearchParams(List<MultipartFieldEntity> fields) {
  final pairs = _needsFormPairs(fields, javaScript: true);
  final entries = [
    for (final f in fields)
      if (pairs)
        "['${_sq(f.name)}', '${_sq(f.value)}']"
      else
        "'${_sq(f.name)}': '${_sq(f.value)}'",
  ];
  final values = entries.join(', ');
  return pairs ? '[$values]' : '{ $values }';
}

/// Keep literals and commented file hints on a single source line. Escape
/// backslashes before adding escapes, including for JS line separators.
String _singleLine(String v) => v
    .replaceAll(r'\', r'\\')
    .replaceAll('\r', r'\r')
    .replaceAll('\n', r'\n')
    .replaceAll('\u2028', r'\u2028')
    .replaceAll('\u2029', r'\u2029');

/// Escapes a value for embedding inside a `'...'` literal in JS/Python.
String _sq(String v) => _singleLine(v).replaceAll("'", r"\'");

/// POSIX single-quote escaping for shell (curl): a literal `'` becomes the
/// `'\''` idiom (close, escaped quote, reopen). Newlines are literal inside
/// single quotes, so they're left as-is.
String _shellSq(String v) => v.replaceAll("'", r"'\''");

/// A JS string literal. Multiline payloads use a JSON-encoded double-quoted
/// literal (so embedded backticks / `\${...}` can't form a template literal);
/// single-line uses a simple single-quoted literal.
String _jsString(String v) => v.contains('\n') ? jsonEncode(v) : "'${_sq(v)}'";

/// A Python string literal. Multiline payloads use a JSON-encoded
/// double-quoted literal (valid Python — so an embedded `'''` can't break
/// it); single-line uses a simple single-quoted literal.
String _pyString(String v) => v.contains('\n') ? jsonEncode(v) : "'${_sq(v)}'";

/// A double-quoted string literal valid in Go and Java. Multiline payloads
/// use a JSON-encoded literal (its escapes are a compatible subset);
/// single-line uses a simple double-quoted literal.
String _dqString(String v) => v.contains('\n') ? jsonEncode(v) : '"${_dq(v)}"';

/// Escapes a value for embedding inside a `"..."` literal.
String _dq(String v) => _singleLine(v).replaceAll('"', r'\"');

class _Effective {
  new({
    required this.method,
    required this.url,
    required this.headers,
    required this.bodyType,
    required this.rawBody,
    required this.formFields,
    required this.binaryPath,
  });
  final String method;
  final String url;
  final Map<String, String> headers;
  final BodyType bodyType;
  final String rawBody;
  final List<MultipartFieldEntity> formFields;
  final String? binaryPath;

  /// [headers] minus Content-Type when the body is multipart — for targets
  /// (fetch, requests, net/http) whose form encoder sets the header WITH the
  /// boundary itself; an explicit boundary-less header would override it and
  /// break the upload. curl appends the boundary to an explicit header and
  /// axios spreads form.getHeaders() after ours, so those keep the row.
  Map<String, String> headersForFormEncoder() => bodyType != BodyType.multipart
      ? headers
      : {
          for (final e in headers.entries)
            if (e.key.toLowerCase() != 'content-type') e.key: e.value,
        };
}
