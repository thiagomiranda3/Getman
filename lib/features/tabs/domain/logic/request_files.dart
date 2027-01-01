// HAR import and the plain-text request subset of .http/.rest files.
// Never execute embedded client scripts or read external body files.
import 'dart:convert';

import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_methods.dart';
import 'package:getman/core/utils/body_type_utils.dart';
import 'package:getman/features/tabs/domain/logic/http_file_form.dart';
import 'package:uuid/uuid.dart';

typedef ImportedRequest = ({String name, HttpRequestConfigEntity config});
typedef RequestFile = ({bool har, String text, bool sensitive});
typedef ImportedRequests = ({List<ImportedRequest> items, int skipped});

String _encodedPair(String key, String value) =>
    '${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(value)}';

ImportedRequests readRequests(RequestFile file) {
  final items = <ImportedRequest>[];
  var skipped = 0;
  const uuid = Uuid();
  void add(
    String name,
    String method,
    String url,
    Map<String, String> headers,
    String body, {
    List<MultipartFieldEntity>? formFields,
  }) {
    if (!HttpMethods.all.contains(method) ||
        url.isEmpty ||
        url.contains(RegExp(r'[\r\n]'))) {
      skipped++;
      return;
    }
    headers.removeWhere(
      (k, _) =>
          {
            'content-length',
            'host',
            'transfer-encoding',
            'connection',
          }.contains(k.toLowerCase()) ||
          k.startsWith(':') ||
          file.har &&
              !file.sensitive &&
              RegExp(
                'authorization|cookie|key|secret|token',
                caseSensitive: false,
              ).hasMatch(k),
    );
    items.add((
      name: name.isEmpty ? "$method ${url.split('?').first}" : name,
      config: HttpRequestConfigEntity(
        id: uuid.v4(),
        url: file.har && !file.sensitive
            ? Uri.parse(url).replace(userInfo: '').toString()
            : url,
        method: method,
        headers: headers,
        body: formFields == null ? body : '',
        bodyType: formFields == null ? BodyType.raw : BodyType.urlencoded,
        formFields: formFields ?? const [],
      ),
    ));
  }

  final text = file.text;
  final malformed = file.har
      ? _readHar(text, file.sensitive, add)
      : _readHttp(text, add);
  return (items: items, skipped: skipped + malformed);
}

typedef _AddRequest = void Function(
  String name,
  String method,
  String url,
  Map<String, String> headers,
  String body, {
  List<MultipartFieldEntity>? formFields,
});

int _readHar(String text, bool sensitive, _AddRequest add) {
  var skipped = 0;

  final doc = jsonDecode(text);
  if (doc is! Map ||
      doc['log'] is! Map ||
      (doc['log'] as Map)['entries'] is! List) {
    throw const FormatException();
  }
  for (final entry in (doc['log'] as Map)['entries'] as List) {
    if (entry is! Map || entry['request'] is! Map) {
      skipped++;
      continue;
    }
    final r = entry['request'] as Map;
    final headers = <String, String>{};
    if (r['headers'] is List) {
      for (final h in r['headers'] as List) {
        if (h is Map && h['name'] is String && h['value'] is String) {
          headers[h['name'] as String] = h['value'] as String;
        }
      }
    }
    if (sensitive &&
        r['cookies'] is List &&
        !headers.keys.any((k) => k.toLowerCase() == 'cookie')) {
      final pairs = [
        for (final c in r['cookies'] as List)
          if (c is Map && c['name'] is String && c['value'] is String)
            "${c['name']}=${c['value']}",
      ];
      if (pairs.isNotEmpty) headers['Cookie'] = pairs.join('; ');
    }
    final post = r['postData'];
    var body = '';
    if (post is Map) {
      final type = post['mimeType']?.toString() ?? '';
      if (type.isNotEmpty &&
          !headers.keys.any((k) => k.toLowerCase() == 'content-type')) {
        headers['Content-Type'] = type;
      }
      if (post['text'] is String) {
        body = post['text'] as String;
      } else if (post['params'] is List && type.contains('urlencoded')) {
        body = [
          for (final p in post['params'] as List)
            if (p is Map)
              _encodedPair(
                p['name']?.toString() ?? '',
                p['value']?.toString() ?? '',
              ),
        ].join('&');
      } else if (post['params'] != null) {
        skipped++;
        continue;
      }
    }
    final url = r['url']?.toString() ?? '';
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !uri.hasAuthority ||
        !{'http', 'https'}.contains(uri.scheme)) {
      skipped++;
      continue;
    }
    add('', r['method']?.toString().toUpperCase() ?? '', url, headers, body);
  }
  return skipped;
}

final _externalBody = RegExp(r'^(?:< |> |<\s*%|>\s*%)', multiLine: true);

// One line break separates external requests. Getman writes two. Consume
// only this boundary and leave the body's own line endings intact.
String _inlineBody(List<String> lines, int start, {required bool last}) {
  final body = lines.skip(start).join('\n');
  if (last) return body;
  for (final boundary in ['\r\n\r\n', '\n\n', '\r\n', '\n']) {
    if (body.endsWith(boundary)) {
      return body.substring(0, body.length - boundary.length);
    }
  }
  return body;
}

// An ampersand can start a header name. A colon inside a query value
// (e.g. &next=https://...) is part of the URL, not a header delimiter.
final _ampersandHeader = RegExp(r'^&[^:=\s]*:(?:\s|$)');

bool _queryContinuation(String line) =>
    line.startsWith('?') ||
    (line.startsWith('&') && !_ampersandHeader.hasMatch(line));

bool _ambiguousHeader(String key) =>
    key.isEmpty ||
    key != key.trim() ||
    key.contains(':') ||
    key.startsWith('###') ||
    _queryContinuation('$key:');

int _readHttp(String text, _AddRequest add) {
  var skipped = 0;

  final vars = <String, String>{};
  final separator = RegExp(r'^###([^\n]*)', multiLine: true);
  final blocks = text.split(separator);
  final titles = ['', for (final m in separator.allMatches(text)) m[1]!.trim()];
  for (var i = 0; i < blocks.length; i++) {
    final lines = blocks[i].split('\n');
    var name = titles[i];
    var row = 0;
    while (row < lines.length) {
      final line = lines[row].trim();
      if (line.startsWith('@') && line.contains('=')) {
        vars[line.substring(1, line.indexOf('=')).trim()] = line
            .substring(line.indexOf('=') + 1)
            .trim();
      } else if (line.startsWith('# @name ')) {
        name = line.substring(8).trim();
      } else if (line.isNotEmpty &&
          !line.startsWith('#') &&
          !line.startsWith('//')) {
        break;
      }
      row++;
    }
    if (row == lines.length) continue;
    final first = RegExp(r'^([A-Za-z]+)\s+(.+?)(?:\s+HTTP/[\d.]+)?$')
        .firstMatch(lines[row++].trim());
    if (first == null) {
      skipped++;
      continue;
    }
    String expand(String value) => value.replaceAllMapped(
      RegExp(r'\{\{([^{}]+)\}\}'),
      (m) => vars[m[1]!.trim()] ?? m[0]!,
    );
    var url = first[2]!;
    final headers = <String, String>{};
    var valid = true;
    while (row < lines.length && lines[row].trim().isNotEmpty) {
      final h = lines[row++].trim();
      if (_queryContinuation(h)) {
        url += h;
        continue;
      }
      final at = h.indexOf(':');
      if (at < 1) {
        valid = false;
        break;
      }
      headers[h.substring(0, at).trim()] = expand(h.substring(at + 1).trim());
    }
    final body = _inlineBody(lines, row + 1, last: i == blocks.length - 1);
    if (!valid || _externalBody.hasMatch(body)) {
      skipped++;
      continue;
    }
    final form = headers.entries.any(
      (e) =>
          e.key.toLowerCase() == 'content-type' &&
          e.value.toLowerCase() ==
              BodyTypeUtils.defaultContentType(BodyType.urlencoded),
    );
    final fields = form ? readHttpForm(body, expand) : null;
    add(
      name,
      first[1]!.toUpperCase(),
      expand(url),
      headers,
      fields == null ? expand(body) : '',
      formFields: fields,
    );
  }
  return skipped;
}

String writeHttp(Iterable<ImportedRequest> requests) => requests
    .map((item) {
      final c = item.config;
      final body = switch (c.bodyType) {
        BodyType.raw => c.body,
        BodyType.none => '',
        BodyType.graphql => jsonEncode({
          'query': c.body,
          if (c.graphqlVariables.trim().isNotEmpty)
            'variables': jsonDecode(c.graphqlVariables),
        }),
        BodyType.urlencoded => writeHttpForm(c.activeFormFields),
        _ => throw const FormatException(),
      };
      final headers = Map.of(c.enabledHeaders);
      if (c.bodyType == BodyType.urlencoded || c.bodyType == BodyType.graphql) {
        BodyTypeUtils.applyContentType(headers, c.bodyType);
      }
      if (!HttpMethods.all.contains(c.method) ||
          c.url.trim().isEmpty ||
          headers.keys.any(_ambiguousHeader) ||
          _externalBody.hasMatch(body) ||
          RegExp('^###', multiLine: true).hasMatch(body) ||
          [
            c.url,
            ...headers.keys,
            ...headers.values,
          ].any((v) => v.contains(RegExp(r'[\r\n]')))) {
        throw const FormatException();
      }
      return [
        '### ${item.name.replaceAll(RegExp(r'[\r\n]'), ' ')}',
        '${c.method} ${c.url}',
        for (final e in headers.entries) '${e.key}: ${e.value}',
        '',
        body,
      ].join('\n');
    })
    .join('\n\n');
