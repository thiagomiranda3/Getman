// Full-access wire conversions. Request patches preserve absent fields.
// Local files can only be selected through the existing platform picker.
import 'dart:convert';

import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/features/mcp/domain/agent_diagnostics.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';

extension CommandInput on AgentJson {
  String? string(String field) => this[field] as String?;
  String require(String key) {
    final v = string(key);
    if (v == null || v.trim().isEmpty) throw FormatException('Missing $key');
    return v;
  }

  Map<String, String>? strings(String field) =>
      (this[field] as AgentJson?)?.cast<String, String>();
  int index(int length) {
    final v = this['index'] as int?;
    if (v == null || v < 0 || v >= length) {
      throw const FormatException('Invalid index');
    }
    return v;
  }

  AgentJson page(String key, Iterable<AgentJson> rows) {
    final offset = this['offset'] as int? ?? 0;
    final limit = (this['limit'] as int? ?? 100).clamp(1, 250);
    final items = rows.skip(offset).take(limit + 1).toList();
    return {
      key: items.take(limit).toList(),
      if (items.length > limit) 'nextOffset': offset + limit,
    };
  }

  ({Map<String, String> values, Set<String> secrets}) variables(
    Map<String, String> old,
    Set<String> secrets,
  ) {
    final next = {...old, ...?strings('variables')};
    (this['remove'] as List<Object?>?)?.forEach(next.remove);
    if (next.keys.any((k) => k.trim().isEmpty)) {
      throw const FormatException('Blank variable name');
    }
    final flags =
        (this['secretKeys'] as List<Object?>?)?.cast<String>().toSet() ??
        secrets;
    return (values: next, secrets: flags.intersection(next.keys.toSet()));
  }
}

HttpRequestConfigEntity patchRequest(
  HttpRequestConfigEntity current,
  AgentJson args,
) {
  final bodyType = args.string('bodyType');
  final kind = args.string('protocol');
  final auth = args.strings('auth');
  final headers = args.strings('headers');
  final fields = args.strings('form');
  if (auth != null &&
      auth.isNotEmpty &&
      !AuthType.values.any((v) => v.wire == auth['type'])) {
    throw const FormatException('Unknown auth type');
  }
  final config = bodyType == null
      ? current
      : current.withBodyType(BodyType.values.byName(bodyType));
  if (fields != null &&
      config.bodyType != BodyType.multipart &&
      config.bodyType != BodyType.urlencoded) {
    throw const FormatException('Use multipart or urlencoded with form');
  }
  return config.copyWith(
    method: args.string('method'),
    url: args.string('url'),
    auth: auth,
    headers: headers,
    body: args.string('body'),
    disabledParams: args.containsKey('url') ? const [] : null,
    disabledHeaderKeys: headers == null ? null : const {},
    kind: kind == null ? null : RequestKind.values.byName(kind),
    graphqlVariables: args.string('graphqlVariables'),
    formFields: fields?.entries
        .map((e) => MultipartFieldEntity(name: e.key, value: e.value))
        .toList(),
    scripts: config.scripts.copyWith(
      preRequest: args.string('preRequest'),
      postResponse: args.string('postResponse'),
      preRequestEnabled: args['preRequestEnabled'] as bool?,
      postResponseEnabled: args['postResponseEnabled'] as bool?,
    ),
  );
}

AgentJson requestData(HttpRequestConfigEntity c) => {
  'method': c.method,
  'url': c.url,
  'headers': c.headers,
  'disabledHeaders': c.disabledHeaderKeys.toList(),
  'protocol': c.kind.name,
  'auth': c.auth,
  'body': c.body,
  'bodyType': c.bodyType.name,
  'graphqlVariables': c.graphqlVariables,
  'formFields': [
    for (final f in c.formFields)
      {'name': f.name, 'value': f.value, 'file': f.isFile},
  ],
  'preRequest': c.scripts.preRequest,
  'postResponse': c.scripts.postResponse,
  'preRequestEnabled': c.scripts.preRequestEnabled,
  'postResponseEnabled': c.scripts.postResponseEnabled,
};

AgentJson readResponse(HttpResponseEntity response, AgentJson args) {
  // Do not pass a local storage or transfer notice off as server data.
  if (!response.hasCompleteBody) {
    if ((args['offset'] as int? ?? 0) != 0) {
      throw const FormatException('Offset exceeds body length');
    }
    return {
      ...responseMetrics(response),
      'headers': response.headers,
      'encoding': 'text',
      'body': '',
      'length': 0,
      'bodyUnavailable': response.bodyIssue!.name,
    };
  }
  final bytes = response.bodyBytes;
  final length = bytes == null
      ? response.body.length
      : ((bytes.length + 2) ~/ 3) * 4;
  final start = args['offset'] as int? ?? 0;
  if (start > length) {
    throw const FormatException('Offset exceeds body length');
  }
  var end = (start + (args['limit'] as int? ?? 16384).clamp(1, 65536)).clamp(
    0,
    length,
  );
  // Encode only the requested range, aligned to a base64 block.
  if (bytes != null) {
    final block = start ~/ 4;
    final chunk = base64Encode(
      bytes.sublist(
        (block * 3).clamp(0, bytes.length),
        (((end + 3) ~/ 4) * 3).clamp(0, bytes.length),
      ),
    );
    return {
      ...responseMetrics(response),
      'headers': response.headers,
      'encoding': 'base64',
      'body': chunk.substring(start - block * 4, end - block * 4),
      'length': length,
      if (end < length) 'nextOffset': end,
    };
  }
  final body = response.body;
  if (end < body.length &&
      body.codeUnitAt(end) >= 0xdc00 &&
      body.codeUnitAt(end) <= 0xdfff) {
    end++;
  }
  return {
    ...responseMetrics(response),
    'headers': response.headers,
    'encoding': 'text',
    'body': body.substring(start, end),
    'length': body.length,
    if (end < body.length) 'nextOffset': end,
  };
}
