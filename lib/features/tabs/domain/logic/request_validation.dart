// Check the same enabled templates as the HTTP serializer. Group diagnostics by
// editor, keeping only template names and source coordinates, never resolved
// values, exception messages, file paths or malformed header contents.
import 'dart:convert';

import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/core/utils/http_url.dart';
import 'package:getman/core/utils/url_query_utils.dart';
import 'package:getman/features/tabs/domain/logic/json_body_validation.dart';

enum CheckField {
  url,
  params,
  auth,
  headers,
  inheritedHeaders,
  body,
  query,
  variables,
  form,
}

/// Stable categories for the compact preflight used by the MCP workspace.
enum CheckIssue { url, variable, header, json, body }

enum CheckReason {
  url(CheckIssue.url),
  variable(CheckIssue.variable),
  literalHeader(CheckIssue.header),
  header(CheckIssue.header),
  duplicateHeader(CheckIssue.header),
  headerValue(CheckIssue.header),
  json(CheckIssue.json),
  jsonValue(CheckIssue.json),
  object(CheckIssue.json),
  emptyQuery(CheckIssue.body),
  file(CheckIssue.body),
  contentType(CheckIssue.body);

  new(this.category);
  final CheckIssue category;
}

typedef Preflight = ({
  HttpRequestConfigEntity request,
  Map<String, String> variables,
});
typedef FieldPreflight = ({
  HttpRequestConfigEntity request,
  Map<String, String> variables,
  // FolderChain.apply prepends the effective inherited headers.
  int inheritedHeaders,
});
typedef RequestWarnings = Map<CheckField, FieldWarnings>;

class FieldWarnings {
  new _();

  final issues = <CheckReason>{};
  final variables = <String>{};
  final rows = <int>{};
  ({int line, int column})? position;

  // Bound the worker result and the amount of text in each warning.
  static const _limit = 12;
  static final _control = RegExp(r'[\x00-\x1F\x7F]');

  void _add(CheckReason issue, [int? row]) {
    issues.add(issue);
    if (row != null && rows.length < _limit) rows.add(row);
  }

  void _name(String name) {
    if (name.length <= 64 && !_control.hasMatch(name)) variables.add(name);
  }
}

/// Non-interactive callers use only the counts per category. Keep their sets
/// separate from the bounded, display-safe details sent to the request editor.
Map<CheckIssue, Set<String>> checkRequest(Preflight input) {
  final summary = <CheckIssue, Set<String>>{};
  _Check((
    request: input.request,
    variables: input.variables,
    inheritedHeaders: 0,
  ), summary: summary).run();
  return summary;
}

RequestWarnings checkRequestFields(FieldPreflight input) => _Check(input).run();

class _Check {
  new(this.input, {this.summary});
  final FieldPreflight input;
  final Map<CheckIssue, Set<String>>? summary;
  final warnings = <CheckField, FieldWarnings>{};
  HttpRequestConfigEntity get request => input.request;
  FieldWarnings _at(CheckField field) => warnings[field] ??= FieldWarnings._();

  RequestWarnings run() {
    address();
    auth();
    headers();
    body();
    return warnings;
  }

  void _warn(
    CheckField field,
    CheckReason reason, {
    int? row,
    String detail = '',
  }) {
    _at(field)._add(reason, row);
    final compact = summary;
    if (compact != null) (compact[reason.category] ??= {}).add(detail);
  }

  // Resolving a nested alias can yield tokens whose names are themselves
  // secrets. Check the expansion but only name unknowns in the raw template.
  String _inspect(String source, CheckField field, [int? row]) {
    if (!source.contains('{{')) return source;
    final vars = input.variables;
    final resolved = EnvironmentResolver.resolve(source, vars);
    if (!resolved.contains('{{')) return resolved;
    final unresolved = EnvironmentResolver.findVariables(resolved)
        .map((v) => EnvironmentResolver.sourceKey(v.name, vars))
        .where((k) => !EnvironmentResolver.isDynamic(k) || vars.containsKey(k));
    if (unresolved.isEmpty) return resolved;
    final item = _at(field).._add(CheckReason.variable, row);
    final compact = summary;
    if (compact != null) {
      (compact[CheckIssue.variable] ??= {}).addAll(unresolved);
      return resolved;
    }
    for (final token in EnvironmentResolver.findVariables(source)) {
      if (item.variables.length >= FieldWarnings._limit) break;
      if (!EnvironmentResolver.isDefined(token.name, vars)) {
        item._name(EnvironmentResolver.sourceKey(token.name, vars));
      }
    }
    return resolved;
  }

  void address() {
    final parts = UrlQueryUtils.parse(request.url.trim());
    final base = withHttpScheme(_inspect(parts.base, CheckField.url));
    final uri = Uri.tryParse(base);
    // A missing base variable already explains an absent scheme and host.
    if (!(base.startsWith('{{') && warnings.containsKey(CheckField.url)) &&
        (uri == null ||
            !{'http', 'https'}.contains(uri.scheme) ||
            uri.host.isEmpty ||
            uri.host.contains('%20') ||
            uri.port <= 0 ||
            uri.port > 65535)) {
      _warn(CheckField.url, CheckReason.url);
    }
    for (final pair in parts.params) {
      _inspect(pair.key, CheckField.params);
      _inspect(pair.value, CheckField.params);
    }
  }

  void auth() {
    for (final text in request.auth.values) {
      _inspect(text, CheckField.auth);
    }
  }

  static final _headerToken = RegExp(r"^[!#$%&'*+\-.^_\x60|~a-zA-Z0-9]+$");
  static final _lineBreak = RegExp(r'[\r\n]');
  bool _json = true;

  void headers() {
    final keys = <String, int?>{};
    for (final (i, entry) in request.headers.entries.indexed) {
      if (request.disabledHeaderKeys.contains(entry.key)) continue;
      final inherited = i < input.inheritedHeaders;
      final field = inherited
          ? CheckField.inheritedHeaders
          : CheckField.headers;
      final row = inherited ? null : i - input.inheritedHeaders + 1;
      final name = entry.key.trim().toLowerCase();
      void invalid(CheckReason reason) =>
          _warn(field, reason, row: row, detail: entry.key);
      // Header keys are sent literally. Even a defined token is invalid here.
      if (EnvironmentResolver.findVariables(entry.key).isNotEmpty) {
        invalid(CheckReason.literalHeader);
      } else if (!_headerToken.hasMatch(entry.key)) {
        invalid(CheckReason.header);
      }
      if (keys.containsKey(name)) {
        _at(field)._add(CheckReason.duplicateHeader, keys[name]);
        invalid(CheckReason.duplicateHeader);
      } else {
        keys[name] = row;
      }
      final value = _inspect(entry.value, field, row);
      if (_lineBreak.hasMatch(value)) {
        invalid(CheckReason.headerValue);
      }
      if (name != 'content-type') continue;
      final mime = value.split(';').first.trim().toLowerCase();
      _json = mime == 'application/json' || mime.endsWith('+json');
      if (_json &&
          (request.bodyType == BodyType.multipart ||
              request.bodyType == BodyType.urlencoded)) {
        _warn(field, CheckReason.contentType, row: row);
      }
    }
  }

  void body() {
    switch (request.bodyType) {
      case BodyType.none:
        return;
      case BodyType.raw:
        final text = _inspect(request.body, CheckField.body);
        if (_json) _checkJson(CheckField.body, request.body, text);
      case BodyType.graphql:
        if (_inspect(request.body, CheckField.query).trim().isEmpty) {
          _warn(CheckField.query, CheckReason.emptyQuery);
        }
        final raw = request.graphqlVariables;
        _checkJson(
          CheckField.variables,
          raw,
          _inspect(raw, CheckField.variables),
        );
      case BodyType.binary:
        if ((request.bodyFilePath ?? '').isEmpty) {
          _warn(CheckField.body, CheckReason.file);
        }
      case BodyType.multipart:
      case BodyType.urlencoded:
        for (final (i, f) in request.activeFormFields.indexed) {
          _inspect(f.name, CheckField.form, i + 1);
          if (!f.isFile) _inspect(f.value, CheckField.form, i + 1);
          if (request.bodyType == BodyType.multipart &&
              f.isFile &&
              (f.filePath ?? '').isEmpty) {
            _warn(CheckField.form, CheckReason.file, row: i + 1);
          }
        }
    }
  }

  void _checkJson(CheckField field, String source, String text) {
    if (text.trim().isEmpty) return;
    try {
      final data = jsonDecode(text);
      if (field == CheckField.variables && data is! Map) {
        _warn(field, CheckReason.object);
      }
    } on FormatException {
      // Source coordinates are only meaningful if the template itself fails.
      // A missing unquoted variable needs one correction, not two warnings.
      final syntax = validateJsonBody(source);
      if (syntax != null) {
        _warn(field, CheckReason.json);
        _at(field).position = (line: syntax.line, column: syntax.column);
      } else if (warnings[field]?.issues.contains(CheckReason.variable) !=
          true) {
        _warn(field, CheckReason.jsonValue);
      }
    }
  }
}
