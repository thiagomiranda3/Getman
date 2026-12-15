// Pure clipboard classification and request edits. Never read the clipboard
// here: callers provide text only on a deliberate paste.
import 'dart:convert';

import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/curl_utils.dart';
import 'package:getman/core/utils/url_query_utils.dart';

enum PasteKind { url, curl, json, query, headers, bearer, environment, spec }

class SmartPaste {
  const SmartPaste(this.kind, this.text, [this.values = const {}]);
  final PasteKind kind;
  final String text;
  final Map<String, String> values;

  static SmartPaste? parse(String input) {
    final text = input.trim();
    if (text.isEmpty) return null;
    if (RegExp(r'^curl\s', caseSensitive: false).hasMatch(text)) {
      return SmartPaste(PasteKind.curl, text);
    }
    if (text.startsWith('{') || text.startsWith('[')) {
      try {
        final data = jsonDecode(text);
        if (data is Map<String, dynamic> &&
            (data.containsKey('openapi') || data.containsKey('swagger')) &&
            data.containsKey('paths')) {
          return SmartPaste(PasteKind.spec, text);
        }
        return SmartPaste(PasteKind.json, text);
      } on FormatException {
        // A URL can start with a variable or a bracketed IPv6 address.
        if (!text.startsWith('{{') &&
            !RegExp(r'^\[[\da-fA-F:]+\]').hasMatch(text)) {
          return null;
        }
      }
    }
    if (RegExp(r'^(?:openapi|swagger):\s*\S', multiLine: true).hasMatch(text) &&
        text.contains('\n')) {
      return SmartPaste(PasteKind.spec, text);
    }
    final bearer = RegExp(
      r'^(?:authorization:\s*)?bearer\s+(\S+)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (bearer != null) return SmartPaste(PasteKind.bearer, bearer[1]!);
    if (RegExp(r'^eyJ[\w-]+\.[\w-]+\.[\w-]*$').hasMatch(text)) {
      return SmartPaste(PasteKind.bearer, text);
    }
    final lines = const LineSplitter()
        .convert(text)
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final fields = <String, String>{};
    final header = RegExp(r'^([a-zA-Z0-9_-]+):[ \t]*(.*)$');
    if (lines.length > 1 ||
        RegExp(
          r'^[\w-]+:\s+|^(?:x-[\w-]+|accept|content-type|authorization|cookie|user-agent):',
          caseSensitive: false,
        ).hasMatch(text)) {
      for (final line in lines) {
        final m = header.firstMatch(line);
        if (m == null || m[2]!.startsWith('//')) {
          fields.clear();
          break;
        }
        fields[m[1]!] = m[2]!;
      }
      if (fields.isNotEmpty) return SmartPaste(PasteKind.headers, text, fields);
    }
    if (lines.length > 1 ||
        text.startsWith('export ') ||
        (RegExp('^[A-Z_][A-Z_0-9]*=').hasMatch(text) && !text.contains('&'))) {
      for (final line in lines) {
        if (line.startsWith('#')) continue;
        final m = RegExp(
          r'^(?:export\s+)?([A-Za-z_]\w*)\s*=\s*(.*)$',
        ).firstMatch(line);
        if (m == null) return null;
        var value = m[2]!;
        if (value.startsWith('"') || value.startsWith("'")) {
          final end = value.lastIndexOf(value[0]);
          if (end == 0) return null;
          value = value.substring(1, end);
        } else {
          value = value.split(RegExp(r'\s+#')).first.trimRight();
        }
        fields[m[1]!] = value;
      }
      if (fields.isNotEmpty) {
        return SmartPaste(PasteKind.environment, text, fields);
      }
    }
    if (RegExp(r'^\??[^:/?&=\s#]+=').hasMatch(text)) {
      return SmartPaste(
        PasteKind.query,
        text.startsWith('?') ? text : '?$text',
      );
    }
    if (!RegExp(r'\s').hasMatch(text) &&
        RegExp(
          r'^(?:https?://|//|\{\{|\[|localhost\b|[\w-]+(?:\.|:\d))',
          caseSensitive: false,
        ).hasMatch(text)) {
      return SmartPaste(PasteKind.url, text);
    }
    return null;
  }

  HttpRequestConfigEntity? apply(HttpRequestConfigEntity request) {
    switch (kind) {
      case PasteKind.url:
        return request.copyWith(url: text);
      case PasteKind.curl:
        return CurlUtils.parse(text, id: request.id);
      case PasteKind.environment:
      case PasteKind.spec:
        return null;
      case PasteKind.json:
        return request.withBodyType(BodyType.raw).copyWith(body: text);
      case PasteKind.query:
        final params = UrlQueryUtils.parseQuery(text);
        final names = params.map((p) => p.key).toSet();
        return request.copyWith(
          params: [
            ...request.params.where((p) => !names.contains(p.key)),
            ...params,
          ],
        );
      case PasteKind.headers:
      case PasteKind.bearer:
        final names = {
          if (kind == PasteKind.bearer) 'authorization',
          for (final key in values.keys) key.toLowerCase(),
        };
        return request.copyWith(
          headers: {
            for (final e in request.headers.entries)
              if (!names.contains(e.key.toLowerCase())) e.key: e.value,
            ...values,
          },
          disabledHeaderKeys: request.disabledHeaderKeys
              .where((k) => !names.contains(k.toLowerCase()))
              .toSet(),
          auth: kind == PasteKind.bearer
              ? AuthConfig(type: AuthType.bearer, token: text).toMap()
              : request.auth,
        );
    }
  }
}
