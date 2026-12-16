// Request Inspector masking and structural baseline comparison.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/request_inspection.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/domain/usecases/compare_baseline.dart';

HttpResponseEntity _response(String body, {int ms = 500, int status = 200}) =>
    HttpResponseEntity(
      body: body,
      statusCode: status,
      durationMs: ms,
      headers: const {},
    );

void main() {
  test('baseline rejects oversized UTF-8, failed sends and previews', () {
    expect(canSetBaseline(_response('€' * 400000)), isFalse);
    expect(canSetBaseline(_response('fail', status: 0)), isFalse);
    expect(
      canSetBaseline(
        _response('[binary · 60 MB — too large to buffer; open externally]'),
      ),
      isFalse,
    );
    expect(canSetBaseline(_response('á')), isTrue);
  });

  test(
    'masked cURL removes credentials, preserves duplicate public fields',
    () {
      final trace = RequestInspection(apiKey: 'custom');
      trace.hops.add((
        method: 'POST',
        url: 'https://private@api.dev/?q=1&q=2&Custom=private&x=hide%20me',
        headers: {
          'aUthOrization': 'Bearer private',
          'cookie': 'sid=private',
          'x-name': 'hide me',
          'Content-Length': '123',
        },
        status: 200,
        body: '''{"a":[{"password":"private"}],"title":"it's here"}''',
        previewOnly: false,
      ));
      final safe = trace.display(0, {'hide me'}, reveal: false);
      final curl = RequestInspection.curl(safe);
      expect(curl, isNot(contains('private')));
      expect(curl, isNot(contains('hide')));
      expect(curl, isNot(contains('Content-Length')));
      expect(curl, contains('q=1&q=2'));
      expect(curl, contains(r"it'\''s here"));
      expect(trace.display(0, {}, reveal: true), trace.hops.single);
    },
  );

  test('baseline classifies JSON paths and ignores object key order', () {
    final before = _response('{"a":[1,2],"b":0,"c":null}');
    final same = _response('{"c":null, "b":0, "a":[1,2]}');
    expect(compareBaseline((before: before, after: same)).changed, isFalse);
    final after = _response('{"a":["1",3],"d":1,"c":null}');
    final report = compareBaseline((before: before, after: after));
    expect(report.paths, {
      FieldChange.added: [r'$.d'],
      FieldChange.removed: [r'$.b'],
      FieldChange.type: [r'$.a[0]'],
      FieldChange.value: [r'$.a[1]'],
    });
    expect(
      compareBaseline((
        before: before,
        after: _response(before.body, ms: 600),
      )).slower,
      isTrue,
    );
    expect(
      compareBaseline((
        before: before,
        after: _response(before.body, status: 404),
      )).changed,
      isTrue,
    );
  });

  test('a different change type at the path limit is safe', () {
    final before = _response(jsonEncode(List.filled(100, 0)));
    final after = _response(jsonEncode(List.filled(101, 1)));
    final report = compareBaseline((before: before, after: after));
    expect(report.paths[FieldChange.value], hasLength(100));
    expect(report.paths[FieldChange.added], ['…']);
  });
}
