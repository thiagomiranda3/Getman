// Literal credentials block the mirror until explicitly moved into references.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/core/utils/postman/postman_collection_mapper.dart';
import 'package:getman/core/utils/workspace/workspace_collection_serializer.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/credential_review.dart';

class _Mirror implements WorkspaceCollectionsDataSource {
  @override
  Future<void> checkExport(
    String root,
    List<CollectionNodeEntity> forest,
  ) async {}

  List<CollectionNodeEntity> stored = [];
  @override
  Future<void> write(String root, List<CollectionNodeEntity> forest) async {
    stored = forest;
  }

  @override
  Future<WorkspaceInspection> inspect(String root) async =>
      (forest: await read(root), revision: '');

  @override
  Future<List<CollectionNodeEntity>> read(String root) async => stored;
}

void main() {
  const original = CollectionNodeEntity(
    id: 'folder',
    name: 'Group',
    folderDefaults: FolderDefaults(headers: {'X-API-Key': 'dummy-a'}),
    children: [
      CollectionNodeEntity(
        id: 'leaf',
        name: 'Item',
        isFolder: false,
        config: HttpRequestConfigEntity(
          id: 'req',
          auth: {'type': 'oauth2', 'clientSecret': 'dummy-b'},
          headers: {'Authorization': 'Bearer dummy-c', 'Cookie': '{{cookie}}'},
        ),
      ),
    ],
  );
  test(
    'fields are reported without values and only references leave Hive',
    () async {
      final findings = CredentialReview.scan([original]).toList();
      expect(findings, hasLength(3));
      expect(findings.toString(), isNot(contains('dummy-')));
      final disk = _Mirror();
      final sync = WorkspaceSyncService(disk);
      addTearDown(sync.dispose);
      sync.scheduleMirror('repo', [original]);
      expect(await sync.flushPending(), isFalse);
      expect(disk.stored, isEmpty);
      final moved = CredentialReview.move(
        [original],
        {'folder', 'leaf'},
        'test',
      );
      expect(CredentialReview.scan(moved), isEmpty);
      sync.scheduleMirror('repo', moved);
      expect(await sync.flushPending(), isTrue);
      final root = disk.stored.single;
      expect(root.secretKeys, hasLength(3));
      expect(
        root.variables.values,
        containsAll(['dummy-a', 'dummy-b', 'Bearer dummy-c']),
      );
      expect(root.children.single.config!.headers['Cookie'], '{{cookie}}');
      expect(PostmanCollectionMapper.toJson(root), isNot(contains('dummy-')));
      expect(
        WorkspaceCollectionSerializer.folderToJson(root, ['leaf']).toString(),
        isNot(contains('dummy-')),
      );
    },
  );
  test(
    'query and form rows keep position, disabled state and wire values',
    () async {
      const config = HttpRequestConfigEntity(
        id: 'req',
        url: 'https://example.test?access_token=dummy%2Ba+%26%3D&x=%2f&&access%5Ftoken=dummy-b&api_key={{known}}#fragment',
        disabledParams: [
          ParkedParamEntity(key: 'api_key', value: 'dummy-c', rowIndex: 1),
          ParkedParamEntity(
            key: 'api_key',
            value: '{{still parked}}',
            rowIndex: 3,
          ),
        ],
        bodyType: BodyType.multipart,
        formFields: [
          MultipartFieldEntity(name: 'client_secret', value: 'dummy-d'),
          MultipartFieldEntity(name: 'client_secret', value: 'dummy-e'),
          MultipartFieldEntity(name: 'client_secret', value: '{{known}}'),
          MultipartFieldEntity(
            name: 'client_secret',
            isFile: true,
            filePath: '/missing/file',
          ),
        ],
      );
      const root = CollectionNodeEntity(
        id: 'f',
        name: 'Folder',
        children: [
          CollectionNodeEntity(
            id: 'n',
            isFolder: false,
            name: 'Request',
            config: config,
          ),
        ],
      );
      final findings = CredentialReview.scan([root]).toList();
      expect(findings.map((f) => f.field), [
        'query[1].access_token',
        'query[3].access_token',
        'disabledParams[1].api_key',
        'form[1].client_secret',
        'form[2].client_secret',
      ]);
      expect(findings.toString(), isNot(contains('dummy')));
      final disk = _Mirror();
      final sync = WorkspaceSyncService(disk);
      addTearDown(sync.dispose);
      sync.scheduleMirror('repo', [root]);
      expect(await sync.flushPending(), isFalse);
      expect(disk.stored, isEmpty);
      final moved = CredentialReview.move([root], {'n'}, 'local');
      expect(CredentialReview.scan(moved), isEmpty);
      sync.scheduleMirror('repo', moved);
      expect(await sync.flushPending(), isTrue);
      final folder = disk.stored.single;
      final leaf = folder.children.single;
      final next = leaf.config!;
      expect(next.url, contains('&x=%2f&&access%5Ftoken={{'));
      expect(next.url, endsWith('&api_key={{known}}#fragment'));
      expect(next.disabledParams.last, config.disabledParams.last);
      expect(next.disabledParams.first.rowIndex, 1);
      expect(next.formFields.last, config.formFields.last);
      expect(next.formFields[2], config.formFields[2]);
      String resolve(String v) =>
          EnvironmentResolver.resolve(v, folder.variables);
      expect(
        next.params.map((p) => resolve(p.value)),
        config.params.map((p) => p.value),
      );
      expect(
        next.disabledParams.map((p) => resolve(p.value)),
        config.disabledParams.map((p) => p.value),
      );
      expect(
        next.formFields.map((p) => resolve(p.value)),
        config.formFields.map((p) => p.value),
      );
      for (final file in [
        PostmanCollectionMapper.toJson(folder),
        WorkspaceCollectionSerializer.folderToJson(folder, ['n']).toString(),
        WorkspaceCollectionSerializer.requestToJson(leaf).toString(),
      ]) {
        expect(file, isNot(contains('dummy')));
      }
    },
  );
}
