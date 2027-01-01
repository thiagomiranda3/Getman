// Decodes a raw OpenAPI/Swagger spec source (auto-detecting JSON vs YAML by
// its first non-whitespace character) into a plain mutable Dart Map/List
// tree, so the rest of the import pipeline never has to special-case
// `YamlMap`/`YamlList` node types.

import 'dart:convert';

import 'package:yaml/yaml.dart';

enum SpecYamlProblem { duplicateKey, alias, tag, documents, tabs, syntax }

/// Safe to forward from a worker. A YamlException retains a source span and
/// even its message can quote input, for example an unknown tag name.
final class SpecYamlException extends FormatException {
  new _(this.problem, [this.position])
    : super(
        position == null
            ? 'Invalid YAML spec.'
            : 'Invalid YAML spec at line ${position.line}, '
                  'column ${position.column}.',
      );

  factory _from(YamlException error) {
    final start = error.span?.start;
    final problem = switch (error.message) {
      'Duplicate mapping key.' => SpecYamlProblem.duplicateKey,
      'Undefined alias.' || 'Self-referential collections are not supported.' =>
        SpecYamlProblem.alias,
      'Only expected one document.' => SpecYamlProblem.documents,
      'Tab characters are not allowed as indentation.' ||
      'Expected a space but found a tab.' => SpecYamlProblem.tabs,
      final message
          when message.startsWith('Undefined tag') ||
              message.startsWith('Invalid tag') =>
        SpecYamlProblem.tag,
      _ => SpecYamlProblem.syntax,
    };
    return SpecYamlException._(
      problem,
      start == null ? null : (line: start.line + 1, column: start.column + 1),
    );
  }

  final SpecYamlProblem problem;
  final ({int line, int column})? position;
}

/// Decodes an OpenAPI/Swagger spec [source] (JSON *or* YAML) into a plain,
/// mutable `Map<String, dynamic>` tree (YAML `Map`/`List` nodes converted to
/// Dart `Map`/`List`). Throws [FormatException] if the source can't be parsed
/// or its root is not a map.
Map<String, dynamic> loadSpec(String source) {
  final trimmed = source.trimLeft();
  Object? decoded;
  if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (e) {
      throw FormatException('Invalid JSON spec: ${e.message}');
    }
  } else {
    try {
      decoded = _normalizeYaml(loadYaml(source));
    } on YamlException catch (error) {
      throw SpecYamlException._from(error);
    } on Object {
      throw SpecYamlException._(SpecYamlProblem.syntax);
    }
  }
  if (decoded is! Map) {
    throw const FormatException('Spec root must be an object.');
  }
  return Map<String, dynamic>.from(decoded);
}

/// Recursively converts `YamlMap`/`YamlList` into mutable `Map`/`List`.
Object? _normalizeYaml(Object? node) {
  if (node is YamlMap) {
    return <String, dynamic>{
      for (final entry in node.entries)
        entry.key.toString(): _normalizeYaml(entry.value),
    };
  }
  if (node is YamlList) {
    return node.map(_normalizeYaml).toList();
  }
  return node;
}
