// Literal credentials block the mirror until explicitly moved into references.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/postman/postman_collection_mapper.dart';
import 'package:getman/core/utils/workspace/workspace_collection_serializer.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/credential_review.dart';

class _Mirror implements WorkspaceCollectionsDataSource {
  List<CollectionNodeEntity> stored = [];
  @override
  Future<void> write(String root, List<CollectionNodeEntity> forest) async {
    stored = forest;
  }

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
}
