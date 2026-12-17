// Decode request metadata, content types and header flags.
part of 'package:getman/core/utils/postman/postman_collection_mapper.dart';

HttpRequestConfigEntity _requestToConfig(
  Map<String, dynamic> request,
) {
  final method = request['method']?.toString().toUpperCase() ?? 'GET';
  final rawUrl = _parseUrl(request['url']);
  final structuredQuery = _parseQueryList(request['url']);
  // If Postman gave us a structured query block, it wins — merge into the
  // raw URL's query portion. Otherwise keep raw as-is.
  final mergedUrl = structuredQuery == null
      ? rawUrl
      : UrlQueryUtils.replaceQuery(rawUrl, structuredQuery.params);
  final headers = _parseHeaders(request['header']);
  final body = _parseBody(request['body']);
  return HttpRequestConfigEntity(
    scripts: RequestScriptsJson.fromJson(request['x-getman-scripts']),
    id: _uuid.v4(),
    method: method,
    url: mergedUrl,
    headers: _withImpliedContentType(
      headers.headers,
      body.bodyType,
      body.body,
      request['body'],
    ),
    disabledHeaderKeys: headers.disabledKeys,
    disabledParams: structuredQuery?.parked ?? const [],
    auth: _parseAuth(request['auth']),
    body: body.body,
    bodyType: body.bodyType,
    formFields: body.formFields,
    bodyFilePath: body.bodyFilePath,
    graphqlVariables: body.graphqlVariables,
    kind: _parseKind(request['_getman_kind']),
  );
}

/// Postman exports omit its auto-generated headers, so a raw JSON request
/// arrives with no Content-Type row — and Getman's code-gen would then ship
/// a header-less curl that Bruno/Postman import as text. Materialize the
/// row Postman itself sends: the raw `options.raw.language` hint (json/xml/
/// html/javascript/text) wins; a hint-less raw body that parses as JSON is
/// json, anything else text/plain; structured bodies get their body-type
/// default. Never touches an existing row (even a disabled one) and adds
/// nothing for a bodyless request or an empty raw body.
Map<String, String> _withImpliedContentType(
  Map<String, String> headers,
  BodyType bodyType,
  String rawBody,
  dynamic body,
) {
  if (HeaderUtils.hasHeader(headers, BodyTypeUtils.contentTypeHeader)) {
    return headers;
  }
  if (bodyType != BodyType.raw) {
    return BodyTypeUtils.withDefaultContentType(headers, bodyType);
  }
  if (rawBody.isEmpty) return headers;
  final options = body is Map ? body['options'] : null;
  final raw = options is Map ? options['raw'] : null;
  final language = raw is Map ? raw['language'] : null;
  final mime = switch (language?.toString().toLowerCase()) {
    'json' => 'application/json',
    'xml' => 'application/xml',
    'html' => 'text/html',
    'javascript' => 'application/javascript',
    'text' => 'text/plain',
    _ => _looksLikeJson(rawBody) ? 'application/json' : 'text/plain',
  };
  return {BodyTypeUtils.contentTypeHeader: mime, ...headers};
}

bool _looksLikeJson(String text) {
  try {
    jsonDecode(text);
    return true;
  } on FormatException {
    return false;
  }
}

/// Parses the `_getman_kind` vendor key back into a [RequestKind].
/// Lenient: absent, non-string, or unknown values all read as HTTP —
/// real Postman exports never carry the key.
RequestKind _parseKind(dynamic raw) {
  if (raw == null) return RequestKind.http;
  final name = raw.toString().toLowerCase();
  for (final kind in RequestKind.values) {
    if (kind.name.toLowerCase() == name) return kind;
  }
  return RequestKind.http;
}

/// Headers plus which of them Postman marked `disabled: true` — disabled
/// entries are KEPT in the map (order preserved) and their keys recorded,
/// matching Getman's own disabled-header model.
({Map<String, String> headers, Set<String> disabledKeys}) _parseHeaders(
  dynamic header,
) {
  final result = <String, String>{};
  final disabled = <String>{};
  if (header is List) {
    for (final entry in header.whereType<Map<dynamic, dynamic>>()) {
      final key = entry['key'];
      final value = entry['value'];
      if (key is! String || key.isEmpty) continue;
      result[key] = value is String ? value : (value?.toString() ?? '');
      // Later occurrences win the flag too: a common Postman shape parks a
      // disabled variant of a header above the live one — the surviving
      // (last) value must not inherit the earlier row's disabled mark, or
      // the imported header is silently never sent.
      if (_truthy(entry['disabled'])) {
        disabled.add(key);
      } else {
        disabled.remove(key);
      }
    }
  }
  return (headers: result, disabledKeys: disabled);
}
