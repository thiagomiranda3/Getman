// Pure body autocomplete context scanner and UTF-16 replacement ranges.
// Recognizes JSON property positions without requiring a complete document;
// template placeholders are opaque values. All work is linear and bounded.

import 'dart:convert';

import 'package:equatable/equatable.dart';

/// The namespaces offered by the request body editor.
enum BodyCompletionKind { field, variable, graphField }

/// Immutable replacement plan; offsets use the editor's UTF-16 coordinates.
class BodyCompletionTarget extends Equatable {
  /// Creates a replacement plan for the current editor snapshot.
  const new({
    required this.kind,
    required this.query,
    required this.replaceStart,
    required this.replaceEnd,
    this.appendColon = false,
  });

  /// Whether names are JSON properties or environment variables.
  final BodyCompletionKind kind;

  /// The decoded prefix before the caret, used to rank suggestions.
  final String query;

  /// Inclusive start of the token, including existing delimiters.
  final int replaceStart;

  /// Exclusive end of the token, including its suffix and delimiters.
  final int replaceEnd;

  /// Whether the selected property still needs a colon after its name.
  final bool appendColon;

  /// Exact replacement; callers retain all text outside this plan's range.
  String insertion(String name) => switch (kind) {
    BodyCompletionKind.field => '${jsonEncode(name)}${appendColon ? ': ' : ''}',
    BodyCompletionKind.graphField => appendColon ? '$name: ' : name,
    BodyCompletionKind.variable => '{{$name}}',
  };

  /// Copies this plan with selected fields changed.
  BodyCompletionTarget copyWith({
    BodyCompletionKind? kind,
    String? query,
    int? replaceStart,
    int? replaceEnd,
    bool? appendColon,
  }) => BodyCompletionTarget(
    kind: kind ?? this.kind,
    query: query ?? this.query,
    replaceStart: replaceStart ?? this.replaceStart,
    replaceEnd: replaceEnd ?? this.replaceEnd,
    appendColon: appendColon ?? this.appendColon,
  );

  @override
  List<Object> get props => [
    kind,
    query,
    replaceStart,
    replaceEnd,
    appendColon,
  ];
}

/// Detects suggestions at [caret] without parsing or rewriting the whole body.
///
/// Empty property slots require explicit activation; bare/quoted prefixes and
/// open `{{variable}}` tokens activate automatically. With [fieldsEnabled]
/// false, explicit activation inserts variables in arbitrary RAW/GraphQL text.
/// Bodies larger than 1 Mi UTF-16 units are skipped to bound editor work.
BodyCompletionTarget? detectBodyCompletion(
  String text,
  int caret, {
  bool explicit = false,
  bool fieldsEnabled = true,
}) {
  final scan = BodyCompletionScan(
    text,
    caret,
    explicit: explicit,
    fieldsEnabled: fieldsEnabled,
  );
  // On an isolate (or a short input) finish without scheduling any frames.
  while (!scan.advance(text.length + 1)) {}
  return scan.result;
}

BodyCompletionTarget _emptyVariable(int caret) => BodyCompletionTarget(
  kind: BodyCompletionKind.variable,
  query: '',
  replaceStart: caret,
  replaceEnd: caret,
);

bool _variableBoundary(int unit) =>
    unit == 123 || unit == 125 || unit == 34 || unit < 32;

enum _Slot { key, colon, value, comma }

class _Frame {
  new({required this.object}) : slot = object ? _Slot.key : _Slot.value;
  final bool object;
  _Slot slot;
}

enum _Token { variable, json, string, primitive, bareKey, afterKey, emptyKey }

/// One cursor on one immutable body. [advance] can stop inside a token,
/// including an escape, so a single long line need not monopolize the UI.
/// Drop the cursor to cancel. Offsets are UTF-16 throughout.
class BodyCompletionScan {
  new(
    this._text,
    this._caret, {
    this._explicit = false,
    this._fieldsEnabled = true,
  }) {
    if (_caret < 0 || _caret > _text.length || _text.length > 1024 * 1024) {
      _done = true;
      return;
    }
    _start = _caret < 2 ? -1 : _text.lastIndexOf('{{', _caret - 2);
    if (_start < 0) {
      _beginJson();
    } else {
      _index = _start + 2;
      _suffixEnd = _caret;
    }
  }

  final String _text;
  final int _caret;
  final bool _explicit;
  final bool _fieldsEnabled;
  final _stack = <_Frame>[];
  bool _rootConsumed = false;

  _Token _token = _Token.variable;
  int _index = 0;
  int _limit = 0;
  int _start = 0;
  int _suffixEnd = 0;
  bool _suffixClosed = false;
  bool _escaped = false;
  bool _hasEscapes = false;
  bool _digitsOnly = true;
  String _prefix = '';
  bool _done = false;
  BodyCompletionTarget? _result;

  BodyCompletionTarget? get result => _result;

  _Slot get _slot => _stack.isEmpty
      ? (_rootConsumed ? _Slot.comma : _Slot.value)
      : _stack.last.slot;

  /// Return true once [result] is final, including a completed miss.
  bool advance(int units) {
    if (units <= 0) throw ArgumentError.value(units, 'units');
    _limit = _index + units;
    while (!_done && _index < _limit) {
      switch (_token) {
        case _Token.variable:
          _variable();
        case _Token.json:
          _json();
        case _Token.string:
          _string();
        case _Token.primitive:
          _primitive();
        case _Token.bareKey:
          _bareKey();
        case _Token.afterKey:
        case _Token.emptyKey:
          _afterKey();
      }
    }
    return _done;
  }

  void _finish([BodyCompletionTarget? target]) {
    _result = target;
    _done = true;
  }

  void _variable() {
    while (_index < _text.length) {
      if (_index >= _limit) return;
      final unit = _text.codeUnitAt(_index);
      if (_variableBoundary(unit)) break;
      // Until a pair of closing braces proves otherwise, keep JSON/GraphQL
      // separators and trailing whitespace outside the replacement.
      if (_index >= _caret && !_suffixClosed) {
        if (',:[]()'.contains(_text[_index])) {
          _suffixClosed = true;
        } else if (!_whitespace(unit)) {
          _suffixEnd = _index + 1;
        }
      }
      _index++;
    }
    if (_index < _caret) {
      // The nearest opening braces belonged to an earlier token. Parse JSON
      // from the start with just the unused part of this step's budget.
      _limit -= _index;
      return _beginJson();
    }
    _finish(
      BodyCompletionTarget(
        kind: BodyCompletionKind.variable,
        query: _text.substring(_start + 2, _caret),
        replaceStart: _start,
        replaceEnd: _text.startsWith('}}', _index) ? _index + 2 : _suffixEnd,
      ),
    );
  }

  void _beginJson() {
    if (!_fieldsEnabled) {
      return _finish(_explicit ? _emptyVariable(_caret) : null);
    }
    _index = 0;
    _token = _Token.json;
  }

  void _json() {
    while (_index < _limit) {
      if (_index == _caret) return _atBoundary();
      if (_index >= _text.length) return _finish();
      final unit = _text.codeUnitAt(_index);
      if (_whitespace(unit)) {
        _index++;
        continue;
      }
      if (unit == 34) {
        if (_slot != _Slot.key && _slot != _Slot.value) return _finish();
        _start = _index++;
        _escaped = false;
        _hasEscapes = false;
        _string();
        if (_done || _token != _Token.json) return;
        continue;
      }
      if (_slot == _Slot.value && _text.startsWith('{{', _index)) {
        final end = _text.indexOf('}}', _index + 2);
        if (end < 0 || end >= _caret) return _finish();
        _index = end + 2;
        _consumeValue();
        continue;
      }
      if (unit == 123 || unit == 91) {
        if (_slot != _Slot.value) return _finish();
        _consumeValue();
        _stack.add(_Frame(object: unit == 123));
        _index++;
        continue;
      }
      if (unit == 125 || unit == 93) {
        if (_stack.isEmpty || _stack.last.object != (unit == 125)) {
          return _finish();
        }
        if (_slot != _Slot.comma &&
            _slot != (_stack.last.object ? _Slot.key : _Slot.value)) {
          return _finish();
        }
        _stack.removeLast();
        _index++;
        continue;
      }
      if (unit == 58 && _slot == _Slot.colon) {
        _stack.last.slot = _Slot.value;
        _index++;
        continue;
      }
      if (unit == 44 && _slot == _Slot.comma && _stack.isNotEmpty) {
        _stack.last.slot = _stack.last.object ? _Slot.key : _Slot.value;
        _index++;
        continue;
      }
      _start = _index;
      if (_slot == _Slot.key) {
        _token = _Token.bareKey;
      } else if (_slot == _Slot.value) {
        _digitsOnly = true;
        _primitive();
        if (!_done && _token == _Token.json) continue;
      } else {
        _finish();
      }
      return;
    }
  }

  void _bareKey() {
    while (_index < _text.length && _bareKeyUnit(_text.codeUnitAt(_index))) {
      if (_index >= _limit) return;
      _index++;
    }
    if (_caret <= _start || _caret > _index) return _finish();
    // A closing quote may remain after deleting an opening quote.
    if (_index < _text.length && _text.codeUnitAt(_index) == 34) _index++;
    _key(_text.substring(_start, _caret));
  }

  void _atBoundary() {
    if (!_explicit) return _finish();
    if (_slot == _Slot.key) {
      _token = _Token.emptyKey;
      return;
    }
    _finish(_slot == _Slot.value ? _emptyVariable(_caret) : null);
  }

  void _key(String prefix) {
    _prefix = prefix;
    _suffixEnd = _index;
    _token = _Token.afterKey;
  }

  void _afterKey() {
    while (_index < _text.length && _whitespace(_text.codeUnitAt(_index))) {
      if (_index >= _limit) return;
      _index++;
    }
    final empty = _token == _Token.emptyKey;
    final next = _index == _text.length ? null : _text.codeUnitAt(_index);
    // Inserting before an existing token would introduce a second property.
    if (empty && next != null && next != 125) return _finish();
    _finish(
      BodyCompletionTarget(
        kind: BodyCompletionKind.field,
        query: empty ? '' : _prefix,
        replaceStart: empty ? _caret : _start,
        replaceEnd: empty ? _caret : _suffixEnd,
        appendColon: next != 58,
      ),
    );
  }

  void _string() {
    while (_index < _text.length) {
      if (_index >= _limit) {
        _token = _Token.string;
        return;
      }
      final unit = _text.codeUnitAt(_index);
      if (!_escaped && unit == 34) break;
      if (unit < 32) return _finish();
      _escaped = !_escaped && unit == 92;
      if (_escaped) _hasEscapes = true;
      _index++;
    }
    final contentEnd = _index;
    final closed = _index < _text.length;
    if (closed) _index++;
    if (_caret > _start && _caret <= contentEnd) {
      if (_slot == _Slot.value) {
        return _finish(_explicit ? _emptyVariable(_caret) : null);
      }
      final prefix = _decodeString('${_text.substring(_start, _caret)}"');
      if (prefix == null) return _finish();
      return _key(prefix);
    }
    // Unescaped strings are already validated by the scan above.
    if (!closed ||
        (_hasEscapes &&
            _decodeString(_text.substring(_start, _index)) == null)) {
      return _finish();
    }
    if (_slot == _Slot.key) {
      _stack.last.slot = _Slot.colon;
    } else {
      _consumeValue();
    }
    _token = _Token.json;
  }

  void _primitive() {
    while (_index < _text.length) {
      if (_index >= _limit) {
        _token = _Token.primitive;
        return;
      }
      final unit = _text.codeUnitAt(_index);
      if (_whitespace(unit) || unit == 44 || unit == 93 || unit == 125) break;
      if (unit < 48 || unit > 57) _digitsOnly = false;
      _index++;
    }
    if (!_validPrimitive()) return _finish();
    _consumeValue();
    if (_index >= _caret) {
      return _finish(_explicit ? _emptyVariable(_caret) : null);
    }
    _token = _Token.json;
  }

  bool _validPrimitive() {
    // A nonnegative integer needs no allocation or conversion. Let the
    // decoder check leading zeros, signed numbers, fractions and exponents.
    if (_digitsOnly &&
        _index > _start &&
        (_index == _start + 1 || _text.codeUnitAt(_start) != 48)) {
      return true;
    }
    final token = _text.substring(_start, _index);
    if (token == 'true' || token == 'false' || token == 'null') return true;
    try {
      return jsonDecode(token) is num;
    } on FormatException {
      return false;
    }
  }

  void _consumeValue() {
    if (_stack.isEmpty) {
      _rootConsumed = true;
    } else {
      _stack.last.slot = _Slot.comma;
    }
  }
}

bool _whitespace(int unit) =>
    unit == 32 || unit == 9 || unit == 10 || unit == 13;

// JSON separators, quotes, escapes and comment markers are not bare key text.
// Keep Unicode and punctuation such as '_'/'-' so dictionary prefixes need
// not be valid JavaScript identifiers. Acceptance always JSON-encodes the key.
bool _bareKeyUnit(int unit) =>
    unit > 32 &&
    switch (unit) {
      34 || 39 || 44 || 47 || 58 || 91 || 92 || 93 || 123 || 125 => false,
      _ => true,
    };

String? _decodeString(String token) {
  try {
    return jsonDecode(token) as String;
  } on FormatException {
    return null;
  }
}
