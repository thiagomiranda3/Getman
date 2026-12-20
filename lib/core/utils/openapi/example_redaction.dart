// Redact credential-shaped examples before constructing a request or baseline.
// Arbitrary text and names outside these known fields still need review.
import 'dart:convert';

final _sensitive = RegExp(
  '^(?:x[-_])?(?:(?:proxy[-_])?authorization|(?:set[-_])?cookie|'
  'api[-_]?key|(?:auth|access|refresh|bearer)?[-_]?token|'
  r'password|(?:client[-_]?)?secret)$',
  caseSensitive: false,
);

String safeExample(String key, String value) {
  if (!_sensitive.hasMatch(key.trim()) ||
      RegExp(r'^\{\{[^{}]+\}\}$').hasMatch(value)) {
    return value;
  }
  return '';
}

String safeJsonExample(String raw) {
  final text = raw.trimLeft();
  if (!text.startsWith('{') && !text.startsWith('[')) return raw;
  var changed = false;
  try {
    final decoded = jsonDecode(
      raw,
      reviver: (key, value) {
        if (key is String && _sensitive.hasMatch(key) && value is String) {
          final replacement = safeExample(key, value);
          if (replacement != value) changed = true;
          return replacement;
        }
        return value;
      },
    );
    return changed ? const JsonEncoder.withIndent('  ').convert(decoded) : raw;
  } on FormatException {
    return raw;
  }
}
