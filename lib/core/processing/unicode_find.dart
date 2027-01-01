// Literal search shared by the native document worker and the Dart fallback.
// Keep the same case matching and UTF-16 positions as the code editor.
import 'dart:typed_data';

final _nonAscii = RegExp(r'[^\x00-\x7f]');
final _folded = Uint16List(1 << 16);

/// ECMAScript Canonicalize for case-insensitive RegExp without the 'u' flag.
/// Each UTF-16 unit maps to one unit. Ignore expansions and mappings from
/// non-ASCII to ASCII. This lets a large pasted literal use the substring
/// scanner without compiling a potentially oversized regular expression.
String foldFindText(String text) {
  if (!_nonAscii.hasMatch(text)) return text.toUpperCase();
  final units = Uint16List(text.length);
  for (var i = 0; i < units.length; i++) {
    final code = text.codeUnitAt(i);
    if (_folded[code] == 0 && code != 0) _folded[code] = _foldUnit(code);
    units[i] = _folded[code];
  }
  return String.fromCharCodes(units);
}

int _foldUnit(int code) {
  final character = String.fromCharCode(code);
  final upper = character.toUpperCase();
  if (upper.length != 1 || upper == character) return code;
  // The VM's simple uppercase mapping can return one unit for an expansion
  // (e.g. Greek ᾀ). Check each distinct candidate against the editor once.
  if (code >= 128 &&
      !RegExp(RegExp.escape(character), caseSensitive: false).hasMatch(upper)) {
    return code;
  }
  return upper.codeUnitAt(0);
}
