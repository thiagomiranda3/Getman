// Iterative JSON property-name extraction for incomplete request bodies.
// Tracks object/array context and quoted strings, so colons and escaped quotes
// inside values cannot become learned keys. Counts a key as soon as its colon
// is typed; stops at the first malformed/incomplete token and retains earlier
// keys. Complete unquoted {{variables}} are opaque values, never objects.
// One forward scan, no recursive descent or backtracking regex. Large scans
// and session comparisons can pause without modifying a live baseline.
import 'dart:convert';

import 'package:getman/features/tabs/domain/logic/body_field_dictionary_limits.dart';

Map<String, int> extractJsonFieldCounts(String text) {
  final scan = JsonFieldScan(text)..advance(text.length + 1);
  return scan.counts;
}

enum _Token { string, variable, scalar }

/// One pass over a single immutable document. A browser can pause the walk
/// even in a long token. Completing an escape may consume five extra units.
class JsonFieldScan {
  new(this._text);

  final String _text;
  final counts = <String, int>{};
  final _stack = <_Container>[];
  int _offset = 0;
  int _start = 0;
  bool _escaped = false;
  bool _digitsOnly = true;
  bool _done = false;
  _Token? _token;

  /// Return true when the document ends or the first invalid token is found.
  bool advance(int units) {
    if (units < 1) throw ArgumentError.value(units, 'units');
    if (!_done) _done = _scan(_offset + units);
    return _done;
  }

  bool _scan(int limit) {
    while (_offset < _text.length && _offset < limit) {
      if (_token != null) {
        if (!_resume(limit)) return true;
        continue;
      }
      final code = _text.codeUnitAt(_offset);
      if (_isWhitespace(code)) {
        _offset++;
        continue;
      }
      if (_stack.isEmpty) {
        if (code != 123 && code != 91) return true;
        _stack.add(_Container(isObject: code == 123));
        _offset++;
        continue;
      }
      final frame = _stack.last;
      if (code == (frame.isObject ? 125 : 93)) {
        if (frame.stage == _Stage.colon ||
            (frame.isObject && frame.stage == _Stage.value)) {
          return true;
        }
        _stack.removeLast();
        if (_stack.isEmpty) return true;
        _offset++;
        continue;
      }
      if (frame.stage == _Stage.end) {
        if (code != 44) return true;
        frame.stage = frame.isObject ? _Stage.key : _Stage.value;
        _offset++;
        continue;
      }
      if (frame.stage == _Stage.colon) {
        if (code != 58) return true;
        final key = frame.key;
        if (key != null) {
          final previous = counts[key];
          if (previous != null) {
            counts[key] = previous + 1;
          } else if (isLearnableBodyFieldName(key)) {
            counts[key] = 1;
          }
        }
        frame
          ..key = null
          ..stage = _Stage.value;
        _offset++;
        continue;
      }
      _start = _offset;
      if (code == 34) {
        _offset++;
        _escaped = false;
        _token = _Token.string;
        continue;
      }
      if (frame.stage == _Stage.key) return true;
      if (code == 123 && _text.startsWith('{{', _offset)) {
        _offset += 2;
        _token = _Token.variable;
        continue;
      }
      if (code == 123 || code == 91) {
        frame.stage = _Stage.end;
        _stack.add(_Container(isObject: code == 123));
        _offset++;
        continue;
      }
      _digitsOnly = true;
      _token = _Token.scalar;
    }
    return _offset >= _text.length;
  }

  bool _resume(int limit) => switch (_token!) {
    _Token.string => _string(limit),
    _Token.variable => _variable(limit),
    _Token.scalar => _scalar(limit),
  };

  bool _string(int limit) {
    while (_offset < _text.length && _offset < limit) {
      final code = _text.codeUnitAt(_offset++);
      if (code == 34) {
        final frame = _stack.last;
        if (frame.stage == _Stage.key) {
          // Even a one-byte name character takes at most six source units
          // as a JSON escape. Avoid decoding or hashing unbounded strings.
          if (_offset - _start - 2 <=
              maxBodyFieldNameBytes * (_escaped ? 6 : 1)) {
            try {
              frame.key = _escaped
                  ? jsonDecode(_text.substring(_start, _offset)) as String
                  : _text.substring(_start + 1, _offset - 1);
            } on FormatException {
              return false;
            }
          }
          frame.stage = _Stage.colon;
        } else {
          frame.stage = _Stage.end;
        }
        _token = null;
        return true;
      }
      if (code < 32) return false;
      if (code != 92) continue;
      _escaped = true;
      if (_offset >= _text.length) return false;
      final escaped = _text.codeUnitAt(_offset++);
      if (escaped == 117) {
        for (var digit = 0; digit < 4; digit++) {
          if (_offset >= _text.length || !_isHex(_text.codeUnitAt(_offset++))) {
            return false;
          }
        }
      } else if (escaped != 34 &&
          escaped != 47 &&
          escaped != 92 &&
          escaped != 98 &&
          escaped != 102 &&
          escaped != 110 &&
          escaped != 114 &&
          escaped != 116) {
        return false;
      }
    }
    return true;
  }

  bool _variable(int limit) {
    while (_offset < _text.length && _offset < limit) {
      final code = _text.codeUnitAt(_offset++);
      if (code == 123) return false;
      if (code != 125) continue;
      if (_offset <= _start + 3 ||
          _offset >= _text.length ||
          _text.codeUnitAt(_offset) != 125) {
        return false;
      }
      _offset++;
      _stack.last.stage = _Stage.end;
      _token = null;
      return true;
    }
    return true;
  }

  bool _scalar(int limit) {
    while (_offset < _text.length) {
      if (_offset >= limit) return true;
      final code = _text.codeUnitAt(_offset);
      if (_scalarBoundary(code)) break;
      if (code < 48 || code > 57) _digitsOnly = false;
      _offset++;
    }
    if (_offset == _start) return false;
    // Positive integers and the JSON literals need no decoder. Preserve
    // exact validation for leading zeros, signed numbers and exponents.
    if (!_digitsOnly ||
        (_offset > _start + 1 && _text.codeUnitAt(_start) == 48)) {
      final value = _text.substring(_start, _offset);
      if (value != 'false' && value != 'true' && value != 'null') {
        try {
          jsonDecode(value);
        } on FormatException {
          return false;
        }
      }
    }
    _stack.last.stage = _Stage.end;
    _token = null;
    return true;
  }
}

/// Compare a fresh, mutable scan with the session's highest counts. Keep
/// the old map intact until the editor accepts this entire revision. A syntax
/// error, deletion or Undo can hide keys that a later edit restores.
class JsonFieldChanges {
  new(this._previous, this.counts);

  final Map<String, int> _previous;
  final Map<String, int> counts;
  final additions = <String, int>{};
  late final Iterator<MapEntry<String, int>> _current = counts.entries.iterator;
  late final Iterator<MapEntry<String, int>> _prior =
      _previous.entries.iterator;
  bool _restoring = false;

  bool advance(int entries) {
    if (entries < 1) throw ArgumentError.value(entries, 'entries');
    for (var i = 0; i < entries; i++) {
      if (!_restoring) {
        if (_current.moveNext()) {
          final field = _current.current;
          final difference = field.value - (_previous[field.key] ?? 0);
          if (difference > 0) additions[field.key] = difference;
          continue;
        }
        _restoring = true;
      }
      if (!_prior.moveNext()) return true;
      final field = _prior.current;
      if (field.value > (counts[field.key] ?? 0)) {
        counts[field.key] = field.value;
      }
    }
    return false;
  }
}

enum _Stage { key, colon, value, end }

class _Container {
  new({required this.isObject}) : stage = isObject ? _Stage.key : _Stage.value;

  final bool isObject;
  _Stage stage;
  String? key;
}

bool _isWhitespace(int code) =>
    code == 32 || code == 9 || code == 10 || code == 13;

bool _scalarBoundary(int code) =>
    _isWhitespace(code) || code == 44 || code == 125 || code == 93;

bool _isHex(int code) =>
    (code >= 48 && code <= 57) ||
    (code >= 65 && code <= 70) ||
    (code >= 97 && code <= 102);
