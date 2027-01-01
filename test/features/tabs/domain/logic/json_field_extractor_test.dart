import 'package:flutter_test/flutter_test.dart';
import 'package:getman/features/tabs/domain/logic/json_field_extractor.dart';

void main() {
  test(
    'resuming mid-token counts the same complete keys and stops at damage',
    () {
      for (final sample in [
        r' [ {"quote\"key": 0, "n\u0061me": -1.2e+8}, {"name": true} ]',
        '{"id": {{key}}, "items": [{"😀": false}, {"😀":null}]}',
        r'{"ok":"hello\nworld","next":{"a":0,"b":',
        '{"bad":1e,"ignored":1}',
        '{"bad":01,"ignored":1}',
        r'{"bad":"\u00xz","ignored":1}',
        r'{"bad":"\q","ignored":1}',
        '{"bad":{{ }},"ok":1}',
        '{"bad":{{}},"ignored":1}',
        '{"bad":{{id{part}},"ignored":1}',
        r'{"bad":"a\',
      ]) {
        final expected = extractJsonFieldCounts(sample);
        for (final units in [1, 2, 3, 7]) {
          final scan = JsonFieldScan(sample);
          var steps = 0;
          while (!scan.advance(units)) {
            expect(++steps, lessThanOrEqualTo(sample.length));
          }
          expect(scan.counts, expected, reason: '$sample ($units)');
        }
      }
    },
  );

  test('long contiguous tokens release the caller before the final key', () {
    final text = 'x' * 90000;
    for (final value in [
      '"$text"',
      '{{item$text}}',
      '1' * 90000,
      '${' ' * 90000}true',
    ]) {
      final scan = JsonFieldScan('{"first":$value,"last":1}');
      var steps = 0;
      while (!scan.advance(4096)) {
        expect(++steps, lessThan(50));
        expect(scan.counts['last'], isNull);
      }
      expect(steps, greaterThan(20));
      expect(scan.counts, {'first': 1, 'last': 1});
    }
  });

  test('keeps the exact UTF-8 eligibility and counts duplicate keys', () {
    final limit = '€' * 85;
    final over = '€' * 86;
    final sample = '{"$limit":1,"$over":2,"$limit":3,"":4,"short":5}';
    expect(extractJsonFieldCounts(sample), {limit: 2, 'short': 1});
  });

  test('a very long escaped name cannot hide the next eligible field', () {
    final longest = r'\u0061' * 255;
    final tooLong = longest * 500;
    final sample = '{"$longest":1,"$tooLong":2,"short":3}';
    final scan = JsonFieldScan(sample);
    while (!scan.advance(4096)) {}
    expect(scan.counts, {'a' * 255: 1, 'short': 1});
  });

  test('an interrupted comparison leaves the session baseline untouched', () {
    const baseline = {'old': 4, 'same': 2, 'hidden': 1};
    final changes = JsonFieldChanges(baseline, {'new': 2, 'old': 1, 'same': 3});
    expect(changes.advance(1), isFalse);
    expect(baseline['new'], isNull);
    while (!changes.advance(1)) {}
    expect(changes.additions, {'new': 2, 'same': 1});
    expect(changes.counts, {'new': 2, 'old': 4, 'same': 3, 'hidden': 1});
    final repair = JsonFieldChanges(changes.counts, Map.of(baseline));
    expect(repair.advance(20), isTrue);
    expect(repair.additions, isEmpty);
    expect(repair.counts, changes.counts);
  });

  test('counts nested object keys and objects inside arrays', () {
    expect(
      extractJsonFieldCounts(
        '{"name":"name", "nested":{"name":1}, '
        '"items":[{"name":2}, {"other":true}]}',
      ),
      {'name': 3, 'nested': 1, 'items': 1, 'other': 1},
    );
  });

  test('learns complete keys before incomplete values and closing braces', () {
    expect(extractJsonFieldCounts('{"user": {"email":'), {
      'user': 1,
      'email': 1,
    });
    expect(extractJsonFieldCounts('{"incomplete'), isEmpty);
    expect(extractJsonFieldCounts('{"noColon"'), isEmpty);
  });

  test('decodes escaped property names without matching strings in values', () {
    expect(
      extractJsonFieldCounts(
        r'{"quoted\"key": "\"fake\": 1", "\u006eame": ["value: text"]}',
      ),
      {'quoted"key': 1, 'name': 1},
    );
  });

  test('requires object key context and valid JSON string escapes', () {
    expect(extractJsonFieldCounts('["notAKey": 1]'), isEmpty);
    expect(extractJsonFieldCounts('"notAKey": 1'), isEmpty);
    expect(extractJsonFieldCounts(r'{"bad\q": 1}'), isEmpty);
    expect(extractJsonFieldCounts('{"real": "value": "fake": 1}'), {'real': 1});
    expect(extractJsonFieldCounts('{"": 1}'), isEmpty);
  });

  test('stops at malformed string values before learning subsequent keys', () {
    expect(extractJsonFieldCounts(r'{"valid":"bad\q","later":1}'), {
      'valid': 1,
    });
  });

  test('continues learning after opaque unquoted variable values', () {
    expect(
      extractJsonFieldCounts(
        '{"id": {{id}}, "name": "x", '
        r'"items": [{{ dynamic value }}, {"nested": {{$timestamp}}}]}',
      ),
      {'id': 1, 'name': 1, 'items': 1, 'nested': 1},
    );
    expect(extractJsonFieldCounts('{"value": {{"fake":1}}, "real": 2}'), {
      'value': 1,
      'real': 1,
    });
    expect(extractJsonFieldCounts('{{key}}: 1'), isEmpty);
    expect(extractJsonFieldCounts('{"value": {{incomplete'), {'value': 1});
  });

  test('stays iterative for deeply nested arrays', () {
    final prefix = List.filled(10000, '[').join();
    expect(extractJsonFieldCounts('$prefix{"leaf":'), {'leaf': 1});
  });
}
