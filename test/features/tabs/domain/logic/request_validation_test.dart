// Preflight checks use the serializer's active fields, never exposing resolved
// values or positions in an expanded document as source locations.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/tabs/domain/logic/request_validation.dart';

const _base = HttpRequestConfigEntity(id: 'id', url: 'example.test');

RequestWarnings _check(
  HttpRequestConfigEntity config, {
  Map<String, String> variables = const {},
  int inheritedHeaders = 0,
}) => checkRequestFields((
  request: config,
  variables: variables,
  inheritedHeaders: inheritedHeaders,
));

void main() {
  test('compact issue counts stay complete when UI details are bounded', () {
    final names = {for (var i = 0; i < 24; i++) 'v$i'};
    final request = _base.copyWith(
      headers: {
        for (final name in names) 'X-$name': '{{$name}}',
        'x-v1': 'duplicate',
      },
      body: '{"a":"{{v1}}",}',
    );
    final fields = _check(request);
    final compact = checkRequest((request: request, variables: {}));
    expect(fields[CheckField.headers]!.variables, hasLength(12));
    expect(fields[CheckField.headers]!.rows, hasLength(12));
    expect(fields[CheckField.body]!.issues, {
      CheckReason.variable,
      CheckReason.json,
    });
    expect(compact[CheckIssue.variable], names);
    expect(compact[CheckIssue.header], {'x-v1'});
    expect(compact[CheckIssue.json], hasLength(1));
    expect(compact, hasLength(3));
  });

  test('query, URL, authentication and body point to distinct editors', () {
    final report = _check(
      _base.copyWith(
        url: r'{{base}}/p?x={{$url:param}}&{{key}}=2#{{fragment}}',
        auth: const {'type': 'bearer', 'token': '{{credential}}'},
        body: '{"amount":{{amount}}}',
      ),
    );
    expect(report.keys, {
      CheckField.url,
      CheckField.params,
      CheckField.auth,
      CheckField.body,
    });
    expect(report[CheckField.url]!.issues, {CheckReason.variable});
    expect(report[CheckField.url]!.variables, {'base'});
    expect(report[CheckField.params]!.variables, {'param', 'key'});
    expect(report[CheckField.auth]!.variables, {'credential'});
    expect(report[CheckField.body]!.variables, {'amount'});
    expect(report[CheckField.body]!.issues, {CheckReason.variable});
  });

  test('parked params, disabled headers and inactive bodies stay quiet', () {
    final config = _base.copyWith(
      url: r'example.test?a={{$randomInt}}&b={{$prompt:code}}',
      disabledParams: const [
        ParkedParamEntity(key: 'd', value: '{{off}}', rowIndex: 0),
      ],
      headers: const {'X': '{{header}}'},
      disabledHeaderKeys: {'X'},
      bodyType: BodyType.none,
      body: '{{body}}',
      graphqlVariables: '{{graph}}',
      formFields: const [MultipartFieldEntity(name: '{{form}}')],
    );
    expect(_check(config), isEmpty);
  });

  test('invalid URL, unsupported scheme and invalid ports are explicit', () {
    for (final url in [
      '',
      'ftp://host',
      'https://bad name',
      'localhost:99999',
    ]) {
      final report = _check(_base.copyWith(url: url));
      expect(report[CheckField.url]!.issues, {CheckReason.url}, reason: url);
    }
    expect(_check(_base.copyWith(url: 'localhost:3000')), isEmpty);
  });

  test('literal header templates warn even if the key is defined', () {
    final config = _base.copyWith(
      headers: const {
        'X-Inherited': '{{missing}}',
        'X-Disabled': '{{off}}',
        '{{header}}': 'value',
        'bad:name': 'value',
        'X': '{{credential}}',
        'x': 'second',
      },
      disabledHeaderKeys: {'X-Disabled'},
    );
    final report = _check(
      config,
      inheritedHeaders: 1,
      variables: const {'header': 'X', 'credential': 'hidden\r\nvalue'},
    );
    final inherited = report[CheckField.inheritedHeaders]!;
    expect(inherited.variables, {'missing'});
    expect(inherited.rows, isEmpty);
    final item = report[CheckField.headers]!;
    expect(item.issues, {
      CheckReason.literalHeader,
      CheckReason.header,
      CheckReason.headerValue,
      CheckReason.duplicateHeader,
    });
    expect(item.rows, {2, 3, 4, 5});
    expect(item.variables, isEmpty);
  });

  test('unresolved values reached through aliases never leak their text', () {
    final result = _check(
      _base.copyWith(body: '{"key":"{{alias}}","other":"{{open}}"}'),
      variables: const {'alias': 'confidential {{hidden-secret}}'},
    );
    final body = result[CheckField.body]!;
    expect(body.issues, {CheckReason.variable});
    expect(body.variables, {'open'});
    final nested = _check(
      _base.copyWith(url: 'https://example.test/{{a}}'),
      variables: const {'a': '{{b}}', 'b': '{{a}}'},
    );
    expect(nested[CheckField.url]!.issues, {CheckReason.variable});
  });

  test('JSON coordinates belong to the source template only', () {
    final source = _check(
      _base.copyWith(
        headers: const {'Content-Type': 'application/problem+json'},
        body: '{"amount":{{amount}},\n"price": }',
      ),
      variables: const {'amount': '1234567890123456789'},
    )[CheckField.body]!;
    expect(source.position, (line: 2, column: 10));
    expect(source.issues, {CheckReason.json});
    final expanded = _check(
      _base.copyWith(body: '{"name":{{badValue}}}'),
      variables: const {'badValue': 'private text'},
    )[CheckField.body]!;
    expect(expanded.position, isNull);
    expect(expanded.issues, {CheckReason.jsonValue});
    expect(
      _check(
        _base.copyWith(
          headers: const {'Content-Type': 'application/x-ndjson'},
          body: '{}\n{}',
        ),
      ),
      isEmpty,
    );
  });

  test('GraphQL query and variable object checks are independent', () {
    final graphql = _base.withBodyType(BodyType.graphql);
    final report = _check(graphql.copyWith(graphqlVariables: '[1]'));
    expect(report[CheckField.query]!.issues, {CheckReason.emptyQuery});
    expect(report[CheckField.variables]!.issues, {CheckReason.object});
    final malformed = _check(
      graphql.copyWith(body: 'query {{name}}', graphqlVariables: '{'),
    );
    expect(malformed[CheckField.query]!.variables, {'name'});
    expect(malformed[CheckField.variables]!.issues, {CheckReason.json});
    expect(
      _check(
        graphql.copyWith(body: 'query { version }', graphqlVariables: '{}'),
      ),
      isEmpty,
    );
  });

  test('file paths are never displayed; form warnings identify their rows', () {
    final binary = _check(_base.withBodyType(BodyType.binary));
    expect(binary[CheckField.body]!.issues, {CheckReason.file});
    final multipart = _check(
      _base.copyWith(
        bodyType: BodyType.multipart,
        formFields: const [
          MultipartFieldEntity(name: 'file', isFile: true, filePath: '/path'),
          MultipartFieldEntity(name: 'another', isFile: true),
          MultipartFieldEntity(name: '{{field}}', value: '{{value}}'),
        ],
      ),
    );
    expect(multipart[CheckField.headers]!.issues, {CheckReason.contentType});
    expect(multipart[CheckField.form]!.issues, {
      CheckReason.file,
      CheckReason.variable,
    });
    expect(multipart[CheckField.form]!.variables, {'field', 'value'});
    expect(multipart[CheckField.form]!.rows, {2, 3});
  });
}
