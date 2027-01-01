// Stateless, local conversions. Large inputs run outside the UI isolate.
// No decoded value, pasted text or HMAC key is persisted or logged.
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:getman/core/processing/engine.dart';
import 'package:getman/core/utils/json_utils.dart';
import 'package:getman/features/developer_toolbox/domain/developer_tool.dart';
import 'package:uuid/uuid.dart';

class LocalToolboxRepository implements ToolboxRepository {
  const new();
  @override
  Future<ToolResults> convert(ToolInput input) async {
    if (input.text.length + input.key.length > 64 * 1024) {
      if (input.tool == DeveloperTool.json) {
        if (input.text.length > kJsonFormatMaxUnits) {
          throw const FormatException('JSON formatting limit exceeded');
        }
        final result = await processDocument<String>(
          input.operation == ToolOperation.minify
              ? DocumentTask.minify
              : DocumentTask.pretty,
          input.text,
        );
        if (result != null) {
          if (result.length > kJsonFormatMaxUnits) {
            throw const FormatException('JSON formatting limit exceeded');
          }
          return {ToolOutput.result: result};
        }
      }
      return await compute(_convert, input, debugLabel: 'toolbox');
    }
    return _convert(input);
  }

  static ToolResults _convert(ToolInput input) {
    final text = input.text;
    final encode = input.operation == ToolOperation.encode;
    final String result;
    switch (input.tool) {
      case DeveloperTool.jwt:
        return _jwt(text.trim());
      case DeveloperTool.timestamp:
        return _time(text.trim());
      case DeveloperTool.hash:
      case DeveloperTool.hmac:
        final bytes = utf8.encode(text);
        String digest(Hash hash) {
          final algorithm = input.tool == DeveloperTool.hmac
              ? Hmac(hash, utf8.encode(input.key))
              : hash;
          return algorithm.convert(bytes).toString();
        }
        return {
          if (input.tool == DeveloperTool.hash) ...{
            ToolOutput.md5: digest(md5),
            ToolOutput.sha1: digest(sha1),
          },
          ToolOutput.sha256: digest(sha256),
          ToolOutput.sha512: digest(sha512),
        };
      case DeveloperTool.uuid:
        result = const Uuid().v4();
      case DeveloperTool.base64:
      case DeveloperTool.base64Url:
        final url = input.tool == DeveloperTool.base64Url;
        if (encode) {
          final bytes = utf8.encode(text);
          result = url
              ? base64Url.encode(bytes).replaceAll('=', '')
              : base64.encode(bytes);
        } else {
          result = _decode(text.replaceAll(RegExp(r'\s+'), ''));
        }
      case DeveloperTool.url:
        result = encode ? Uri.encodeComponent(text) : Uri.decodeComponent(text);
      case DeveloperTool.json:
        result = JsonUtils.formatChecked(
          text,
          minify: input.operation == ToolOperation.minify,
        );
      case DeveloperTool.jsonString:
        if (input.operation == ToolOperation.escape) {
          result = jsonEncode(text);
        } else {
          final decoded = jsonDecode(text);
          if (decoded is! String) throw const FormatException();
          result = decoded;
        }
    }
    return {ToolOutput.result: result};
  }

  static String _decode(String segment) =>
      utf8.decode(base64.decode(base64.normalize(segment)));

  static ToolResults _jwt(String text) {
    final parts = text
        .replaceFirst(RegExp(r'^bearer\s+', caseSensitive: false), '')
        .split('.');
    if (parts.length != 3 ||
        parts.any((s) => RegExp('[^A-Za-z0-9_=-]').hasMatch(s))) {
      throw const FormatException();
    }
    final header = _decode(parts.first);
    final claims = _decode(parts[1]);
    final payload = jsonDecode(claims);
    if (jsonDecode(header) is! Map<String, dynamic> ||
        payload is! Map<String, dynamic>) {
      throw const FormatException();
    }
    final exp = payload['exp'];
    final expires = exp is num && exp.isFinite && exp.abs() <= 8640000000000
        ? DateTime.fromMillisecondsSinceEpoch((exp * 1000).round(), isUtc: true)
        : null;
    return {
      if (expires != null)
        (expires.isAfter(DateTime.now())
            ? ToolOutput.expires
            : ToolOutput.expired): expires
            .toIso8601String(),
      ToolOutput.header: JsonUtils.formatChecked(header),
      ToolOutput.payload: JsonUtils.formatChecked(claims),
    };
  }

  static ToolResults _time(String text) {
    final number = RegExp(r'^-?\d+(?:\.\d+)?$').hasMatch(text)
        ? num.tryParse(text)
        : null;
    final DateTime? time;
    if (number == null) {
      time = DateTime.tryParse(text);
    } else {
      final ms = number.abs() >= 100000000000 ? number : number * 1000;
      if (!ms.isFinite || ms.abs() > 8640000000000000) {
        throw const FormatException();
      }
      time = DateTime.fromMillisecondsSinceEpoch(ms.round(), isUtc: true);
    }
    if (time == null) throw const FormatException();
    final millis = time.millisecondsSinceEpoch;
    return {
      ToolOutput.utc: time.toUtc().toIso8601String(),
      ToolOutput.local: time.toLocal().toString(),
      ToolOutput.seconds: millis % 1000 == 0
          ? (millis ~/ 1000).toString()
          : (millis / 1000).toString(),
      ToolOutput.milliseconds: millis.toString(),
    };
  }
}
