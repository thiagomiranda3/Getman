// IO boundary and pure preview of a Postman schema 3 directory.
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/folder_chain.dart';
import 'package:getman/core/utils/postman/bruno_directory_io.dart';
import 'package:getman/core/utils/postman/migration_preview.dart';

const _request = r'''
$kind: http-request
method: POST
url: https://api.example/v1/pets/:id
headers:
  - {key: Accept, value: application/json}
pathVariables:
  - {key: id, value: '42'}
queryParams:
  - {key: limit, value: '1'}
auth: {type: inherit}
body:
  type: json
  content: '{"id":42}'
scripts: {preRequest: 'dangerous()'}
examples: [{name: skipped}]
''';
void main() {
  test('ordered siblings, nested folder, inherited auth, no scripts', () {
    final preview = previewPostmanV3({
      '.resources/definition.yaml': r'''
$kind: collection
name: Animals
auth:
  type: bearer
  credentials: [{key: token, value: '{{token}}'}]
variables: [{key: token, type: secret, value: local}]
''',
      'A.request.yaml': '${_request}order: 500\n',
      'B.request.yml': '${_request}order: 1.5\n',
      'Pets/.resources/definition.yaml': r'''
$kind: folder
name: My pets
order: 2
''',
      'Pets/save.request.yaml': _request,
      'Pets/save.resources/examples/ok.yaml': 'unread',
      'Pets/save.resources/scripts/test.js': 'unread',
      'Pets/image.png': 'unread',
      'Other.request.yaml': r'$kind: grpc-request',
    });
    final root = preview.root;
    expect(root.name, 'Animals');
    expect(root.secretKeys, contains('token'));
    expect(root.children.map((n) => n.name), ['B', 'My pets', 'A']);
    final folder = root.children[1];
    final req = folder.children.single.config!;
    final chain = FolderChain([
      for (final n in [root, folder])
        (id: n.id, name: n.name, defaults: n.folderDefaults),
    ]);
    expect(chain.apply(req).auth['token'], '{{token}}');
    expect(req.url, 'https://api.example/v1/pets/42?limit=1');
    expect(req.headers['Content-Type'], 'application/json');
    expect(req.body, '{"id":42}');
    expect(req.scripts.isEmpty, isTrue);
    expect(
      preview.skipped,
      containsAll([
        'Pets/save.request.yaml · scripts',
        'Pets/save.request.yaml · examples',
        'Pets/save.resources/examples/ok.yaml',
        'Pets/save.resources/scripts/test.js',
        'Other.request.yaml · grpc-request',
        'Pets/image.png',
      ]),
    );
  });
  test('CLI definitions and map rows preserve a single copy of the query', () {
    final preview = previewPostmanV3({
      '.resources/definition.yaml': r'''
$kind: collection
name: Getman Test
variables:
  host: "https://example.test"
''',
      'Payments/.resources/definition.yaml': r'''
$kind: collection
name: Payments
order: 300
auth:
  type: bearer
  credentials:
    token: "{{token}}"
''',
      'Payments/Search.request.yaml': r'''
$kind: http-request
name: Search
order: 100
url: '{{host}}/search?q=shoes&page=2'
method: GET
queryParams:
  q: shoes
  page: '2'
headers:
  X-Mode: 'synthetic'
''',
    });
    expect(preview.skipped, isEmpty);
    final folder = preview.root.children.single;
    expect(folder.folderDefaults.auth['token'], '{{token}}');
    final config = folder.children.single.config!;
    expect(config.url, '{{host}}/search?q=shoes&page=2');
    expect(config.headers['X-Mode'], 'synthetic');
    expect(config.auth['type'], 'inherit');
  });
  test('disabled rows stay inactive and resource references are skipped', () {
    final preview = previewPostmanV3({
      'save.request.yaml': r'''
$kind: http-request
method: POST
url: https://example.test/?q=1&q=2
queryParams:
  - {key: q, value: '1'}
  - {key: skip, value: '3', disabled: true}
  - {key: q, value: '2'}
headers:
  - {key: X-Token, value: '{{key}}', disabled: true}
body:
  type: formdata
  content:
    - {key: upload, type: file, src: ../ignored}
    - {key: name, type: text, value: example}
settings: {strictSSL: false}
scripts: [{type: beforeRequest, code: 'ignore()'}]
unknown: ignored
''',
      '.resources/save.resources/examples/sample.example.yaml': '',
    });
    final config = preview.root.children.single.config!;
    expect(config.disabledHeaderKeys, {'X-Token'});
    expect(config.headers['X-Token'], '{{key}}');
    expect(config.url, 'https://example.test/?q=1&q=2');
    expect(config.disabledParams.single.key, 'skip');
    expect(config.disabledParams.single.rowIndex, 1);
    expect(config.formFields.single.name, 'name');
    expect(config.scripts.isEmpty, isTrue);
    expect(
      preview.skipped,
      containsAll([
        'save.request.yaml · body · upload',
        'save.request.yaml · settings',
        'save.request.yaml · scripts',
        'save.request.yaml · unknown',
        '.resources/save.resources/examples/sample.example.yaml',
      ]),
    );
  });
  test('refuses collisions, including merged folder names and aliases', () {
    for (final pair in [
      ('A.request.yaml', 'a.request.yaml'),
      ('A.request.yaml', 'A.request.yml'),
      ('Pets/a.request.yaml', 'pets/b.request.yaml'),
      ('Pets/a.request.yaml', 'Pets.request.yaml'),
      ('../a.request.yaml', 'b.request.yaml'),
    ]) {
      expect(
        () => previewPostmanV3({pair.$1: _request, pair.$2: _request}),
        throwsFormatException,
      );
    }
  });
  test('reader never opens links, scripts or external file paths', () {
    final temp = Directory.systemTemp.createTempSync('postman-v3-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final root = Directory('${temp.path}/collection')..createSync();
    final outside = File('${temp.path}/external.request.yaml')
      ..writeAsBytesSync([255]);
    Link('${root.path}/external.request.yaml').createSync(outside.path);
    Link('${root.path}/linked').createSync(temp.path);
    final scripts = Directory('${root.path}/test.resources/scripts')
      ..createSync(recursive: true);
    File('${scripts.path}/invalid.request.yaml').writeAsBytesSync([255]);
    File('${root.path}/test.request.yaml').writeAsStringSync('''
method: POST
url: https://example.org
body: {type: file, content: {src: ../external.request.yaml}}
''');
    final files = readPostmanDirectory(root.path);
    final result = previewPostmanV3(files);
    expect(result.root.children.single.config!.bodyFilePath, isNull);
    expect(
      result.skipped,
      containsAll([
        'external.request.yaml',
        'linked',
        'test.resources/scripts/invalid.request.yaml',
        'test.request.yaml · body',
      ]),
    );
  }, skip: Platform.isWindows);
}
