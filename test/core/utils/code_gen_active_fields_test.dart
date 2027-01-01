// Share the same active rows as the real serializer. All inputs are invented
// and every assertion inspects text or an in-memory body, without a transport.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/code_gen_service.dart';
import 'package:getman/features/tabs/data/request_serializer.dart';

const _config = HttpRequestConfigEntity(
  id: 'request',
  method: 'POST',
  headers: {},
  url: 'https://example.invalid/example',
  bodyType: BodyType.urlencoded,
  formFields: [
    MultipartFieldEntity(name: '{{empty}}', value: 'first-pair'),
    MultipartFieldEntity(name: '', value: 'no-key'),
    MultipartFieldEntity(name: '{{empty}}', value: 'second-pair'),
  ],
);

void main() {
  test('the serializer filters names before substitution', () async {
    final body = await RequestSerializer.buildBody(
      config: _config,
      headers: {},
      envVars: {'empty': ''},
    );
    expect(body, {
      '': ['first-pair', 'second-pair'],
    });
  });

  for (final target in CodeGenTarget.values) {
    group(target.label, () {
      String render(HttpRequestConfigEntity request) => CodeGenService.generate(
        request,
        target,
        resolve: (value) => value.replaceAll('{{empty}}', ''),
      );

      test('a resolved blank name is distinct from a blank editor row', () {
        final result = render(_config);
        expect(result, isNot(contains('no-key')));
        final pairs = switch (target) {
          CodeGenTarget.curl ||
          CodeGenTarget.goNetHttp => ['=first-pair&=second-pair'],
          CodeGenTarget.javaOkHttp => [
            '.add("", "first-pair")',
            '.add("", "second-pair")',
          ],
          CodeGenTarget.jsFetch || CodeGenTarget.nodeAxios => [
            "['', 'first-pair']",
            "['', 'second-pair']",
          ],
          CodeGenTarget.pythonRequests => [
            "('', 'first-pair')",
            "('', 'second-pair')",
          ],
        };
        expect(result, stringContainsInOrder(pairs));
      });

      test('unselected multipart files stay absent from the example', () {
        const visible = MultipartFieldEntity(name: 'label', value: 'ready');
        final example = _config.copyWith(
          bodyType: BodyType.multipart,
          formFields: const [visible],
        );
        final withPicker = example.copyWith(
          formFields: const [
            MultipartFieldEntity(name: 'waiting', isFile: true),
            visible,
            MultipartFieldEntity(name: 'pending', isFile: true, filePath: ''),
          ],
        );
        expect(render(withPicker), render(example));
      });

      test('a missing binary file behaves like an empty request body', () {
        for (final path in [null, '']) {
          final missing = _config.copyWith(
            bodyType: BodyType.binary,
            bodyFilePath: path,
          );
          expect(
            render(missing),
            render(_config.copyWith(bodyType: BodyType.none)),
          );
        }
      });
    });
  }

  test('unused bodies and dormant values do not trigger substitution', () {
    final resolved = <String>[];
    final example = _config.copyWith(
      body: 'unrelated',
      bodyType: BodyType.multipart,
      formFields: const [
        MultipartFieldEntity(name: '', value: 'blank-value'),
        MultipartFieldEntity(name: 'skip', isFile: true),
        MultipartFieldEntity(
          name: 'file',
          isFile: true,
          value: 'old-value',
          filePath: '/synthetic/skip.bin',
        ),
        MultipartFieldEntity(name: 'included', value: 'visible'),
      ],
    );
    CodeGenService.generate(
      example,
      CodeGenTarget.jsFetch,
      resolve: (value) {
        resolved.add(value);
        return value;
      },
    );
    expect(resolved, [_config.url, 'file', 'included', 'visible']);
  });
}
