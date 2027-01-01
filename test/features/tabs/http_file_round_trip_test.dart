// The .http text seen outside the app and the imported request must agree.
// Exercise the actual send serializer locally without sending a request.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/tabs/data/request_serializer.dart';
import 'package:getman/features/tabs/domain/logic/request_files.dart';

const _formType = 'application/x-www-form-urlencoded';
const _request = HttpRequestConfigEntity(
  id: 'export',
  url: 'https://example.invalid/endpoint?key=1&key=2',
  method: 'POST',
);

ImportedRequests _read(String text) =>
    readRequests((har: false, sensitive: false, text: text));

String _write(HttpRequestConfigEntity config) =>
    writeHttp([(name: 'Example', config: config)]);

void main() {
  test(
    'Form round trip keeps editable pairs, templates and effective headers',
    () async {
      const fields = [
        MultipartFieldEntity(name: 'x+y', value: 'a b + 2&3'),
        MultipartFieldEntity(name: 'x+y'),
        MultipartFieldEntity(name: '{{k&=+}}', value: 'á☃{{site name}}/+/='),
        MultipartFieldEntity(name: 'items', value: '{{v}}%20{{v}}'),
      ];
      final config = _request.copyWith(
        bodyType: BodyType.urlencoded,
        formFields: fields,
        headers: const {
          'content-type': 'application/json',
          'X-Name': '{{site name}}',
          'X-Off': 'disabled',
        },
        disabledHeaderKeys: const {'X-Off'},
      );
      final text = _write(config);
      expect(text, contains('Content-Type: $_formType'));
      expect(text, isNot(contains('application/json')));
      expect(text, isNot(contains('disabled')));
      expect(text, contains('x%2By=a+b+%2B+2%263&x%2By='));
      expect(text, contains('{{site name}}%2F'));
      final result = _read(text);
      expect(result.skipped, 0);
      final imported = result.items.single.config;
      expect(imported.url, config.url);
      expect(imported.bodyType, BodyType.urlencoded);
      expect(imported.formFields, fields);
      expect(imported.body, isEmpty);
      expect(imported.headers, {
        'Content-Type': _formType,
        'X-Name': '{{site name}}',
      });
      final data = await RequestSerializer.buildBody(
        config: imported,
        headers: {...imported.headers},
        envVars: {'k&=+': 'árvore', 'site name': 'A+B&c=3', 'v': '1'},
      );
      expect(data, {
        'x+y': ['a b + 2&3', ''],
        'árvore': ['á☃A+B&c=3/+/='],
        'items': ['1%201'],
      });
    },
  );

  test('a header starting with & cannot turn into a query continuation', () {
    final config = _request.copyWith(
      headers: const {'&trace': 'v=1', '&flag': '', 'X-Enable': 'a:b'},
    );
    final saved = _read(_write(config)).items.single.config;
    expect(saved.url, config.url);
    expect(saved.headers, config.headers);
    final continued = _read(
      'GET https://example.invalid/\n?first=1\n&target=https://example.invalid/\nX: t',
    ).items.single.config;
    expect(
      continued.url,
      'https://example.invalid/?first=1&target=https://example.invalid/',
    );
    expect(continued.headers, {'X': 't'});
  });

  for (final name in ['', '###Next', '  X', '?flag', 'bad:name']) {
    test('refuse a header that would be lost or split on import: "$name"', () {
      expect(
        () => _write(_request.copyWith(headers: {name: 'value'})),
        throwsFormatException,
      );
    });
  }

  test('file variables are values even when they contain form separators', () {
    final request = _read(
      '@one = a+b&c=3\r\n### Send\r\nPOST https://example.invalid\r\n'
      'CONTENT-TYPE: $_formType\r\n\r\nx={{one}}&x=two%2Bthree',
    ).items.single.config;
    expect(request.formFields, const [
      MultipartFieldEntity(name: 'x', value: 'a+b&c=3'),
      MultipartFieldEntity(name: 'x', value: 'two+three'),
    ]);
  });

  for (final body in [
    'x=%7B%7Bsite%7D%7D',
    'x=bad%ZZ',
    'x=bare&flag',
    '=empty-key',
    'x=one%20two',
    'x=%FF',
    'x=a&b&c=',
  ]) {
    test('a noncanonical or literal external form stays raw: $body', () {
      final c = _read(
        'POST https://example.invalid\nContent-Type: $_formType\n\n$body',
      ).items.single.config;
      expect(c.bodyType, BodyType.raw);
      expect(c.body, body);
      expect(c.formFields, isEmpty);
    });
  }

  test(
    'HAR keeps its encoded capture and never activates encoded templates',
    () {
      final har = jsonEncode({
        'log': {
          'entries': [
            {
              'request': {
                'method': 'POST',
                'url': _request.url,
                'postData': {
                  'mimeType': _formType,
                  'params': [
                    {'name': 'key', 'value': '{{literal}}'},
                  ],
                },
              },
            },
          ],
        },
      });
      final parsed = readRequests((har: true, text: har, sensitive: false))
          .items
          .single
          .config;
      expect(parsed.bodyType, BodyType.raw);
      expect(parsed.body, 'key=%7B%7Bliteral%7D%7D');
    },
  );

  test('only the separators between exported requests are removed', () {
    const bodies = ['a\r\nb\n\n', '\n', 'raw\r\n', 'c\nd\n\n\n'];
    final result = _read(
      writeHttp([
        for (final (i, body) in bodies.indexed)
          (
            name: 'Item $i',
            config: _request.copyWith(
              body: body,
              headers: const {'X-Template': '{{name}}'},
            ),
          ),
      ]),
    );
    expect(result.skipped, 0);
    expect(result.items.map((row) => row.config.body), bodies);
    expect(result.items.map((row) => row.name), [
      'Item 0',
      'Item 1',
      'Item 2',
      'Item 3',
    ]);
  });

  for (final text in ['< ./body.json', 'raw\n> {% response %}', '### Extra']) {
    test('refuse a body the import preview would skip or split: $text', () {
      expect(
        () => _write(_request.copyWith(body: text)),
        throwsFormatException,
      );
    });
  }
}
