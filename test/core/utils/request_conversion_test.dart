// Conversion workers preserve request identity and substitution semantics.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/code_gen_service.dart';
import 'package:getman/core/utils/request_conversion.dart';

void main() {
  test('ordinary snippets are available on the first frame', () {
    const config = HttpRequestConfigEntity(id: 'x', url: 'https://{{host}}');
    expect(
      generateRequestSnippet(config, CodeGenTarget.curl),
      contains('{{host}}'),
    );
  });

  test('small previews ignore large values they never use', () {
    const config = HttpRequestConfigEntity(
      id: 'x',
      url: 'https://example.invalid',
      method: 'POST',
      body: r'{{$url:tiny}}:{{$url:huge}}',
    );
    final result = generateRequestSnippet(
      config,
      CodeGenTarget.curl,
      variables: {'huge': 'x' * 65536, 'tiny': 'a b', r'$url:huge': 'exact'},
    );
    expect(result, isA<String>());
    expect(result, contains('a%20b:exact'));
  });

  test(
    'a short template with a large nested value defers its preview',
    () async {
      const config = HttpRequestConfigEntity(
        id: 'x',
        url: 'https://example.invalid',
        method: 'POST',
        body: r'{{$url:alias}}',
      );
      final large = 'abc + 猫/' * 10000;
      final variables = {'alias': '{{input}}', 'input': large};
      final result = generateRequestSnippet(
        config,
        CodeGenTarget.curl,
        variables: variables,
      );
      variables['input'] = 'later';
      expect(result is Future<String>, isTrue);
      expect((await result).contains(Uri.encodeComponent(large)), isTrue);
    },
  );

  test('repeated expansion counts toward the same preview budget', () async {
    final config = HttpRequestConfigEntity(
      id: 'x',
      url: 'https://example.invalid',
      method: 'POST',
      body: '{{part}}' * 32,
    );
    final value = 'a' * 2400;
    final result = generateRequestSnippet(
      config,
      CodeGenTarget.curl,
      variables: {'part': value},
    );
    expect(result is Future<String>, isTrue);
    expect((await result).contains(value * 32), isTrue);
  });

  test(
    'large import and export preserve Unicode, templates and payloads',
    () async {
      final body = 'ação 🚀' * 14000;
      final request = await importCurl(
        "curl 'https://{{host}}' -d '$body'",
        'id',
      );
      expect(request!.id, 'id');
      expect(request.body, body);
      final input = request.copyWith(responseBody: 'private response');
      final snippet = generateRequestSnippet(
        input,
        CodeGenTarget.jsFetch,
        variables: const {'host': 'server.test'},
      );
      expect(snippet, isA<Future<String>>());
      final value = await snippet;
      expect(value, contains('https://server.test'));
      expect(value, contains(body));
      expect(value, isNot(contains('private response')));
      expect(input.responseBody, 'private response');
    },
  );
}
