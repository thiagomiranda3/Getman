// Import, compare, apply, persist and recheck a synthetic OpenAPI collection.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/storage/backup_codec.dart';
import 'package:getman/core/utils/openapi/collection_builder.dart';
import 'package:getman/core/utils/openapi/operation_sync.dart';
import 'package:getman/core/utils/openapi/public_spec.dart';
import 'package:getman/core/utils/openapi/response_contract.dart';
import 'package:getman/core/utils/openapi/spec_loader.dart';
import 'package:getman/core/utils/openapi/spec_normalizer.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';

const _spec = '''
openapi: 3.0.3
info: {title: Store, version: 1}
paths:
  /pets:
    get:
      operationId: pets
      parameters:
        - name: q
          in: query
          schema: {type: string}
      responses:
        '200':
          content:
            application/json:
              schema:
                type: object
                required: [id]
                properties:
                  id: {type: integer}
''';

void main() {
  test('credential examples stay out of requests and operation hashes', () {
    final spec = _spec.replaceFirst(
      'name: q',
      'name: access_token\n          example: hiddenValue',
    );
    final start = buildImport(normalizeSpec(loadSpec(spec)));
    final request = start.root.children.single.children.single.config!;
    expect(request.url, isNot(contains('hiddenValue')));
    expect(start.baselines.values.single, isNot(contains('hiddenValue')));
  });

  test(
    'sync by operation ID preserves local edits, identities and is repeatable',
    () {
      final start = buildImport(normalizeSpec(loadSpec(_spec)));
      final links = BackupCodec.decodeLibrary(
        BackupCodec.encodeLibrary(
          CollectionLibrary(operations: start.baselines),
        ),
      ).operations;
      final folder = start.root.children.single;
      final leaf = folder.children.single;
      final mine = leaf.copyWith(name: 'Mine', description: 'edited');
      final root = start.root.copyWith(
        children: [
          folder.copyWith(children: [mine]),
        ],
      );
      expect(
        planOperationSync((root: root, baselines: links, spec: _spec)),
        isEmpty,
      );
      final spec = _spec
          .replaceFirst('/pets', '/cats')
          .replaceFirst('name: q', 'name: search')
          .replaceFirst(
            'operationId: pets',
            'operationId: pets\n      summary: Upstream',
          );
      final plan = planOperationSync((
        root: root,
        baselines: links,
        spec: spec,
      ));
      expect(plan.single.kept, contains('name'));
      expect(plan.single.fields, contains('parameters'));
      final patch = applyOperationSync(root, plan);
      final next = patch.root.children.single.children.single;
      expect(next.name, 'Mine');
      expect(next.description, 'edited');
      expect(next.id, leaf.id);
      expect(next.config!.id, leaf.config!.id);
      expect(next.config!.url, contains('/cats'));
      expect(
        planOperationSync((
          root: patch.root,
          baselines: patch.updated,
          spec: spec,
        )),
        isEmpty,
      );
    },
  );
  test('removal detaches locally, addition remains opt-in', () {
    final start = buildImport(normalizeSpec(loadSpec(_spec)));
    final plan = planOperationSync((
      root: start.root,
      baselines: start.baselines,
      spec: _spec.replaceAll('pets', 'cats'),
    ));
    expect(plan.map((e) => e.kind), containsAll([Drift.removed, Drift.added]));
    final patch = applyOperationSync(
      start.root,
      plan.where((e) => e.kind == Drift.removed),
    );
    expect(patch.detached.single, start.baselines.keys.single);
    expect(patch.root, start.root);
  });
  test(
    'check JSON by media and status and never pass an unsupported schema',
    () {
      ContractReport check(String spec, String body, {int status = 200}) =>
          checkContract((
            baseline: buildImport(normalizeSpec(loadSpec(spec)))
                .baselines
                .values
                .single,
            media: 'application/json; charset=utf-8',
            status: status,
            body: body,
          ));
      expect(check(_spec, '{"id":4}').issues, isEmpty);
      expect(
        check(_spec, '{"id":"abc"}').issues.single,
        contains(r'$.id · integer ≠ string'),
      );
      expect(check(_spec, '{}').issues.single, contains('required'));
      expect(
        check(
          _spec.replaceFirst('type: integer', 'type: integer, minimum: 3'),
          '{"id":4}',
        ).unchecked,
        isNotEmpty,
      );
      expect(check(_spec, '{}', status: 404).unchecked, isNotEmpty);
    },
  );
  test('README URL accepts public HTTPS only', () {
    expect(isPublicSpecUrl('https://example.com/api.yaml'), isTrue);
    for (final host in [
      'user:pass@x.com',
      'localhost',
      '10.0.0.1',
      '127.1',
      '0x7f000001',
      'foo.local',
      '[::1]',
      'foo.com?token=x',
    ]) {
      expect(isPublicSpecUrl('https://$host'), isFalse, reason: host);
    }
    expect(isPublicSpecUrl('http://example.com'), isFalse);
  });
}
