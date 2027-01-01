import 'package:flutter_test/flutter_test.dart';
import 'package:getman/features/tabs/domain/logic/json_body_validation.dart';
import 'package:getman/features/tabs/domain/logic/json_error_offset.dart';

void main() {
  group('validateJsonBody', () {
    for (final body in [
      '',
      '  \n\t',
      '{}',
      '[]',
      'true',
      'null',
      '42',
      '"hello"',
      '{"nested":[1,{"ok":true}],"value":null}',
      '{"quoted":"{{name}}", "value":{{payload}}}',
      r'[{{first}}, {{second}}, "escaped \" {{third}}"]',
      r'{"key":"{{name}}", "id":{{$guid}}}',
      '{{wholeBody}}',
    ]) {
      test('accepts JSON template $body', () {
        expect(validateJsonBody(body), isNull);
      });
    }

    for (final body in [
      '{',
      '[1,]',
      '{"a":1,}',
      '{"a":1 "b":2}',
      '{"a":{{value}} "b":2}',
      '[{{a}}{{b}}]',
      '{"a":{{value}},}',
      '{{name}}123',
      '{"a":{{incomplete}',
      r'{"bad":"\q {{name}}"}',
      '{"bad":"unterminated {{name}}}',
      '{"bad":{{name}} false}',
    ]) {
      test('reports malformed JSON template $body', () {
        final error = validateJsonBody(body);
        expect(error, isNotNull);
        expect(error!.message, isNotEmpty);
        expect(error.offset, inInclusiveRange(0, body.length));
      });
    }

    for (final (source, expected) in const [
      ('{\n "a": }', 8),
      ('[true,false,]', 12),
      ('{"k":null,}', 10),
      ('{"a":1 "b":2}', 7),
      ('{"a" 1}', 5),
      ('[{"n": 1e+}]', 10),
      ('{"x":truX}', 5),
      (r'"a\u01', 6),
      (r'"a\u0X', 3),
      (r'["ok\u00a0", 0e+2,]', 18),
      ('[01]', 2),
      ('[-]', 2),
      ('[{}]x', 4),
      (r'["bad\u123z"]', 6),
      ('"x\n"', 2),
      ('"unclosed', 9),
      ('[1,{"in":[]},null, ]', 19),
    ]) {
      test('reports the malformed token at $expected for $source', () {
        expect(jsonErrorOffset(source), expected);
        expect(validateJsonBody(source)!.offset, expected);
      });
    }

    test('an error does not echo private values in decoder excerpts', () {
      const body = '{"private":"abc", "x": !}';
      final error = validateJsonBody(body)!;
      expect(error.offset, body.indexOf('!'));
      expect(error.message, isNot(contains('abc')));
      expect(error.message, isNot(contains('private')));
    });

    test('deeply nested arrays keep the source position', () {
      final body = '${'[' * 12000}false,${']' * 12000}';
      expect(jsonErrorOffset(body), 12006);
      expect(validateJsonBody(body)!.offset, 12006);
    });

    test('keeps original Unicode offsets after unquoted placeholders', () {
      const body = '{\n"😀":{{value}},\n"x": ]\n}';
      final error = validateJsonBody(body)!;
      expect(error.offset, 23);
      expect(error.line, 3);
      expect(error.column, 6);
    });

    test('keeps malformed escape visible beside a placeholder', () {
      const body = r'{"x":"\q{{name}}"}';
      final error = validateJsonBody(body)!;
      expect(error.offset, 8);
      expect(error.line, 1);
      expect(error.column, 9);
    });
  });
}
