// Attaching operates on local library metadata for saved or cloned requests.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/utils/openapi/operation_sync.dart';
import 'package:getman/core/utils/openapi/response_contract.dart';
import 'package:getman/core/utils/openapi/spec_loader.dart';
import 'package:getman/core/utils/openapi/spec_normalizer.dart';
import 'package:getman/core/utils/workspace/workspace_collection_serializer.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';

const _spec = '''
openapi: 3.1.0
paths:
  /pets/{id}:
    parameters:
      - {in: path, name: id}
    get:
      operationId: find
      summary: Upstream
      responses:
        '200':
          content:
            application/json:
              schema: {type: object, required: [id]}
''';
const _problems = r'''
openapi: 3.1.0
paths:
  /cats/{id}:
    get:
      operationId: find
      responses:
        '200':
          content:
            application/json:
              schema: {$ref: '#/components/schemas/Pet'}
  /dogs:
    post:
      operationId: find
      parameters: [{$ref: 'https://offline.example/a.yaml#/Token'}]
components:
  schemas:
    Pet:
      properties:
        id: {$ref: '#/components/schemas/Missing'}
''';
const _config = HttpRequestConfigEntity(
  id: 'config',
  url: 'https://api.example/v1/pets/42?draft=1',
  body: 'local body',
  scripts: RequestScripts(preRequest: 'local()'),
);
CollectionNodeEntity _leaf(String id) => CollectionNodeEntity(
  id: id,
  name: 'Local',
  isFolder: false,
  config: _config,
  examples: [
    SavedExampleEntity(
      id: 'ex',
      name: 'snapshot',
      capturedAt: DateTime.utc(2026),
      config: _config,
    ),
  ],
);
CollectionNodeEntity _root(List<CollectionNodeEntity> leaves) =>
    CollectionNodeEntity(id: 'root', name: 'Pets', children: leaves);

AttachmentPlan _plan(
  CollectionNodeEntity root, {
  String spec = _spec,
  String base = 'https://api.example/v1/',
  Map<String, String> links = const {},
}) => planAttachments((
  input: (root: root, spec: spec, baselines: links),
  baseUrl: base,
));

void main() {
  test(
    'diagnostics identify both paths, missing and external refs offline',
    () {
      final diagnostics = diagnoseSpec(loadSpec(_problems));
      SpecDiagnostic item(SpecProblem p) =>
          diagnostics.singleWhere((v) => v.problem == p);
      expect(
        item(SpecProblem.duplicateId).location,
        'GET /cats/{id} · POST /dogs',
      );
      expect(item(SpecProblem.missingPointer).location, 'GET /cats/{id}');
      expect(item(SpecProblem.missingPointer).detail, endsWith('/Missing'));
      expect(item(SpecProblem.externalPointer).location, 'POST /dogs');
      expect(item(SpecProblem.missingParam).detail, 'id');
      final root = _root([_leaf('a')]);
      expect(
        reviewOperationSync((root: root, baselines: const {}, spec: _problems))
            .diagnostics,
        diagnostics,
      );
      expect(_plan(root, spec: _problems).diagnostics, diagnostics);
    },
  );
  test('references on path items are reported without opening other files', () {
    final report = diagnoseSpec(
      loadSpec(r'''
openapi: 3.1.0
paths:
  /a: {$ref: './other.yaml'}
  /b: {$ref: '#/components/pathItems/unknown'}
'''),
    );
    expect(report.map((item) => item.problem), [
      SpecProblem.externalPointer,
      SpecProblem.missingPointer,
    ]);
  });
  for (final clone in [true, false]) {
    test('attach and later sync preserve local content (Git: $clone)', () {
      final saved = _leaf('saved');
      final file = WorkspaceCollectionSerializer.requestToJson(saved);
      final leaf = clone
          ? WorkspaceCollectionSerializer.requestFromJson(file)
          : saved;
      final root = _root([leaf]);
      final links = <String, String>{};
      final preview = _plan(root, links: links);
      expect(preview.diagnostics, isEmpty);
      expect(preview.unique, {leaf.id});
      expect(links, isEmpty);
      expect(root.children.single, same(leaf));
      final candidate = preview.candidates.single;
      expect(candidate.route, 'GET /pets/{id}');
      expect(candidate.baseline, isNot(contains('local body')));
      links[candidate.id] = candidate.baseline;
      expect(_plan(root, links: links).candidates, isEmpty);
      final report = checkContract((
        baseline: candidate.baseline,
        status: 200,
        media: 'application/json',
        body: '{}',
      ));
      expect(report.issues.single, contains(r'$.id'));
      final changes = planOperationSync((
        root: root,
        baselines: links,
        spec: _spec
            .replaceFirst('Upstream', 'Remote')
            .replaceFirst('/pets', '/cats'),
      ));
      expect(changes.single.kept, containsAll(['name', 'url', 'body']));
      final next = applyOperationSync(root, changes).root.children.single;
      expect(next, leaf);
      expect(next.examples, leaf.examples);
      expect(WorkspaceCollectionSerializer.requestToJson(next), file);
    });
  }
  test('match an explicit prefix and method, leave ambiguity unselected', () {
    final a = _leaf('a');
    expect(
      _plan(_root([a]), base: 'https://api.example/v').candidates,
      isEmpty,
    );
    expect(
      _plan(_root([a]), spec: _spec.replaceFirst('get:', 'post:')).candidates,
      isEmpty,
    );
    final two = _plan(_root([a, _leaf('b')]));
    expect(two.candidates, hasLength(2));
    expect(two.unique, isEmpty);
    final routes = _plan(_root([a]), spec: '$_spec  /pets/42:\n    get: {}\n');
    expect(routes.candidates, hasLength(2));
    expect(routes.unique, isEmpty);
  });
  test('anyOf, oneOf, allOf separate failures and incomplete branches', () {
    ContractReport check(Map<String, dynamic> rule, [String body = '7']) =>
        checkContract((
          baseline: jsonEncode({
            'responses': {
              '200': {'application/json': rule},
            },
          }),
          status: 200,
          media: 'application/json',
          body: body,
        ));
    const number = {'type': 'number'};
    const integer = {'type': 'integer'};
    const string = {'type': 'string'};
    const incomplete = {'minimum': 0};
    expect(
      check({
        'oneOf': [number, integer],
      }).issues.single,
      contains('oneOf'),
    );
    expect(
      check({
        'oneOf': [string, integer],
      }).issues,
      isEmpty,
    );
    final any = check({
      'anyOf': [incomplete, string, integer],
    });
    expect(any.issues, isEmpty);
    expect(any.unchecked, isEmpty);
    final maybe = check({
      'oneOf': [integer, incomplete],
    });
    expect(maybe.issues, isEmpty);
    expect(maybe.unchecked, isNotEmpty);
    expect(
      check({
        'allOf': [
          {'type': 'object'},
          {
            'required': ['name'],
          },
        ],
      }, '{}').issues.single,
      contains(r'$.name'),
    );
    final truncated = check({
      'oneOf': [integer, ...List.filled(30000, string)],
    });
    expect(truncated.issues, isEmpty);
    expect(truncated.unchecked, isNotEmpty);
  });
}
