// The URL-encoded wire format, advisory fields, one-time prompts and
// text exports must agree when the draft also holds multipart attachments.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/apidoc/collection_to_api_doc.dart';
import 'package:getman/core/utils/unresolved_variable_collector.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/tabs/data/request_serializer.dart';
import 'package:getman/features/tabs/domain/logic/one_time_input.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';
import 'package:getman/features/tabs/domain/logic/request_files.dart';
import 'package:getman/features/tabs/domain/logic/request_validation.dart';

const _form = HttpRequestConfigEntity(
  id: 'example',
  method: 'POST',
  url: 'https://example.test/upload',
  bodyType: BodyType.urlencoded,
  formFields: [
    MultipartFieldEntity(name: 'tag', value: 'first'),
    MultipartFieldEntity(
      name: '{{upload}}',
      isFile: true,
      filePath: '/example/ignored.png',
    ),
    MultipartFieldEntity(name: 'tag', value: '{{other}}'),
  ],
);

void main() {
  final multipart = _form.withBodyType(BodyType.multipart);

  test('fields checked and sent use the same order and repetitions', () async {
    final wire = await RequestSerializer.buildBody(
      config: _form,
      headers: {},
      envVars: const {'other': 'second'},
    );
    expect(wire, {
      'tag': ['first', 'second'],
    });
    final fields = checkRequestFields((
      request: _form,
      variables: const <String, String>{},
      inheritedHeaders: 0,
    ));
    expect(fields[CheckField.form]!.rows, {2});
    expect(fields[CheckField.form]!.variables, {'other'});
  });

  test('a hidden attachment never causes an unresolved variable chip', () {
    List<String> unresolved(HttpRequestConfigEntity request) =>
        UnresolvedVariableCollector.collect(
          config: request,
          variables: const {},
        );
    expect(unresolved(_form), ['other']);
    expect(unresolved(multipart), ['upload', 'other']);
    // Rename and whole-document review must still see the full template.
    expect(requestStrings(_form), contains('{{upload}}'));
    expect(multipart.formFields, _form.formFields);
  });

  test(
    'a hidden attachment never interrupts a send to ask for input',
    () async {
      final asks = <String>[];
      Future<void> collect(HttpRequestConfigEntity config) async {
        await collectInputs(config, const {'upload': r'{{$prompt:field}}'}, (
          name,
          host,
        ) async {
          asks.add(name);
          return 'local';
        }, null);
      }

      await collect(_form);
      expect(asks, isEmpty);
      await collect(multipart);
      expect(asks, ['field']);
    },
  );

  test('HTTP file export includes just the visible Form values', () {
    final text = writeHttp([(name: 'Form', config: _form)]);
    expect(text, endsWith('tag=first&tag=%7B%7Bother%7D%7D'));
    expect(text, isNot(contains('upload%7D')));
  });

  test('the API document lists the file only in Multipart', () {
    Iterable<String> keys(HttpRequestConfigEntity config) {
      final doc = CollectionToApiDoc.build(
        CollectionNodeEntity(
          id: 'root',
          name: 'Root',
          children: [
            CollectionNodeEntity(
              id: 'form',
              name: 'Form',
              isFolder: false,
              config: config,
            ),
          ],
        ),
      );
      return doc.operations.single.requestBody!.schema!.properties.keys;
    }

    expect(keys(_form), ['tag']);
    expect(keys(multipart), ['tag', '{{upload}}']);
  });
}
