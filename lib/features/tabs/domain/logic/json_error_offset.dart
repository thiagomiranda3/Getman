// Some JSON decoders omit FormatException.offset and include input fragments
// in their messages. Find the first fault in an already rejected, masked
// template without parsing translated messages, building a second object
// graph or recursing through deeply nested payloads.

/// Run only when jsonDecode has rejected [source] without an offset.
/// Whitespace and escapes are counted in original UTF-16 code units.
int jsonErrorOffset(String source) => _Cursor(source).locate();

class _Cursor {
  new(this.source);
  final String source;
  int offset = 0;

  int get code => offset < source.length ? source.codeUnitAt(offset) : -1;

  bool _take(int expected) {
    if (code != expected) return false;
    offset++;
    return true;
  }

  void _space() {
    while (code == 32 || code == 10 || code == 13 || code == 9) {
      offset++;
    }
  }

  // A container can close immediately on entry, or after a complete value.
  // Following a comma, require another entry even in a one-element list.
  int locate() {
    final ends = <int>[];
    var needKey = false;
    _space();
    while (offset < source.length) {
      if (needKey) {
        if (!_string()) break;
        _space();
        if (!_take(58)) break; // colon
        _space();
        needKey = false;
      }
      if (code == 123 || code == 91) {
        final close = code == 123 ? 125 : 93;
        offset++;
        _space();
        if (!_take(close)) {
          ends.add(close);
          needKey = close == 125;
          continue;
        }
      } else if (!_scalar()) {
        break;
      }
      _space();
      while (ends.isNotEmpty && _take(ends.last)) {
        ends.removeLast();
        _space();
      }
      if (ends.isEmpty || !_take(44)) break; // comma
      needKey = ends.last == 125;
      _space();
    }
    return offset;
  }

  bool _scalar() => switch (code) {
    34 => _string(),
    116 => _literal('true'),
    102 => _literal('false'),
    110 => _literal('null'),
    _ => _number(),
  };

  bool _literal(String word) {
    if (!source.startsWith(word, offset)) {
      if (source.length - offset < word.length &&
          word.startsWith(source.substring(offset))) {
        offset = source.length;
      }
      return false;
    }
    offset += word.length;
    return true;
  }

  bool _digits() {
    final start = offset;
    while (code >= 48 && code <= 57) {
      offset++;
    }
    return offset != start;
  }

  bool _number() {
    _take(45); // minus
    if (!_take(48) && !_digits()) return false;
    if (_take(46) && !_digits()) return false; // fraction
    if (_take(69) || _take(101)) {
      if (!_take(43)) _take(45);
      return _digits();
    }
    return true;
  }

  bool _string() {
    if (!_take(34)) return false;
    while (code >= 32) {
      if (_take(34)) return true;
      if (!_take(92)) {
        offset++;
        continue;
      }
      if (offset == source.length) return false;
      if (code == 117) {
        // The Dart decoder points at the 'u' of an invalid Unicode escape.
        // A valid but unfinished escape runs to the end of the input.
        final end = _unicode.matchAsPrefix(source, offset)!.end;
        if (end < offset + 5 && end < source.length) return false;
        offset = end;
      } else if (!r'"\/bfnrt'.contains(source[offset++])) {
        // An unknown escape is reported just after the escaped character.
        return false;
      }
    }
    return false;
  }

  static final _unicode = RegExp('u[0-9a-fA-F]{0,4}');
}
