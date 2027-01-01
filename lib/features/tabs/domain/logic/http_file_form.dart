// Canonical, editable .http form bodies. Only literal {{name}} references
// are active. Percent-encoded braces from external captures must stay data.
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/utils/environment_resolver.dart';

String writeHttpForm(Iterable<MultipartFieldEntity> fields) => [
  for (final field in fields)
    if (!field.isFile && field.name.isNotEmpty)
      '${_encode(field.name)}=${_encode(field.value)}',
].join('&');

String _encode(String input) => _literals(input, Uri.encodeQueryComponent);

String _literals(String input, String Function(String) transform) {
  if (!input.contains('{{')) return transform(input);
  final result = StringBuffer();
  var start = 0;
  for (final match in EnvironmentResolver.findVariables(input)) {
    final token = input.substring(match.start, match.end);
    if (token.contains(RegExp(r'[\n\r]'))) throw const FormatException();
    result
      ..write(transform(input.substring(start, match.start)))
      ..write(token);
    start = match.end;
  }
  return (result..write(transform(input.substring(start)))).toString();
}

String? _decode(String input) {
  try {
    final plain = _literals(input, Uri.decodeQueryComponent);
    // External text can contain bare keys, encoded templates and arbitrary
    // escapes. If the editor would rewrite it, leave the entire body raw.
    return _encode(plain) == input ? plain : null;
  } on Object {
    // Malformed percent escapes can throw ArgumentError or FormatException.
    return null;
  }
}

// Names can contain +, & and =. A separator inside a template belongs to
// the name. Expand file variables only after splitting and decoding the pairs.
final _delimiter = RegExp(r'\{\{[^{}]+\}\}|[&=]');

List<MultipartFieldEntity>? readHttpForm(
  String body,
  String Function(String) expand,
) {
  if (body.isEmpty) return const [];
  final rows = <MultipartFieldEntity>[];
  var start = 0;
  String? key;
  for (final separator in _delimiter.allMatches('$body&')) {
    if (separator.end - separator.start != 1) continue;
    final value = _decode(body.substring(start, separator.start));
    if (value == null) return null;
    if (separator[0] == '=') {
      if (key != null) return null;
      key = expand(value);
      if (key.isEmpty) return null;
    } else {
      if (key == null) return null;
      rows.add(MultipartFieldEntity(name: key, value: expand(value)));
      key = null;
    }
    start = separator.end;
  }
  return rows;
}
