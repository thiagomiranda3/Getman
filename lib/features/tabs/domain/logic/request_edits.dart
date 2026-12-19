// Selective restoration and Playground merge use the same sections.
// Preserve literal query order, duplicate keys, disabled rows and fragments.
import 'dart:convert';

import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/core/utils/http_url.dart';

enum RequestPart { address, params, headers, auth, body, pre, post }

String _fragment(String url) =>
    url.contains('#') ? url.substring(url.indexOf('#')) : '';
String _query(String url) {
  final text = url.split('#').first;
  return text.contains('?') ? text.substring(text.indexOf('?')) : '';
}

String _base(String url) => url.split(RegExp('[?#]')).first;

HttpRequestConfigEntity mergeRequest(
  HttpRequestConfigEntity target,
  HttpRequestConfigEntity source,
  Set<RequestPart> parts,
) {
  final address = parts.contains(RequestPart.address) ? source : target;
  final params = parts.contains(RequestPart.params) ? source : target;
  final headers = parts.contains(RequestPart.headers) ? source : target;
  final body = parts.contains(RequestPart.body) ? source : target;
  final pre = parts.contains(RequestPart.pre) ? source.scripts : target.scripts;
  final post = parts.contains(RequestPart.post)
      ? source.scripts
      : target.scripts;
  return target.copyWith(
    method: address.method,
    kind: address.kind,
    url: _base(address.url) + _query(params.url) + _fragment(address.url),
    disabledParams: params.disabledParams,
    headers: headers.headers,
    disabledHeaderKeys: headers.disabledHeaderKeys,
    auth: parts.contains(RequestPart.auth) ? source.auth : target.auth,
    bodyType: body.bodyType,
    body: body.body,
    graphqlVariables: body.graphqlVariables,
    formFields: body.formFields,
    bodyFilePath: body.bodyFilePath,
    scripts: target.scripts.copyWith(
      preRequest: pre.preRequest,
      preRequestEnabled: pre.preRequestEnabled,
      postResponse: post.postResponse,
      postResponseEnabled: post.postResponseEnabled,
      apiVersion: parts.containsAll({RequestPart.pre, RequestPart.post})
          ? source.scripts.apiVersion
          : target.scripts.apiVersion,
    ),
  );
}

Set<RequestPart> changedParts(
  HttpRequestConfigEntity target,
  HttpRequestConfigEntity source,
) => {
  for (final part in RequestPart.values)
    if (mergeRequest(target, source, {part}) != target) part,
};

Iterable<String> requestStrings(
  HttpRequestConfigEntity c, {
  bool active = false,
}) sync* {
  yield c.url;
  for (final entry in (active ? c.enabledHeaders : c.headers).entries) {
    yield entry.key;
    yield entry.value;
  }
  yield* c.auth.values;
  if (!active || c.bodyType == BodyType.raw || c.bodyType == BodyType.graphql) {
    yield c.body;
  }
  if (!active || c.bodyType == BodyType.graphql) yield c.graphqlVariables;
  if (!active ||
      c.bodyType == BodyType.multipart ||
      c.bodyType == BodyType.urlencoded) {
    for (final f in c.formFields) {
      yield f.name;
      yield f.value;
    }
  }
  if (!active) {
    for (final p in c.disabledParams) {
      yield p.key;
      yield p.value;
    }
    yield c.scripts.preRequest;
    yield c.scripts.postResponse;
  }
}

Set<String> references(
  Iterable<String> inputs, {
  Map<String, String> variables = const {},
}) {
  final out = <String>{};
  for (final value in inputs) {
    for (final v in EnvironmentResolver.findVariables(value)) {
      final key = EnvironmentResolver.sourceKey(v.name, variables);
      if (!EnvironmentResolver.isDynamic(key) || variables.containsKey(key)) {
        out.add(key);
      }
    }
  }
  return out;
}

String renameToken(
  String value,
  String from,
  String to, {
  Map<String, String> variables = const {},
}) {
  // Copy each unchanged span once. Replacing backwards builds a complete
  // intermediate request per occurrence on large generated payloads.
  StringBuffer? output;
  var start = 0;
  for (final v in EnvironmentResolver.findVariables(value)) {
    final source = EnvironmentResolver.sourceKey(v.name, variables);
    // A new exact definition must never take over an existing transform.
    if (v.name == to && source != from) throw const FormatException();
    if (source != from) continue;
    final prefix = source == v.name
        ? ''
        : v.name.substring(0, v.name.indexOf(':') + 1);
    final next = '$prefix$to';
    // Renaming x to y must not turn a transform into a literal $url:y key.
    if (variables.containsKey(next) && next != from) {
      throw const FormatException();
    }
    (output ??= StringBuffer())
      ..write(value.substring(start, v.start))
      ..write('{{$next}}');
    start = v.end;
  }
  if (output == null) return value;
  output.write(value.substring(start));
  return output.toString();
}

HttpRequestConfigEntity renameReferences(
  HttpRequestConfigEntity c,
  String from,
  String to, {
  Map<String, String> variables = const {},
}) {
  String rename(String s) => renameToken(s, from, to, variables: variables);
  final headers = {
    for (final e in c.headers.entries) rename(e.key): rename(e.value),
  };
  if (headers.length != c.headers.length) throw const FormatException();
  return c.copyWith(
    url: rename(c.url),
    body: rename(c.body),
    graphqlVariables: rename(c.graphqlVariables),
    headers: headers,
    disabledHeaderKeys: c.disabledHeaderKeys.map(rename).toSet(),
    auth: c.auth.map((k, v) => MapEntry(k, rename(v))),
    disabledParams: [
      for (final p in c.disabledParams)
        p.copyWith(key: rename(p.key), value: rename(p.value)),
    ],
    formFields: [
      for (final f in c.formFields)
        f.copyWith(name: rename(f.name), value: rename(f.value)),
    ],
    scripts: c.scripts.copyWith(
      preRequest: rename(c.scripts.preRequest),
      postResponse: rename(c.scripts.postResponse),
    ),
  );
}

enum CheckIssue { url, variable, header, json, body }

typedef Preflight = ({
  HttpRequestConfigEntity request,
  Map<String, String> variables,
});
Map<CheckIssue, Set<String>> checkRequest(Preflight input) {
  final c = input.request;
  final vars = input.variables;
  String resolve(String s) => EnvironmentResolver.resolve(s, vars);
  final issues = <CheckIssue, Set<String>>{};
  void warn(CheckIssue issue, [String detail = '']) =>
      (issues[issue] ??= {}).add(detail);
  final addr = withHttpScheme(resolve(c.url));
  final uri = Uri.tryParse(addr);
  if (uri == null ||
      !{'https', 'http'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.host.contains('%20')) {
    warn(CheckIssue.url);
  }
  for (final text in requestStrings(c, active: true)) {
    if (text.contains('{{')) {
      for (final name in references([resolve(text)], variables: vars)) {
        warn(CheckIssue.variable, name);
      }
    }
  }
  final keys = <String>{};
  var json = c.bodyType == BodyType.raw;
  for (final e in c.enabledHeaders.entries) {
    final key = resolve(e.key).trim().toLowerCase();
    if (!keys.add(key) ||
        key.isEmpty ||
        key.contains(RegExp(r'[\s:]')) ||
        resolve(e.value).contains(RegExp(r'[\r\n]'))) {
      warn(CheckIssue.header, e.key);
    }
    if (key == 'content-type') {
      json = resolve(e.value).toLowerCase().contains('json');
    }
  }
  final graphql = c.bodyType == BodyType.graphql;
  final body = graphql ? c.graphqlVariables : c.body;
  if ((graphql || json && c.bodyType == BodyType.raw) &&
      body.trim().isNotEmpty) {
    try {
      final data = jsonDecode(resolve(body));
      if (graphql && data is! Map) warn(CheckIssue.json);
    } on FormatException {
      warn(CheckIssue.json);
    }
  }
  if (graphql && c.body.trim().isEmpty ||
      c.bodyType == BodyType.binary && (c.bodyFilePath ?? '').isEmpty ||
      c.bodyType == BodyType.multipart &&
          c.formFields.any((f) => f.isFile && (f.filePath ?? '').isEmpty) ||
      json && {BodyType.multipart, BodyType.urlencoded}.contains(c.bodyType)) {
    warn(CheckIssue.body);
  }
  return issues;
}
