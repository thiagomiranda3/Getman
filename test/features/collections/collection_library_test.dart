// Search, live filters and collision handling share one local collection index.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/domain/logic/workspace_search.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';

void main() {
  const request = HttpRequestConfigEntity(
    id: 'req',
    url: 'https://example.test/payments',
    method: 'POST',
    headers: {'X-Marker': 'integration'},
    body: 'annual fee',
    scripts: RequestScripts(postResponse: 'afterReceipt()'),
    responseBody: 'receipt pending',
    statusCode: 202,
  );
  final leaf = CollectionNodeEntity(
    id: 'leaf',
    name: 'Renew',
    isFolder: false,
    config: request,
    examples: [
      SavedExampleEntity(
        id: 'ex',
        name: 'Sample',
        capturedAt: DateTime(2025),
        config: request,
      ),
    ],
  );
  final folder = CollectionNodeEntity(
    id: 'folder',
    name: 'Orders',
    isFavorite: true,
    children: [leaf],
  );
  final library = const CollectionLibrary()
      .tag('folder', [' Team A ', 'team A'])
      .tag('leaf', ['pay']);
  List<SearchHit> search(String text, {bool saved = false}) => searchWorkspace((
    text: text,
    savedOnly: saved,
    roots: [folder],
    tags: library.tags,
    tabs: [
      const HttpRequestTabEntity(
        tabId: 'tab',
        collectionNodeId: 'leaf',
        config: request,
      ),
    ],
    history: [request],
  ));

  test('search combines fields, inherited tags, status and source filters', () {
    expect(
      search(
        'payments X-marker integration "annual fee" '
        'afterreceipt pending status:2xx',
      ),
      hasLength(4),
    );
    expect(
      search('tag:"team a" tag:pay favorite:true method:post'),
      hasLength(3),
    );
    expect(search('status:202 in:history').single.id, 'req');
    expect(search('orders in:example').single.id, 'ex');
    expect(search('in:tab tag:pay').single.id, 'tab');
    expect(search('method:get'), isEmpty);
    expect(search('orders tag:pay', saved: true).single.id, 'leaf');
  });

  test('restore rejects nested collisions and purge removes subtree tags', () {
    final deleted = library.capture([folder], folder);
    expect(canRestore([leaf], folder), isFalse);
    expect(canRestore([], folder), isTrue);
    expect(deleted.removeTrash(folder.id).tags, library.tags);
    final purged = deleted.removeTrash(folder.id, purgeAgainst: []);
    expect(purged.tags, isEmpty);
    expect(purged.trash, isEmpty);
    expect(deleted.removeTrash(folder.id, purgeAgainst: [leaf]).tags.keys, [
      'leaf',
    ]);
  });
}
