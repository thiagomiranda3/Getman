// Lazy shell tokenizer for pasted cURL. Work directly on the original
// string so long payloads need no full copy as a list of code points.
// Only ASCII delimiters are special. UTF-16 pairs pass through intact.

Iterable<String> tokenizeCurl(String input, {int start = 0}) sync* {
  yield* _CurlTokenizer(input, start).tokens();
}

class _CurlTokenizer {
  new(this.input, this._index);
  final String input;
  final _buffer = StringBuffer();
  int _index;
  bool _started = false;
  static const _slash = 0x5c;
  static const _single = 0x27;
  static const _double = 0x22;

  int _peek([int offset = 0]) =>
      _index + offset < input.length ? input.codeUnitAt(_index + offset) : -1;
  int _take() => input.codeUnitAt(_index++);

  Iterable<String> tokens() sync* {
    while (_index < input.length) {
      final c = _take();
      if (_isWhitespace(c)) {
        if (_started) yield _flush();
      } else if (c == _slash) {
        _escapeUnquoted();
      } else if (c == 0x24 && _peek() == _single) {
        _index++;
        _quoted(_single, ansi: true);
      } else if (c == _single || c == _double) {
        _quoted(c);
      } else {
        _started = true;
        _buffer.writeCharCode(c);
      }
    }
    if (_started) yield _flush();
  }

  String _flush() {
    final result = _buffer.toString();
    _buffer.clear();
    _started = false;
    return result;
  }

  void _escapeUnquoted() {
    if (_index == input.length) return;
    final next = _take();
    if (next == 0x0a) return;
    if (next == 0x0d && _peek() == 0x0a) {
      _index++;
      return;
    }
    // Single-line paste may turn a continued line into horizontal space.
    if (!_started && (next == 0x20 || next == 0x09)) return;
    _started = true;
    _buffer.writeCharCode(next);
  }

  void _quoted(int delimiter, {bool ansi = false}) {
    _started = true; // Empty quotes are still an argument.
    while (_index < input.length) {
      final c = _take();
      if (c == delimiter) return;
      if (c != _slash || _index == input.length) {
        _buffer.writeCharCode(c);
      } else if (ansi) {
        _ansiEscape();
      } else if (delimiter == _double) {
        _doubleEscape();
      } else {
        _buffer.writeCharCode(c);
      }
    }
  }

  void _doubleEscape() {
    switch (_peek()) {
      case _double || _slash || 0x24 || 0x60:
        _buffer.writeCharCode(_take());
      case 0x0a:
        _index++;
      default:
        _buffer.writeCharCode(_slash);
    }
  }

  void _ansiEscape() {
    final next = _peek();
    final code = switch (next) {
      _single || _double || _slash => next,
      0x6e => 0x0a,
      0x74 => 0x09,
      0x72 => 0x0d,
      0x78 => _hexEscape(2),
      0x75 => _hexEscape(4),
      _ => null,
    };
    if (code != null) _index++;
    _buffer.writeCharCode(code ?? _slash);
  }

  // A malformed escape stays literal. Advance only on a complete match.
  int? _hexEscape(int digits) {
    final start = _index + 1;
    final end = start + digits;
    if (end > input.length) return null;
    for (var i = start; i < end; i++) {
      if (!isHexDigit(input.codeUnitAt(i))) return null;
    }
    _index += digits;
    return int.parse(input.substring(start, end), radix: 16);
  }

  static bool _isWhitespace(int c) =>
      c == 0x20 || // space
      c == 0x09 || // tab
      c == 0x0A || // newline
      c == 0x0D; // carriage return
}

bool isHexDigit(int c) =>
    (c >= 0x30 && c <= 0x39) || // 0-9
    (c >= 0x41 && c <= 0x46) || // A-F
    (c >= 0x61 && c <= 0x66); // a-f
