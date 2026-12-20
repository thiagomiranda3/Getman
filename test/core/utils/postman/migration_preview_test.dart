// Migration must remain offline and explicit, with new IDs and inert scripts.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/utils/postman/migration_preview.dart';
import 'package:getman/core/utils/postman/postman_collection_mapper.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';

void main() {
  test('Postman flags unsupported auth through nested inheritance', () {
    const file = '''
{"info":{"name":"Store","schema":"v2.1"},"auth":{"type":"digest"},
 "variable":[{"key":"account","value":"sensitive","secret":true}],
 "item":[{"name":"Shop","item":[
   {"name":"List","request":{"url":"https://example.com"}},
   {"name":"Free","request":{"auth":{"type":"noauth"}}},
   {"name":"Login","request":{"auth":{"type":"oauth2",
     "oauth2":[{"key":"grant_type","value":"password"}]}}}
 ]}]}''';
    final report = previewPostman(file);
    expect(report.root.secretKeys, contains('account'));
    expect(report.skipped.where((s) => s.contains('digest')), hasLength(3));
    expect(report.skipped.last, contains('password'));
    expect(report.skipped.any((s) => s.contains('Free')), isFalse);
  });
  test('Bruno secrets, rejected authorization header and inherited auth', () {
    final result = previewBruno(const {
      'opencollection.yml': '''
opencollection: 0.1.0
request:
  headers: [{name: Authorization, value: hidden}]
  variables: [{name: pin, value: abc, secret: true}]
''',
      'environments/demo.yml': '''
variables: [{name: number, value: xyz, type: secret}]
''',
      'request.yml': '''
http: {method: GET, url: "https://example.com", auth: {type: inherit}}
''',
    });
    expect(result.root.secretKeys, contains('pin'));
    expect(result.environments.single.secretKeys, contains('number'));
    expect(result.root.folderDefaults.headers, isEmpty);
    expect(result.skipped.single, contains('Authorization → AUTH'));
    expect(result.root.children.single.config!.auth['type'], 'inherit');
  });
  test('Insomnia preserves explicit marking in child environment', () {
    final result = previewInsomnia('''
type: collection.insomnia.rest/5.0
name: Account
environments:
  data:
    pin: {value: hidden, type: secret}
  subEnvironments:
    - name: Dev
      data: {other: text}
collection:
  - name: Status
    method: GET
    url: https://example.com
    authentication: {type: inherit}
''');
    expect(result.environments.last.secretKeys, contains('pin'));
    expect(result.root.children.single.config!.auth['type'], 'inherit');
    expect(result.skipped, isEmpty);
  });

  test('Postman preview reports descendants and validates hooks', () {
    const text = '''
{"info":{"name":"Store","schema":"v2.1"},
     "event":[{"script":{"src":"https://example.com/no-fetch.js"}}],
     "item":[{"name":"Products","event":[{"script":{"exec":[""]}}],
       "item":[{"name":"List","request":{"method":"GET","url":"{{base}}/list"}},
               {"name":"Item","request":{"method":"GET","url":"{{base}}/item"}}]}]}''';
    expect(() => PostmanCollectionMapper.fromJson(text), throwsFormatException);
    final report = previewPostman(text);
    expect(report.skipped, hasLength(3));
    expect(report.skipped.last, contains('Products / Item'));
    expect(
      report.root.children.single.children.first.config!.scripts.isEmpty,
      isTrue,
    );
    expect(
      () => previewPostman(text.replaceFirst('[""]', '[1]')),
      throwsFormatException,
    );
  });
  test('Bruno YAML imports nested requests in sequence with new IDs', () {
    const files = {
      'opencollection.yml': 'opencollection: 0.1.0\ninfo: {name: Shop}',
      'users/folder.yml': 'info: {name: Users, type: folder}',
      'users/a.yml': 'info: {name: A, seq: 2}\nhttp: {url: "https://host/a", method: POST}',
      'users/b.yml': 'info: {name: B, seq: 1}\nhttp: {url: "{{host}}/b", method: GET, auth: {type: bearer, token: "{{token}}"}}\nruntime: {scripts: external}',
      'legacy.bru': 'ignored',
    };
    final result = previewBruno(files);
    final req = result.root.children.single.children.first;
    expect(req.name, 'B');
    final reversed = result.root.children.single.children.reversed.toList();
    expect(inSourceOrder(reversed, sourceOrderFor(result.root)).first, req);
    expect(req.config!.url, '{{host}}/b');
    expect(req.config!.auth['token'], '{{token}}');
    expect(result.skipped, hasLength(2));
    expect(previewBruno(files).root.id, isNot(result.root.id));
  });
  test(
    'Insomnia keeps names under different parents and deactivates tags/scripts',
    () {
      const source = '''
type: collection.insomnia.rest/5.0
name: Example
environments:
  name: Base
  data: { host: example.org }
collection:
  - name: A
    children:
      - name: Get
        method: GET
        url: https://{{ _.host }}
        scripts: {preRequest: x}
  - name: B
    children:
      - name: Get
        method: POST
        url: https://example.org
        body:
          text: "{% plugin %}"
''';
      final result = previewInsomnia(source);
      expect(result.environments.single.variables['host'], 'example.org');
      final first = result.root.children.first.children.single;
      final last = result.root.children.last.children.single;
      expect(first.name, last.name);
      expect(first.id, isNot(last.id));
      expect(first.config!.url, 'https://{{host}}');
      expect(last.config!.body, isEmpty);
      expect(result.skipped, hasLength(2));
    },
  );
}
