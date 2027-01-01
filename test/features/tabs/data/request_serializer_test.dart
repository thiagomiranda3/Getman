import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/exceptions.dart';
import 'package:getman/features/tabs/data/request_serializer.dart';

void main() {
  group('RequestSerializer.injectAuth', () {
    late Map<String, String> headers;
    late Map<String, List<String>> query;

    setUp(() {
      headers = {};
      query = {};
    });

    void inject(AuthConfig auth, {Map<String, String> env = const {}}) {
      RequestSerializer.injectAuth(
        auth: auth,
        headers: headers,
        query: query,
        envVars: env,
      );
    }

    test('none / inherit are no-ops', () {
      inject(AuthConfig.none);
      inject(const AuthConfig(type: AuthType.inherit));
      expect(headers, isEmpty);
      expect(query, isEmpty);
    });

    test('bearer adds an Authorization header', () {
      inject(const AuthConfig(type: AuthType.bearer, token: 'abc123'));
      expect(headers['Authorization'], 'Bearer abc123');
    });

    test('bearer resolves env vars in the token', () {
      inject(
        const AuthConfig(type: AuthType.bearer, token: '{{tok}}'),
        env: {'tok': 'secret'},
      );
      expect(headers['Authorization'], 'Bearer secret');
    });

    test('bearer with empty token is a no-op', () {
      inject(const AuthConfig(type: AuthType.bearer));
      expect(headers, isEmpty);
    });

    test('basic encodes username:password as base64', () {
      inject(
        const AuthConfig(
          type: AuthType.basic,
          username: 'aladdin',
          password: 'opensesame',
        ),
      );
      final expected = base64.encode(utf8.encode('aladdin:opensesame'));
      expect(headers['Authorization'], 'Basic $expected');
    });

    test('basic resolves env vars in credentials', () {
      inject(
        const AuthConfig(
          type: AuthType.basic,
          username: '{{u}}',
          password: '{{p}}',
        ),
        env: {'u': 'admin', 'p': 'pw'},
      );
      final expected = base64.encode(utf8.encode('admin:pw'));
      expect(headers['Authorization'], 'Basic $expected');
    });

    test('apikey in header adds the named header', () {
      inject(
        const AuthConfig(
          type: AuthType.apiKey,
          apiKeyName: 'X-Api-Key',
          apiKeyValue: 'v',
        ),
      );
      expect(headers['X-Api-Key'], 'v');
      expect(query, isEmpty);
    });

    test('apikey in query adds to the query map', () {
      inject(
        const AuthConfig(
          type: AuthType.apiKey,
          apiKeyName: 'api_key',
          apiKeyValue: 'v',
          apiKeyLocation: ApiKeyLocation.query,
        ),
      );
      expect(query['api_key'], ['v']);
      expect(headers, isEmpty);
    });

    test('apikey in query skips when a same-name param already exists', () {
      // Query mirror of the header skip-if-set: the hand-written param wins,
      // instead of shipping `?api_key=OVERRIDE&api_key=v`.
      query['api_key'] = ['OVERRIDE'];
      inject(
        const AuthConfig(
          type: AuthType.apiKey,
          apiKeyName: 'api_key',
          apiKeyValue: 'v',
          apiKeyLocation: ApiKeyLocation.query,
        ),
      );
      expect(query, {
        'api_key': ['OVERRIDE'],
      });
      expect(headers, isEmpty);
    });

    test('apikey with empty name is a no-op', () {
      inject(const AuthConfig(type: AuthType.apiKey, apiKeyValue: 'v'));
      expect(headers, isEmpty);
      expect(query, isEmpty);
    });

    test(
      'does not clobber an explicit Authorization header (case-insensitive)',
      () {
        headers['authorization'] = 'Bearer manual';
        inject(const AuthConfig(type: AuthType.bearer, token: 'auto'));
        expect(headers['authorization'], 'Bearer manual');
        expect(headers.containsKey('Authorization'), isFalse);
      },
    );

    test('does not clobber an explicit api-key header (case-insensitive)', () {
      headers['x-api-key'] = 'manual';
      inject(
        const AuthConfig(
          type: AuthType.apiKey,
          apiKeyName: 'X-Api-Key',
          apiKeyValue: 'auto',
        ),
      );
      expect(headers['x-api-key'], 'manual');
      expect(headers.containsKey('X-Api-Key'), isFalse);
    });
  });

  group('RequestSerializer.buildBody', () {
    late Map<String, String> headers;

    setUp(() {
      headers = {'Content-Type': 'application/json'};
    });

    // buildBody is async (file reads happen off the UI isolate).
    Future<dynamic> build(
      HttpRequestConfigEntity config, {
      Map<String, String> env = const {},
    }) {
      return RequestSerializer.buildBody(
        config: config,
        headers: headers,
        envVars: env,
      );
    }

    HttpRequestConfigEntity cfg({
      required BodyType bodyType,
      String body = '',
      List<MultipartFieldEntity> formFields = const [],
      String? bodyFilePath,
    }) => HttpRequestConfigEntity(
      id: 'c',
      bodyType: bodyType,
      body: body,
      formFields: formFields,
      bodyFilePath: bodyFilePath,
    );

    test('none returns null', () async {
      expect(await build(cfg(bodyType: BodyType.none)), isNull);
    });

    test('raw resolves env vars and is returned verbatim', () async {
      final data = await build(
        cfg(bodyType: BodyType.raw, body: '{"k":"{{v}}"}'),
        env: {'v': 'x'},
      );
      expect(data, '{"k":"x"}');
      // raw leaves the Content-Type the user set.
      expect(headers['Content-Type'], 'application/json');
    });

    test('raw with empty body returns null', () async {
      expect(await build(cfg(bodyType: BodyType.raw)), isNull);
    });

    test('urlencoded builds a map and forces the content type', () async {
      final data = await build(
        cfg(
          bodyType: BodyType.urlencoded,
          formFields: const [
            MultipartFieldEntity(name: 'a', value: '1'),
            MultipartFieldEntity(name: 'b', value: '{{x}}'),
            MultipartFieldEntity(name: '', value: 'skip'),
          ],
        ),
        env: {'x': '2'},
      );
      // Values ride as single-element lists so ListFormat.multi round-trips
      // them and duplicate keys survive (see the next test).
      expect(data, {
        'a': ['1'],
        'b': ['2'],
      });
      expect(headers['Content-Type'], 'application/x-www-form-urlencoded');
    });

    test('urlencoded keeps duplicate field names as repeated pairs', () async {
      final data = await build(
        cfg(
          bodyType: BodyType.urlencoded,
          formFields: const [
            MultipartFieldEntity(name: 'tag', value: 'a'),
            MultipartFieldEntity(name: 'tag', value: 'b'),
          ],
        ),
      );
      expect(data, {
        'tag': ['a', 'b'],
      });
      // Proves both values reach the wire under the default ListFormat.multi
      // (which is also what NetworkService's Dio is configured with).
      expect(
        Transformer.urlEncodeMap(data as Map<String, dynamic>),
        'tag=a&tag=b',
      );
    });

    test(
      'multipart builds FormData with text fields and strips content type',
      () async {
        final data = await build(
          cfg(
            bodyType: BodyType.multipart,
            formFields: const [MultipartFieldEntity(name: 'field', value: 'v')],
          ),
        ) as FormData;
        expect(data.fields, hasLength(1));
        expect(data.fields.first.key, 'field');
        expect(data.fields.first.value, 'v');
        // Content-Type removed so Dio sets multipart/form-data + boundary.
        expect(headers.containsKey('Content-Type'), isFalse);
      },
    );

    if (kIsWeb) {
      // A desktop path in an imported request cannot be read in a browser.
      for (final type in [BodyType.multipart, BodyType.binary]) {
        test('$type rejects an unavailable local file on the web', () async {
          const path = '/fixtures/getman_test_upload.txt';
          final request = type == BodyType.binary
              ? cfg(bodyType: type, bodyFilePath: path)
              : cfg(
                  bodyType: type,
                  formFields: const [
                    MultipartFieldEntity(
                      name: 'doc',
                      isFile: true,
                      filePath: path,
                    ),
                  ],
                );
          await expectLater(
            build(request),
            throwsA(
              isA<FileBodyException>()
                  .having((e) => e.path, 'path', path)
                  .having((e) => e.cause, 'cause', isA<UnsupportedError>()),
            ),
          );
        });
      }
    } else {
      File upload(String name) {
        // Never overwrite or remove another test run's upload.
        final dir = Directory.systemTemp.createTempSync('getman_upload_');
        addTearDown(() => dir.deleteSync(recursive: true));
        return File.fromUri(dir.uri.resolve(name));
      }

      test('multipart reads a file row into FormData.files', () async {
        final file = upload('getman_test_upload.txt')
          ..writeAsStringSync('hello');

        final data = await build(
          cfg(
            bodyType: BodyType.multipart,
            formFields: [
              MultipartFieldEntity(
                name: 'doc',
                isFile: true,
                filePath: file.path,
              ),
            ],
          ),
        ) as FormData;

        expect(data.files, hasLength(1));
        expect(data.files.first.key, 'doc');
        expect(
          await data.files.first.value
              .finalize()
              .expand((chunk) => chunk)
              .toList(),
          utf8.encode('hello'),
        );
        expect(data.files.first.value.filename, 'getman_test_upload.txt');
      });

      test(
        'multipart applies an explicit file row content type (L2)',
        () async {
          // The explicit type overrides the .bin extension's octet-stream.
          final file = upload('getman_test_typed.bin')
            ..writeAsBytesSync([1, 2, 3]);

          final data = await build(
            cfg(
              bodyType: BodyType.multipart,
              formFields: [
                MultipartFieldEntity(
                  name: 'img',
                  isFile: true,
                  filePath: file.path,
                  contentType: 'image/png',
                ),
              ],
            ),
          ) as FormData;

          expect(data.files.first.value.contentType?.mimeType, 'image/png');
        },
      );

      test(
        'binary reads file bytes and sets octet-stream over the JSON default',
        () async {
          final file = upload('getman_test_binary.bin')
            ..writeAsBytesSync([1, 2, 3]);

          final data = await build(
            cfg(bodyType: BodyType.binary, bodyFilePath: file.path),
          );
          expect(data, [1, 2, 3]);
          expect(headers['Content-Type'], 'application/octet-stream');
        },
      );

      test('binary keeps a user-chosen content type', () async {
        headers['Content-Type'] = 'image/png';
        final file = upload('getman_test_img.bin')..writeAsBytesSync([9]);

        await build(cfg(bodyType: BodyType.binary, bodyFilePath: file.path));
        expect(headers['Content-Type'], 'image/png');
      });
    }

    test('binary with no file path returns null', () async {
      expect(await build(cfg(bodyType: BodyType.binary)), isNull);
    });

    // Regression: the binary path-guard must fire BEFORE
    // BodyTypeUtils.applyContentType so a no-file binary request leaves
    // Content-Type completely unset.
    test('binary with null file path leaves Content-Type unset', () async {
      headers.clear(); // start with no content-type
      final result = await build(cfg(bodyType: BodyType.binary));
      expect(result, isNull);
      expect(
        headers.keys.any((k) => k.toLowerCase() == 'content-type'),
        isFalse,
      );
    });

    test('binary with empty file path leaves Content-Type unset', () async {
      headers.clear();
      final result = await build(
        cfg(bodyType: BodyType.binary, bodyFilePath: ''),
      );
      expect(result, isNull);
      expect(
        headers.keys.any((k) => k.toLowerCase() == 'content-type'),
        isFalse,
      );
    });
  });

  group('RequestSerializer.buildBody graphql', () {
    test('builds the {query, variables} envelope as a pre-encoded JSON string '
        'and forces application/json', () async {
      const config = HttpRequestConfigEntity(
        id: 'g1',
        bodyType: BodyType.graphql,
        body: 'query { me { id } }',
        graphqlVariables: '{"limit": 5}',
        headers: {},
      );
      final headers = <String, String>{};
      final data = await RequestSerializer.buildBody(
        config: config,
        headers: headers,
        envVars: const {},
      );
      // A String, not a Map: Dio passes a String through verbatim regardless
      // of content-type, while a Map gets form-urlencoded under any non-JSON
      // Content-Type the user set (application/graphql, text/plain).
      expect(data, isA<String>());
      expect(jsonDecode(data as String), {
        'query': 'query { me { id } }',
        'variables': {'limit': 5},
      });
      expect(headers['Content-Type'], 'application/json');
    });

    test('keeps a user-chosen non-JSON content type and still ships the '
        'JSON envelope string', () async {
      const config = HttpRequestConfigEntity(
        id: 'g5',
        bodyType: BodyType.graphql,
        body: 'query { x }',
        headers: {},
      );
      final headers = <String, String>{'Content-Type': 'application/graphql'};
      final data = await RequestSerializer.buildBody(
        config: config,
        headers: headers,
        envVars: const {},
      );
      expect(headers['Content-Type'], 'application/graphql');
      expect(jsonDecode(data as String), {
        'query': 'query { x }',
        'variables': <String, dynamic>{},
      });
    });

    test('blank variables become an empty object', () async {
      const config = HttpRequestConfigEntity(
        id: 'g2',
        bodyType: BodyType.graphql,
        body: 'query { x }',
        graphqlVariables: '  ',
        headers: {},
      );
      final data = await RequestSerializer.buildBody(
        config: config,
        headers: <String, String>{},
        envVars: const {},
      );
      expect(jsonDecode(data as String), {
        'query': 'query { x }',
        'variables': <String, dynamic>{},
      });
    });

    test('invalid variables JSON throws GraphqlVariablesException', () async {
      const config = HttpRequestConfigEntity(
        id: 'g3',
        bodyType: BodyType.graphql,
        body: 'query { x }',
        graphqlVariables: '{not json',
        headers: {},
      );
      await expectLater(
        () => RequestSerializer.buildBody(
          config: config,
          headers: <String, String>{},
          envVars: const {},
        ),
        throwsA(isA<GraphqlVariablesException>()),
      );
    });

    test('resolves {{vars}} in query and variables', () async {
      const config = HttpRequestConfigEntity(
        id: 'g4',
        bodyType: BodyType.graphql,
        body: 'query { u(id: "{{id}}") }',
        graphqlVariables: '{"n": "{{name}}"}',
        headers: {},
      );
      final data = await RequestSerializer.buildBody(
        config: config,
        headers: <String, String>{},
        envVars: const {'id': '42', 'name': 'ada'},
      );
      expect(jsonDecode(data as String), {
        'query': 'query { u(id: "42") }',
        'variables': {'n': 'ada'},
      });
    });
  });

  group(
    'RequestSerializer.buildBody raw Content-Type (Dio implied default)',
    () {
      test(
        'raw with no Content-Type gets application/json explicitly',
        () async {
          final headers = <String, String>{'Accept': '*/*'};
          await RequestSerializer.buildBody(
            config: const HttpRequestConfigEntity(id: 'c', body: '{"k":1}'),
            headers: headers,
            envVars: const {},
          );
          expect(headers['Content-Type'], 'application/json');
        },
      );

      test(
        'an EMPTY raw body leaves headers untouched (nothing is sent)',
        () async {
          final headers = <String, String>{'Accept': '*/*'};
          await RequestSerializer.buildBody(
            config: const HttpRequestConfigEntity(id: 'c'),
            headers: headers,
            envVars: const {},
          );
          expect(headers, {'Accept': '*/*'});
        },
      );

      test('raw keeps a user-chosen Content-Type', () async {
        final headers = <String, String>{'content-type': 'text/xml'};
        await RequestSerializer.buildBody(
          config: const HttpRequestConfigEntity(id: 'c', body: '<a/>'),
          headers: headers,
          envVars: const {},
        );
        expect(headers, {'content-type': 'text/xml'});
      });
    },
  );
}
