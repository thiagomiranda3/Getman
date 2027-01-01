import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/utils/variable_autocomplete_query.dart';

void main() {
  group('detectActiveVariableQuery', () {
    test('empty query right after "{{"', () {
      final q = detectActiveVariableQuery('https://{{', 10);
      expect(q, isNotNull);
      expect(q!.query, '');
      expect(q.replaceStart, 10);
      expect(q.replaceEnd, 10);
      expect(q.hasClosingBraces, isFalse);
    });

    test('partial name', () {
      final q = detectActiveVariableQuery('{{ba', 4);
      expect(q!.query, 'ba');
      expect(q.replaceStart, 2);
      expect(q.replaceEnd, 4);
    });

    test('caret inside an already-closed token reports hasClosingBraces', () {
      final q = detectActiveVariableQuery('{{ba}}', 4); // caret before "}}"
      expect(q!.query, 'ba');
      expect(q.hasClosingBraces, isTrue);
    });

    test('paired name ends at its own closing braces, even with a suffix', () {
      const text = '{{ba se@1}}/{{token}}';
      final query = detectActiveVariableQuery(text, 4)!;
      expect(query.query, 'ba');
      expect(query.replaceStart, 2);
      expect(query.replaceEnd, text.indexOf('}}'));
      expect(query.hasClosingBraces, isTrue);
    });

    test('an unfinished name never consumes following literals or tokens', () {
      for (final tail in ['se', '/users', '?q={{id}}', '&b=x', '#tab', '}']) {
        final query = detectActiveVariableQuery('{{ba$tail', 4)!;
        expect(query.query, 'ba');
        expect(query.replaceEnd, 4, reason: tail);
        expect(query.hasClosingBraces, isFalse);
      }
    });

    test('caret after a closed token => no active query', () {
      expect(detectActiveVariableQuery('{{ab}}', 6), isNull);
    });

    test('a space (non-identifier char) ends the token', () {
      expect(detectActiveVariableQuery('{{ab cd', 7), isNull);
    });

    test(r'dynamic var with leading $', () {
      final q = detectActiveVariableQuery(r'{{$gu', 5);
      expect(q!.query, r'$gu');
    });

    test('uses the nearest "{{" and ignores an earlier closed token', () {
      final q = detectActiveVariableQuery('{{a}}/{{b', 9);
      expect(q!.query, 'b');
      expect(q.replaceStart, 8);
    });

    test('single "{" is not a trigger', () {
      expect(detectActiveVariableQuery('{a', 2), isNull);
    });

    test('caret before any "{{" => null', () {
      expect(detectActiveVariableQuery('abc', 2), isNull);
    });
  });
}
