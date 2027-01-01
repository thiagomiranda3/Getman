// JSON formatting for Beautify, cURL paste, response viewing and the toolbox.
// Copy scalar lexemes exactly. Decoding and re-encoding would round integers,
// change escapes, lose duplicate keys and reject magnitudes such as 1e999.
//
// Keep the Dart fallback within the worker's limits (getman_core/src/json.rs).
// It validates and counts first, then fills one exact-size buffer. This avoids
// a decoded object graph, token list or giant indentation for declined input.

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, visibleForTesting;
import 'package:getman/core/processing/engine.dart';

/// Input and output limits in UTF-16 code units, including delimiters.
const int kJsonFormatMaxUnits = 64 * 1024 * 1024;

class JsonUtils {
  static Future<String> prettify(String? body) async {
    if (body == null || body.isEmpty) return '';
    if (body.length > kJsonFormatMaxUnits) return body;

    // Skip isolate startup and avoid a trimmed copy for non-JSON responses.
    final first = _skipSpace(body, 0);
    if (first == body.length || (body[first] != '{' && body[first] != '[')) {
      return body;
    }
    if (body.length >= 8192) {
      final result = await processDocument<String>(
        DocumentTask.previewJson,
        body,
      );
      if (result != null) {
        // A valid JSON document is never empty. Keep the original when
        // the worker rejected it, including excessive indentation.
        if (result.isEmpty || result.length > kJsonFormatMaxUnits) return body;
        return result;
      }
    }
    return await compute(_prettifyJson, body);
  }

  static String _prettifyJson(String body) {
    try {
      return formatChecked(body);
    } on FormatException {
      // An arbitrary response may not be JSON. Returning the exact source
      // also lets the editor leave its selection and undo history alone.
      return body;
    }
  }

  /// The toolbox distinguishes invalid or over-budget input from a successful
  /// conversion, including when the input is already in the requested format.
  static String formatChecked(String source, {bool minify = false}) =>
      _JsonWriter(source, minify: minify).format();
}

/// Exercise the real size boundary without materializing the expanded text.
@visibleForTesting
int measurePrettyJson(String source) => _JsonWriter(source).scan();

int _skipSpace(String source, int start) {
  var index = start;
  while (index < source.length) {
    final c = source.codeUnitAt(index);
    if (c != 32 && c != 9 && c != 10 && c != 13) break;
    index++;
  }
  return index;
}

class _JsonWriter {
  new(this._source, {this.minify = false});

  static const _limit = FormatException('JSON formatting limit exceeded');
  final String _source;
  final bool minify;
  int _pos = 0;
  int _length = 0;
  Uint16List? _output;

  String format() {
    final size = scan();
    // Minification only removes whitespace.
    if (minify && size == _source.length) return _source;
    final output = Uint16List(size);
    _output = output;
    scan();
    return String.fromCharCodes(output);
  }

  int scan() {
    if (_source.length > kJsonFormatMaxUnits) throw _limit;
    _length = 0;
    _pos = _skipSpace(_source, 0);
    _value(0);
    if (_skipSpace(_source, _pos) != _source.length) {
      throw const FormatException();
    }
    return _length;
  }

  int _reserve(int units) {
    final start = _length;
    _length += units;
    if (_length > kJsonFormatMaxUnits) throw _limit;
    return start;
  }

  void _write(String text, [int start = 0, int? end]) {
    final size = (end ?? text.length) - start;
    final offset = _reserve(size);
    final out = _output;
    if (out == null) return;
    for (var i = 0; i < size; i++) {
      out[offset + i] = text.codeUnitAt(start + i);
    }
  }

  void _indent(int depth) {
    if (minify) return;
    final offset = _reserve(1 + depth * 4);
    final out = _output;
    if (out == null) return;
    out[offset] = 10;
    out.fillRange(offset + 1, _length, 32);
  }

  bool _take(String text) {
    if (!_source.startsWith(text, _pos)) return false;
    _pos += text.length;
    return true;
  }

  void _expect(String text) {
    if (!_take(text)) throw const FormatException();
  }

  void _value(int depth) {
    if (_pos == _source.length) throw const FormatException();
    final start = _pos;
    final first = _source[_pos];
    switch (first) {
      case '{' || '[':
        return _container(depth, first);
      case '"':
        return _quoted();
      case 't':
        _expect('true');
      case 'f':
        _expect('false');
      case 'n':
        _expect('null');
      default:
        _number();
    }
    _write(_source, start, _pos);
  }

  void _container(int depth, String open) {
    final close = open == '{' ? '}' : ']';
    _write(open);
    _pos = _skipSpace(_source, _pos + 1);
    if (!_take(close)) {
      // The worker starts value depth at zero. An empty container is itself
      // a valid leaf at depth 256, but its children would exceed the limit.
      if (depth >= 256) throw _limit;
      while (true) {
        _indent(depth + 1);
        if (open == '{') {
          _quoted();
          _pos = _skipSpace(_source, _pos);
          _expect(':');
          _write(minify ? ':' : ': ');
          _pos = _skipSpace(_source, _pos);
        }
        _value(depth + 1);
        _pos = _skipSpace(_source, _pos);
        if (_take(close)) break;
        _expect(',');
        _write(',');
        _pos = _skipSpace(_source, _pos);
      }
      _indent(depth);
    }
    _write(close);
  }

  void _quoted() {
    final start = _pos;
    _expect('"');
    while (_pos < _source.length) {
      final c = _source.codeUnitAt(_pos++);
      if (c < 0x20) throw const FormatException();
      if (c == 0x22) {
        _write(_source, start, _pos);
        return;
      }
      if (c != 0x5c) continue;
      if (_take('u')) {
        for (var i = 0; i < 4; i++) {
          final unit = _peek;
          if (!_digit(unit) &&
              !(unit >= 65 && unit <= 70) &&
              !(unit >= 97 && unit <= 102)) {
            throw const FormatException();
          }
          _pos++;
        }
      } else if (_pos == _source.length ||
          !r'"\/bfnrt'.contains(_source[_pos++])) {
        throw const FormatException();
      }
    }
    throw const FormatException();
  }

  int get _peek => _pos < _source.length ? _source.codeUnitAt(_pos) : -1;
  static bool _digit(int c) => c >= 48 && c <= 57;

  void _digits() {
    final start = _pos;
    while (_digit(_peek)) {
      _pos++;
    }
    if (_pos == start) throw const FormatException();
  }

  void _number() {
    _take('-');
    if (!_take('0')) _digits();
    if (_take('.')) _digits();
    if (_take('e') || _take('E')) {
      if (!_take('+')) _take('-');
      _digits();
    }
  }
}
