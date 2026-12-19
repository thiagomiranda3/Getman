// Contracts from persisted templates through folder resolution and execution.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/folder_chain.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/utils/postman/postman_collection_mapper.dart';
import 'package:getman/core/utils/workspace/workspace_collection_serializer.dart';
import 'package:getman/features/collections/data/models/collection_node_model.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/scripting/domain/entities/script_error.dart';
import 'package:getman/features/scripting/domain/entities/script_error_kind.dart';
import 'package:getman/features/scripting/domain/entities/script_log_entry.dart';
import 'package:getman/features/scripting/domain/entities/script_output.dart';
import 'package:getman/features/scripting/domain/entities/script_patch.dart';
import 'package:getman/features/scripting/domain/entities/script_request_patch.dart';
import 'package:getman/features/scripting/domain/entities/script_test_result.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';

import '../../support/script_execution_harness.dart';

const _auth = {'type': 'bearer', 'token': '{{token}}'};
const _config = HttpRequestConfigEntity(
  id: 'x',
  auth: {'type': 'inherit'},
  headers: {},
);
const _child = CollectionNodeEntity(
  id: 'nested',
  name: 'Nested',
  folderDefaults: FolderDefaults(
    auth: _auth,
    headers: {'X-Team': 'inner'},
    preRequest: 'inner()',
  ),
  children: [
    CollectionNodeEntity(id: 'r', name: 'R', isFolder: false, config: _config),
  ],
);
const _root = CollectionNodeEntity(
  id: 'root',
  name: 'Root',
  folderDefaults: FolderDefaults(
    auth: {'type': 'basic', 'username': 'user', 'password': '{{password}}'},
    headers: {'x-team': 'outer', 'X-User': '{{id}}'},
    preRequest: 'root()',
  ),
  children: [_child],
);

FolderChain _resolve(CollectionNodeEntity root) =>
    CollectionsTreeHelper.folderChain([root], 'r');

void main() {
  final chain = _resolve(_root);
  final nestedPost = _child.copyWith(
    folderDefaults: const FolderDefaults(postResponse: 'innerAfter()'),
  );
  final postRoot = _root.copyWith(
    folderDefaults: const FolderDefaults(postResponse: 'rootAfter()'),
    children: [nestedPost],
  );
  final postChain = _resolve(postRoot);
  final after = ScriptVariableSnapshot(
    environmentId: 'env',
    folders: postChain,
  );

  test(
    'shared post-response source travels without trust and edits revoke it',
    () async {
      final file = WorkspaceCollectionSerializer.folderToJson(postRoot, [
        'nested',
      ]);
      expect(file.toString(), contains('rootAfter()'));
      expect(file.toString(), isNot(contains('trust')));
      final checkedOut = WorkspaceCollectionSerializer.folderFromJson(file, [
        nestedPost,
      ]);
      expect(CollectionNode.fromEntity(checkedOut).toEntity(), postRoot);
      expect(
        PostmanCollectionMapper.fromJson(
          PostmanCollectionMapper.toJson(postRoot),
        ).folderDefaults,
        postRoot.folderDefaults,
      );
      const request = RequestScripts();
      final changed = postRoot.copyWith(
        folderDefaults: const FolderDefaults(postResponse: 'changed()'),
      );
      expect(
        postChain.approval(request),
        isNot(_resolve(changed).approval(request)),
      );
      final h = ScriptExecutionHarness()..trust.trusted = false;
      expect(
        (await h.send(variables: after)).error?.kind,
        ScriptErrorKind.untrusted,
      );
      expect(h.networkCalls, 0);
      expect(h.runtime.inputs, isEmpty);
    },
  );

  test(
    'post-response chain shares time, stages and labels root to request',
    () async {
      final h = ScriptExecutionHarness();
      h.runtime.run = (input) async {
        expect(input.response?.status, 200);
        await Future<void>.delayed(const Duration(milliseconds: 2));
        return ScriptOutput(
          environmentPatch: ScriptPatch(sets: {input.source: 'ok'}),
          tests: [
            ScriptTestResult(
              id: 'test',
              name: 'check',
              phase: input.phase,
              passed: true,
            ),
          ],
        );
      };
      final result = await h.send(variables: after, post: 'requestAfter()');
      expect(result.error, isNull);
      expect(result.preRequest, isNull);
      expect(h.runtime.inputs.map((i) => i.source), [
        'rootAfter()',
        'innerAfter()',
        'requestAfter()',
      ]);
      expect(h.runtime.deadlines.last, lessThan(h.runtime.deadlines.first));
      expect(result.postResponse!.tests.map((t) => t.name), [
        '[1 · Root] check',
        '[2 · Nested] check',
        '[3 · Request] check',
      ]);
      expect(result.postResponse!.tests.map((t) => t.id).toSet(), hasLength(3));
      expect(h.environment.ids, ['env']);
      expect(
        h.environment.values.keys,
        containsAll(['rootAfter()', 'innerAfter()', 'requestAfter()']),
      );
    },
  );

  for (final failure in [ScriptErrorKind.runtime, ScriptErrorKind.timeout]) {
    test('post-response $failure discards writes and retains HTTP', () async {
      final h = ScriptExecutionHarness();
      h.runtime.run = (input) async => input.source == 'innerAfter()'
          ? ScriptOutput(
              error: ScriptError(
                kind: failure,
                message: 'failed',
                phase: input.phase,
              ),
            )
          : ScriptOutput(
              environmentPatch: ScriptPatch(sets: const {'write': 'no'}),
            );
      final result = await h.send(variables: after, post: 'unreachable()');
      expect(h.runtime.inputs, hasLength(2));
      expect(result.error?.kind, failure);
      expect(result.response?.statusCode, 200);
      expect(h.environment.ids, isEmpty);
    });
  }

  final variables = ScriptVariableSnapshot(
    environmentId: 'env',
    folders: chain,
  );
  test(
    'nearest auth and headers win without changing saved or disabled rows',
    () {
      final sent = chain.apply(_config);
      expect(sent.auth, _auth);
      expect(sent.headers, {'X-Team': 'inner', 'X-User': '{{id}}'});
      expect(chain.authSource?.name, 'Nested');
      expect(_config.headers, isEmpty);
      final manual = chain.apply(
        _config.copyWith(
          auth: const {},
          headers: const {'x-uSeR': 'mine', 'x-tEaM': 'disabled'},
          disabledHeaderKeys: const {'x-tEaM'},
        ),
      );
      expect(manual.enabledHeaders, {'x-uSeR': 'mine'});
      expect(manual.auth, isEmpty);
      final noAuth = _child.copyWith(
        folderDefaults: const FolderDefaults(auth: {'type': 'noauth'}),
      );
      expect(
        _resolve(_root.copyWith(children: [noAuth])).apply(_config).auth,
        isEmpty,
      );
      expect(
        _resolve(_root.copyWith(children: _child.children))
            .apply(_config)
            .auth['type'],
        'basic',
      );
    },
  );
  test('folder defaults survive model, workspace and Postman interchange', () {
    expect(CollectionNode.fromEntity(_root).toEntity(), _root);
    final json = WorkspaceCollectionSerializer.folderToJson(_root, ['nested']);
    expect(WorkspaceCollectionSerializer.folderFromJson(json, [_child]), _root);
    final imported = PostmanCollectionMapper.fromJson(
      PostmanCollectionMapper.toJson(_root),
    );
    expect(imported.folderDefaults, _root.folderDefaults);
    expect(imported.children.single.folderDefaults, _child.folderDefaults);
    expect(imported.children.single.children.single.config?.auth, _config.auth);
  });
  test('Postman missing auth inherits, explicit noauth stays public', () {
    final imported = PostmanCollectionMapper.fromJson(
      jsonEncode({
        'info': {'schema': 'v2.1'},
        'auth': {
          'type': 'bearer',
          'bearer': [
            {'key': 'token', 'value': '{{token}}'},
          ],
        },
        'item': [
          {
            'name': 'private',
            'request': {'url': 'https://a'},
          },
          {
            'name': 'public',
            'request': {
              'url': 'https://b',
              'auth': {'type': 'noauth'},
            },
          },
        ],
      }),
    );
    final result = PostmanCollectionMapper.fromJson(
      PostmanCollectionMapper.toJson(imported),
    );
    for (final child in result.children) {
      final folders = CollectionsTreeHelper.folderChain([result], child.id);
      expect(
        folders.apply(child.config!).auth,
        child.name == 'public' ? _empty : _auth,
      );
    }
  });
  test('approval binds order, folder and both scripts', () {
    const scripts = RequestScripts(preRequest: 'x()');
    final approval = chain.approval(scripts);
    expect(approval, isNot(scripts));
    expect(
      chain.approval(scripts.copyWith(postResponse: 'y()')),
      isNot(approval),
    );
    expect(
      chain.copyWith(layers: chain.layers.reversed.toList()).approval(scripts),
      isNot(approval),
    );
    final edited = _child.copyWith(
      folderDefaults: _child.folderDefaults.copyWith(preRequest: 'changed()'),
    );
    expect(
      _resolve(_root.copyWith(children: [edited])).approval(scripts),
      isNot(approval),
    );
    expect(_resolve(_child).approval(scripts), isNot(approval));
  });
  test('folder hooks alone must pass trust before HTTP', () async {
    final h = ScriptExecutionHarness()..trust.trusted = false;
    expect(
      (await h.send(variables: variables)).error?.kind,
      ScriptErrorKind.untrusted,
    );
    expect(h.networkCalls, 0);
    expect(h.runtime.inputs, isEmpty);
  });
  test('hooks run root-first, combine changes and label logs', () async {
    final h = ScriptExecutionHarness();
    h.runtime.run = (input) async => ScriptOutput(
      logs: [ScriptLogEntry(level: 'info', message: 'ok', phase: input.phase)],
      environmentPatch: ScriptPatch(sets: {input.source: 'value'}),
      requestPatch: ScriptRequestPatch(headerSets: {input.source: 'sent'}),
    );
    final result = await h.send(variables: variables, pre: 'leaf()');
    expect(result.error, isNull);
    expect(h.runtime.inputs.map((s) => s.source), [
      'root()',
      'inner()',
      'leaf()',
    ]);
    expect(h.runtime.inputs.last.environmentVariables['root()'], 'value');
    expect(h.network.sent?.headers['X-Team'], 'inner');
    expect(h.network.sent?.headers['root()'], 'sent');
    expect(h.network.history?.headers.containsKey('root()'), isFalse);
    expect(result.preRequest?.logs.first.message, contains('Root'));
    expect(result.preRequest?.logs.last.message, contains('Request'));
    expect(h.environment.ids, ['env']);
  });
  test('later failures discard earlier environment writes', () async {
    final h = ScriptExecutionHarness();
    h.runtime.run = (input) async => input.source == 'inner()'
        ? throw StateError('failed')
        : ScriptOutput(
            environmentPatch: ScriptPatch(sets: const {'test': 'new'}),
          );
    final result = await h.send(variables: variables);
    expect(result.error, isNotNull);
    expect(h.environment.ids, isEmpty);
    expect(h.networkCalls, 0);
  });
  test('oversized chain rejected before execution', () async {
    final h = ScriptExecutionHarness();
    final result = await h.send(variables: variables, pre: 'x' * (256 * 1024));
    expect(result.error?.kind, ScriptErrorKind.inputTooLarge);
    expect(h.networkCalls, 0);
    expect(h.runtime.inputs, isEmpty);
  });
}

const _empty = <String, String>{};
