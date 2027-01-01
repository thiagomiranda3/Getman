// test/core/utils/openapi/spec_loader_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/utils/openapi/spec_loader.dart';

void main() {
  group('loadSpec', () {
    for (final (issue, source) in [
      (SpecYamlProblem.tabs, 'info:\n\ttitle: synthetic-private-value'),
      (SpecYamlProblem.documents, 'x: 1\n---\nx: synthetic-private-value'),
      (SpecYamlProblem.alias, 'x: *synthetic-private-alias'),
      (SpecYamlProblem.syntax, 'x: "synthetic-private-incomplete'),
    ]) {
      test('maps $issue to guidance without including input', () {
        expect(
          () => loadSpec(source),
          throwsA(
            isA<SpecYamlException>()
                .having((error) => error.problem, 'problem', issue)
                .having((error) => error.position, 'position', isNotNull)
                .having(
                  (error) => error.message,
                  'message',
                  isNot(contains('synthetic-private')),
                ),
          ),
        );
      });
    }
    test('decodes JSON to a Map', () {
      final map = loadSpec('{"openapi":"3.0.0","info":{"title":"X"}}');
      expect(map['openapi'], '3.0.0');
      expect((map['info'] as Map)['title'], 'X');
    });

    test('decodes YAML to a Map with nested maps/lists normalized', () {
      const yaml = '''
openapi: 3.0.0
info:
  title: X
servers:
  - url: https://api.example.com
''';
      final map = loadSpec(yaml);
      expect(map['openapi'], '3.0.0');
      expect((map['info'] as Map)['title'], 'X');
      final servers = map['servers'] as List;
      expect((servers.first as Map)['url'], 'https://api.example.com');
    });

    test('JSON and equivalent YAML produce equal structures', () {
      final fromJson = loadSpec('{"a":{"b":[1,2]}}');
      final fromYaml = loadSpec('a:\n  b:\n    - 1\n    - 2\n');
      expect(fromJson.toString(), fromYaml.toString());
    });

    test('throws FormatException on garbage', () {
      expect(() => loadSpec(':::not valid:::\n\t['), throwsFormatException);
    });

    for (final (problem, input, position) in [
      (
        'duplicate key',
        'openapi: 3.0.0\r\ninfo:\r\n  title: Demo\r\n'
            '  title: synthetic-private-value',
        'line 4, column 3',
      ),
      (
        'unknown tag',
        'openapi: 3.0.0\nx: !!synthetic-private-tag value',
        'line 2, column 4',
      ),
      (
        'unresolved alias',
        'openapi: 3.0.0\nx: *synthetic-private-alias',
        'line 2, column 4',
      ),
    ]) {
      test('YAML $problem retains location without source text', () {
        try {
          loadSpec(input);
          fail('Expected a malformed document');
        } on FormatException catch (error) {
          expect(error.source, isNull);
          expect(error.toString(), isNot(contains('synthetic-private')));
          expect(error.message, contains(position));
        }
      });
    }

    test('throws FormatException when the root is not a map', () {
      expect(() => loadSpec('[1,2,3]'), throwsFormatException);
    });
  });
}
