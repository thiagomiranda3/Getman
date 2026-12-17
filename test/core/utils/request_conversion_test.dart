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
