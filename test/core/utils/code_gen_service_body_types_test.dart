// test/core/utils/code_gen_service_body_types_test.dart
//
// Per-language body-type coverage for CodeGenService: multipart/binary/
// urlencoded emitters in every target, the GraphQL envelope's lenient
// variables parsing, and the empty-raw-body "no data" branches.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/code_gen_service.dart';
import 'package:getman/core/utils/environment_resolver.dart';

void main() {
  const multipart = HttpRequestConfigEntity(
    id: 'm',
    method: 'POST',
    url: 'https://api.dev/upload',
    bodyType: BodyType.multipart,
    formFields: [
      MultipartFieldEntity(name: 'field', value: 'v'),
      MultipartFieldEntity(name: 'pic', isFile: true, filePath: '/tmp/pic.png'),
      MultipartFieldEntity(name: '', value: 'zzz-skipped'),
    ],
  );

  const binary = HttpRequestConfigEntity(
    id: 'b',
    method: 'POST',
    url: 'https://api.dev/upload',
    bodyType: BodyType.binary,
    bodyFilePath: '/tmp/data.bin',
  );

  const urlencoded = HttpRequestConfigEntity(
    id: 'u',
    method: 'POST',
    url: 'https://api.dev/form',
    bodyType: BodyType.urlencoded,
    formFields: [
      MultipartFieldEntity(name: 'a', value: '1'),
      MultipartFieldEntity(name: 'upload', isFile: true, filePath: '/f'),
    ],
  );

  group('ordered form snippets', () {
    String resolve(String value) => EnvironmentResolver.resolve(value, const {
      'field': 'tag',
      'alias': '{{field}}',
      'empty': '',
    });
    const fields = [
      MultipartFieldEntity(name: 'tag', value: 'first'),
      MultipartFieldEntity(name: 'other', value: 'a+b & c'),
      MultipartFieldEntity(name: '', value: 'skip-unnamed'),
      MultipartFieldEntity(name: '{{field}}', value: '{{empty}}'),
      MultipartFieldEntity(name: 'file', isFile: true, filePath: '/hidden'),
      MultipartFieldEntity(name: '{{alias}}', value: 'last'),
    ];
    final repeated = urlencoded.copyWith(formFields: fields);
    final upload = multipart.copyWith(
      formFields: const [
        MultipartFieldEntity(name: 'tag', value: 'first'),
        MultipartFieldEntity(
          name: '{{field}}',
          isFile: true,
          filePath: 'a.txt',
        ),
        MultipartFieldEntity(name: 'other', value: 'middle'),
        MultipartFieldEntity(name: '{{alias}}', value: '{{empty}}'),
        MultipartFieldEntity(name: 'tag', isFile: true, filePath: 'b.txt'),
      ],
    );

    for (final target in [CodeGenTarget.jsFetch, CodeGenTarget.nodeAxios]) {
      test('${target.label} keeps resolved names in URLSearchParams', () {
        final out = CodeGenService.generate(repeated, target, resolve: resolve);
        expect(
          out,
          contains(
            "new URLSearchParams([['tag', 'first'], ['other', 'a+b & c'], "
            "['tag', ''], ['tag', 'last']])",
          ),
        );
        expect(out, isNot(contains('/hidden')));
        expect(out, isNot(contains('skip-unnamed')));
      });

      test('${target.label} treats JS property names as form data', () {
        for (final key in ['__proto__', 'constructor', 'prototype']) {
          final config = urlencoded.copyWith(
            formFields: const [MultipartFieldEntity(name: '{{key}}')],
          );
          final out = CodeGenService.generate(
            config,
            target,
            resolve: (value) => value.replaceAll('{{key}}', key),
          );
          expect(out, contains("new URLSearchParams([['$key', '']])"));
        }
      });

      test('${target.label} keeps numeric keys in row order', () {
        final config = urlencoded.copyWith(
          formFields: const [
            MultipartFieldEntity(name: 'z', value: 'a'),
            MultipartFieldEntity(name: '12', value: 'b'),
            MultipartFieldEntity(name: '2', value: 'c'),
          ],
        );
        final out = CodeGenService.generate(config, target);
        expect(out, contains("[['z', 'a'], ['12', 'b'], ['2', 'c']]"));
      });

      test('${target.label} keeps each file hint between text appends', () {
        final out = CodeGenService.generate(upload, target, resolve: resolve);
        String file(String path) => target == CodeGenTarget.jsFetch
            ? "// form.append('tag', /* File for $path */);"
            : "// form.append('tag', fs.createReadStream('$path'));";
        expect(out.split('\n').where((line) => line.contains('form.append(')), [
          "form.append('tag', 'first');",
          file('a.txt'),
          "form.append('other', 'middle');",
          "form.append('tag', '');",
          file('b.txt'),
        ]);
      });
    }

    test('identical empty rows stay distinct without a resolver', () {
      const empty = MultipartFieldEntity(name: 'tag');
      final input = urlencoded.copyWith(formFields: const [empty, empty]);
      for (final target in [CodeGenTarget.jsFetch, CodeGenTarget.nodeAxios]) {
        final out = CodeGenService.generate(input, target);
        expect(
          out,
          contains("new URLSearchParams([['tag', ''], ['tag', '']])"),
        );
      }
      final python = CodeGenService.generate(
        input,
        CodeGenTarget.pythonRequests,
      );
      expect(python, contains("data = [('tag', ''), ('tag', '')]\n"));
    });

    test('Python passes all resolved urlencoded pairs to requests', () {
      final out = CodeGenService.generate(
        repeated,
        CodeGenTarget.pythonRequests,
        resolve: resolve,
      );
      expect(
        out,
        contains(
          "data = [('tag', 'first'), ('other', 'a+b & c'), "
          "('tag', ''), ('tag', 'last')]\n",
        ),
      );
      expect(
        out,
        contains("requests.request('POST', url, headers=headers, data=data)"),
      );
      expect(out, isNot(contains('/hidden')));
    });

    test('Python preserves mixed multipart values and files with one name', () {
      final out = CodeGenService.generate(
        upload,
        CodeGenTarget.pythonRequests,
        resolve: resolve,
      );
      expect(
        out,
        contains(
          'files = [\n'
          "    ('tag', (None, 'first')),\n"
          "    ('tag', open('a.txt', 'rb')),\n"
          "    ('other', (None, 'middle')),\n"
          "    ('tag', (None, '')),\n"
          "    ('tag', open('b.txt', 'rb')),\n"
          ']\n',
        ),
      );
      expect(
        out,
        contains("requests.request('POST', url, headers=headers, files=files)"),
      );
      expect(out, isNot(contains("'Content-Type'")));
    });

    test('cURL, Go and Java already keep each resolved urlencoded row', () {
      for (final target in [CodeGenTarget.curl, CodeGenTarget.goNetHttp]) {
        final out = CodeGenService.generate(repeated, target, resolve: resolve);
        expect(out, contains('tag=first&other=a%2Bb+%26+c&tag=&tag=last'));
      }
      final java = CodeGenService.generate(
        repeated,
        CodeGenTarget.javaOkHttp,
        resolve: resolve,
      );
      expect(java.split('\n').where((line) => line.contains('.add(')), [
        '  .add("tag", "first")',
        '  .add("other", "a+b & c")',
        '  .add("tag", "")',
        '  .add("tag", "last")',
      ]);
    });
  });

  group('single-line form values and file hints', () {
    const path = 'folder\\u000a\r\nline\u2028next\u2029file.txt';
    const escapedPath = r'folder\\u000a\r\nline\u2028next\u2029file.txt';
    final upload = multipart.copyWith(
      formFields: const [
        MultipartFieldEntity(name: "id'\r\n", value: 'one\r\ntwo'),
        MultipartFieldEntity(name: "id'\r\n", isFile: true, filePath: path),
      ],
    );

    for (final target in [CodeGenTarget.jsFetch, CodeGenTarget.nodeAxios]) {
      test('${target.label} escapes names and paths in file comments', () {
        final out = CodeGenService.generate(upload, target);
        final hint = target == CodeGenTarget.jsFetch
            ? '/* File for $escapedPath */'
            : "fs.createReadStream('$escapedPath')";
        expect(
          out,
          contains(
            r"form.append('id\'\r\n', 'one\r\ntwo');"
            '\n'
            r"// form.append('id\'\r\n', "
            '$hint);\n',
          ),
        );
      });
    }

    test('Python file tuples escape quotes, backslashes and CRLF', () {
      final out = CodeGenService.generate(upload, CodeGenTarget.pythonRequests);
      expect(out, contains(r"('id\'\r\n', (None, 'one\r\ntwo'))"));
      expect(
        out,
        contains(
          r"('id\'\r\n', "
          "open('$escapedPath', 'rb'))",
        ),
      );
    });

    test('each file hint escapes its own delimiters', () {
      final input = multipart.copyWith(
        formFields: const [
          MultipartFieldEntity(
            name: 'doc',
            isFile: true,
            filePath: '''demo*/it's "one".txt''',
          ),
        ],
      );
      String snippet(CodeGenTarget target) =>
          CodeGenService.generate(input, target);
      expect(
        snippet(CodeGenTarget.jsFetch),
        contains(r'''/* File for demo*\/it's "one".txt */'''),
      );
      expect(
        snippet(CodeGenTarget.nodeAxios),
        contains(r'''fs.createReadStream('demo*/it\'s "one".txt')'''),
      );
      expect(
        snippet(CodeGenTarget.javaOkHttp),
        contains(r'''new File("demo*/it's \"one\".txt")'''),
      );
    });

    test('Java commented file parts use escaped string literals', () {
      final out = CodeGenService.generate(upload, CodeGenTarget.javaOkHttp);
      expect(
        out,
        contains(
          '// .addFormDataPart("id\'\\r\\n", "$escapedPath", '
          'RequestBody.create(new File("$escapedPath"), null))\n',
        ),
      );
    });

    for (final target in [
      CodeGenTarget.jsFetch,
      CodeGenTarget.nodeAxios,
      CodeGenTarget.goNetHttp,
      CodeGenTarget.javaOkHttp,
    ]) {
      test('${target.label} binary file hint stays on one line', () {
        final out = CodeGenService.generate(
          binary.copyWith(bodyFilePath: path),
          target,
        );
        final hint = out
            .split('\n')
            .singleWhere((line) => line.contains('folder'));
        expect(hint.trimLeft(), startsWith('//'));
        expect(hint, contains(escapedPath));
      });
    }
  });

  group('graphql envelope variables parsing (lenient)', () {
    test('invalid variables JSON degrades to an empty object', () {
      const config = HttpRequestConfigEntity(
        id: 'g',
        method: 'POST',
        url: 'https://api.dev/graphql',
        bodyType: BodyType.graphql,
        body: 'query { me }',
        graphqlVariables: '{oops',
      );
      final out = CodeGenService.generate(config, CodeGenTarget.curl);
      expect(out, contains('"variables":{}'));
      expect(out, contains('query { me }'));
    });

    test('blank variables text becomes an empty object', () {
      const config = HttpRequestConfigEntity(
        id: 'g',
        method: 'POST',
        url: 'https://api.dev/graphql',
        bodyType: BodyType.graphql,
        body: 'query { me }',
        graphqlVariables: '   ',
      );
      final out = CodeGenService.generate(config, CodeGenTarget.curl);
      expect(out, contains('"variables":{}'));
    });

    test('JS fetch wraps the envelope as the body', () {
      const config = HttpRequestConfigEntity(
        id: 'g',
        method: 'POST',
        url: 'https://api.dev/graphql',
        bodyType: BodyType.graphql,
        body: 'query { me }',
        graphqlVariables: '{"x":1}',
      );
      final out = CodeGenService.generate(config, CodeGenTarget.jsFetch);
      expect(out, contains('body:'));
      expect(out, contains('"query"'));
      expect(out, contains('"x":1'));
    });
  });

  group('JavaScript fetch body types', () {
    test('urlencoded uses URLSearchParams and skips file rows', () {
      final out = CodeGenService.generate(urlencoded, CodeGenTarget.jsFetch);
      expect(out, contains("body: new URLSearchParams({ 'a': '1' })"));
      expect(out, isNot(contains('upload')));
    });

    test('multipart appends text fields, comments file rows, skips '
        'nameless rows', () {
      final out = CodeGenService.generate(multipart, CodeGenTarget.jsFetch);
      expect(out, contains('const form = new FormData();'));
      expect(out, contains("form.append('field', 'v');"));
      expect(
        out,
        contains("// form.append('pic', /* File for /tmp/pic.png */);"),
      );
      expect(out, contains('body: form,'));
      expect(out, isNot(contains('zzz-skipped')));
    });

    test('binary emits an attach-the-file comment and no body option', () {
      final out = CodeGenService.generate(binary, CodeGenTarget.jsFetch);
      expect(
        out,
        contains('// Attach the file at /tmp/data.bin as the request body.'),
      );
      expect(out, isNot(contains('body:')));
    });
  });

  group('Node.js axios body types', () {
    test('urlencoded uses URLSearchParams and skips file rows', () {
      final out = CodeGenService.generate(urlencoded, CodeGenTarget.nodeAxios);
      expect(out, contains("data: new URLSearchParams({ 'a': '1' })"));
      expect(out, isNot(contains('upload')));
    });

    test('multipart appends text fields and comments file streams', () {
      final out = CodeGenService.generate(multipart, CodeGenTarget.nodeAxios);
      expect(out, contains("const FormData = require('form-data');"));
      expect(out, contains("form.append('field', 'v');"));
      expect(
        out,
        contains("// form.append('pic', fs.createReadStream('/tmp/pic.png'));"),
      );
      expect(out, contains('data: form,'));
      expect(out, contains('...form.getHeaders()'));
      expect(out, isNot(contains('zzz-skipped')));
    });

    test('binary emits a read-the-file comment and no data option', () {
      final out = CodeGenService.generate(binary, CodeGenTarget.nodeAxios);
      expect(out, contains('// Read the file at /tmp/data.bin'));
      expect(out, contains('fs.readFileSync'));
      expect(out, isNot(contains('data: form')));
    });
  });

  group('Python requests body types', () {
    test('multipart builds a files dict: open(rb) for files, (None, value) '
        'for text fields', () {
      final out = CodeGenService.generate(
        multipart,
        CodeGenTarget.pythonRequests,
      );
      expect(out, contains("'pic': open('/tmp/pic.png', 'rb'),"));
      expect(out, contains("'field': (None, 'v'),"));
      expect(out, contains('files=files'));
      expect(out, isNot(contains('zzz-skipped')));
    });
  });

  group('Go net/http body types', () {
    test('multipart emits a builder comment and a nil request body', () {
      final out = CodeGenService.generate(multipart, CodeGenTarget.goNetHttp);
      expect(
        out,
        contains(
          '// Build a multipart/form-data body with mime/multipart.Writer '
          '(omitted)\n\t// and set Content-Type from '
          'writer.FormDataContentType().',
        ),
      );
      expect(out, contains('http.NewRequest(method, url, nil)'));
    });

    test('binary emits an open-the-file comment and a nil request body', () {
      final out = CodeGenService.generate(binary, CodeGenTarget.goNetHttp);
      expect(
        out,
        contains(
          '// Open the file at /tmp/data.bin and pass it as the request body.',
        ),
      );
      expect(out, contains('http.NewRequest(method, url, nil)'));
    });
  });

  group('Java OkHttp body types', () {
    test('multipart builds a MultipartBody with text parts and commented '
        'file parts', () {
      final out = CodeGenService.generate(multipart, CodeGenTarget.javaOkHttp);
      expect(
        out,
        contains('new MultipartBody.Builder().setType(MultipartBody.FORM)'),
      );
      expect(out, contains('.addFormDataPart("field", "v")'));
      expect(out, contains('// .addFormDataPart("pic", "/tmp/pic.png"'));
      expect(out, contains('.method("POST", body)'));
      expect(out, isNot(contains('zzz-skipped')));
    });

    test(
      'binary comments the file read and passes a null-initialized body',
      () {
        final out = CodeGenService.generate(binary, CodeGenTarget.javaOkHttp);
        expect(
          out,
          contains(
            '// Read the file at /tmp/data.bin into a '
            'RequestBody',
          ),
        );
        expect(out, contains('RequestBody body = null;'));
        expect(out, contains('.method("POST", body)'));
      },
    );

    test('urlencoded FormBody skips file rows', () {
      final out = CodeGenService.generate(urlencoded, CodeGenTarget.javaOkHttp);
      expect(out, contains('.add("a", "1")'));
      expect(out, isNot(contains('.add("upload"')));
    });
  });

  group('empty raw body emits no data in any target', () {
    const emptyRaw = HttpRequestConfigEntity(id: 'e', url: 'https://api.dev/x');

    test('cURL', () {
      final out = CodeGenService.generate(emptyRaw, CodeGenTarget.curl);
      expect(out, isNot(contains('--data')));
    });

    test('JS fetch', () {
      final out = CodeGenService.generate(emptyRaw, CodeGenTarget.jsFetch);
      expect(out, isNot(contains('body:')));
    });

    test('Node axios', () {
      final out = CodeGenService.generate(emptyRaw, CodeGenTarget.nodeAxios);
      expect(out, isNot(contains('data:')));
    });

    test('Python requests', () {
      final out = CodeGenService.generate(
        emptyRaw,
        CodeGenTarget.pythonRequests,
      );
      expect(out, isNot(contains('data =')));
      expect(out, contains("requests.request('GET', url, headers=headers)"));
    });

    test('Java OkHttp', () {
      final out = CodeGenService.generate(emptyRaw, CodeGenTarget.javaOkHttp);
      expect(out, contains('.method("GET", null)'));
    });
  });

  test('the GraphQL envelope is valid JSON end to end', () {
    const config = HttpRequestConfigEntity(
      id: 'g',
      method: 'POST',
      url: 'https://api.dev/graphql',
      bodyType: BodyType.graphql,
      body: 'query { me }',
      graphqlVariables: '{"x": 1}',
    );
    final out = CodeGenService.generate(config, CodeGenTarget.curl);
    final dataMatch = RegExp(r"--data '(.+)'$", dotAll: true).firstMatch(out);
    expect(dataMatch, isNotNull);
    final decoded = jsonDecode(dataMatch!.group(1)!) as Map<String, dynamic>;
    expect(decoded['query'], 'query { me }');
    expect(decoded['variables'], {'x': 1});
  });

  group('Content-Type mirrors the wire (raw implied default, multipart)', () {
    const rawNoHeader = HttpRequestConfigEntity(
      id: 'r',
      method: 'POST',
      url: 'https://api.dev/items',
      headers: {'Accept': '*/*'},
      body: '{"k":1}',
    );

    test('curl: raw body with no Content-Type row gets application/json', () {
      final out = CodeGenService.generate(rawNoHeader, CodeGenTarget.curl);
      expect(out, contains("--header 'Content-Type: application/json'"));
    });

    test('curl: an EMPTY raw body adds no Content-Type (nothing is sent)', () {
      final out = CodeGenService.generate(
        rawNoHeader.copyWith(body: ''),
        CodeGenTarget.curl,
      );
      expect(out, isNot(contains('Content-Type')));
    });

    test('curl: a user-chosen raw Content-Type is kept verbatim', () {
      final out = CodeGenService.generate(
        rawNoHeader.copyWith(headers: {'Content-Type': 'text/xml'}),
        CodeGenTarget.curl,
      );
      expect(out, contains("--header 'Content-Type: text/xml'"));
      expect(out, isNot(contains('application/json')));
    });

    test('every target emits the implied application/json for raw', () {
      for (final target in CodeGenTarget.values) {
        final out = CodeGenService.generate(rawNoHeader, target);
        expect(
          out,
          contains('application/json'),
          reason: '${target.name} should carry the implied Content-Type',
        );
      }
    });

    test('curl: multipart carries a boundary-less multipart/form-data', () {
      // curl appends `; boundary=…` to an explicit multipart/form-data header
      // (verified against curl 8.7), and importers (Bruno/Postman) read the
      // body mode from it.
      final out = CodeGenService.generate(multipart, CodeGenTarget.curl);
      expect(out, contains("--header 'Content-Type: multipart/form-data'"));
      expect(out, isNot(contains('application/json')));
    });

    test('axios: multipart header row is overridden by form.getHeaders()', () {
      final out = CodeGenService.generate(multipart, CodeGenTarget.nodeAxios);
      expect(out, contains("'Content-Type': 'multipart/form-data'"));
      expect(out, contains('...form.getHeaders()'));
    });

    test('fetch/python/go: multipart omits the boundary-less header', () {
      // Their form encoders set Content-Type WITH the boundary; an explicit
      // boundary-less header would override it and break the upload.
      final fetch = CodeGenService.generate(multipart, CodeGenTarget.jsFetch);
      expect(fetch, isNot(contains("'Content-Type'")));
      final py = CodeGenService.generate(
        multipart,
        CodeGenTarget.pythonRequests,
      );
      expect(py, isNot(contains("'Content-Type'")));
      final go = CodeGenService.generate(multipart, CodeGenTarget.goNetHttp);
      expect(go, isNot(contains('req.Header.Add("Content-Type"')));
    });

    test('java: multipart still leaves Content-Type to MultipartBody', () {
      final out = CodeGenService.generate(multipart, CodeGenTarget.javaOkHttp);
      expect(out, isNot(contains('.addHeader("Content-Type"')));
    });
  });
}
