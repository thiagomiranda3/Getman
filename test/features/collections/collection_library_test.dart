// Search, live filters and collision handling share one local collection index.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/request_inspection.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/domain/logic/workspace_search.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';

// A structured exclusion can be decided without asking for any text.
class _UnreadHeaders implements Map<String, String> {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('read ${invocation.memberName} for an excluded row');
}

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
    tabs: workspaceTabInputs([
      const HttpRequestTabEntity(
        tabId: 'tab',
        collectionNodeId: 'leaf',
        config: request,
      ),
    ]),
    history: [request],
  ));

  test('slices preserve order, tags and Unicode across source types', () async {
    final input = (
      text: 'ÄÇão "receipt pending"',
      savedOnly: false,
      roots: [
        folder.copyWith(
          children: [
            leaf.copyWith(
              config: request.copyWith(body: 'äção'),
              examples: [
                leaf.examples.single.copyWith(
                  config: request.copyWith(body: 'äção'),
                ),
              ],
            ),
          ],
        ),
      ],
      tags: library.tags,
      tabs: workspaceTabInputs([
        HttpRequestTabEntity(
          tabId: 'live',
          config: request.copyWith(body: 'äção'),
          collectionNodeId: 'leaf',
        ),
      ]),
      history: [request.copyWith(body: 'äção')],
    );
    var yields = 0;
    final results = await searchWorkspaceInSlices(
      input,
      current: () => true,
      budget: Duration.zero,
      yieldControl: () async {
        yields++;
      },
    );
    expect(yields, greaterThan(3));
    expect(results, isNotNull);
    final rows = results!;
    final native = searchWorkspace(input);
    expect(rows, hasLength(native.length));
    for (final (i, row) in rows.indexed) {
      final expected = native[i];
      expect(
        (row.id, row.method, row.title, row.node, row.source),
        (
          expected.id,
          expected.method,
          expected.title,
          expected.node,
          expected.source,
        ),
      );
      expect(row.tags, expected.tags);
      expect(row.origins, expected.origins);
    }
    expect(rows.map((hit) => hit.id), ['leaf', 'ex', 'live', 'req']);
    expect(rows[2].tags, contains('team a'));
    final small = await searchWorkspaceInSlices(
      input,
      current: () => true,
      budget: const Duration(minutes: 1),
      yieldControl: () => fail('unneeded yield'),
    );
    expect(small!.map((hit) => hit.id), rows.map((hit) => hit.id));
  });

  for (final term in ['absent-phrase', 'annual']) {
    test(
      'cancelling "$term" discards partial hits without reading ahead',
      () async {
        final input = (
          text: term,
          savedOnly: false,
          roots: const <CollectionNodeEntity>[],
          tags: const <String, Set<String>>{},
          tabs: const <WorkspaceTabInput>[],
          history: [
            request,
            request.copyWith(headers: _UnreadHeaders()),
          ],
        );
        var current = true;
        var yields = 0;
        Future<void> cancel() async {
          yields++;
          current = false;
        }

        Future<List<SearchHit>?> searchInSlices() => searchWorkspaceInSlices(
          input,
          current: () => current,
          yieldControl: cancel,
          budget: Duration.zero,
        );

        expect(await searchInSlices(), isNull);
        expect(yields, 1);
        expect(await searchInSlices(), isNull);
        expect(yields, 1);
      },
    );
  }

  test('only source filters narrow the search snapshot', () {
    const all = (tree: true, tabs: true, history: true);
    const tree = (tree: true, tabs: false, history: false);
    const history = (tree: false, tabs: false, history: true);
    const tabs = (tree: true, tabs: true, history: false);
    for (final (text, expected) in [
      ('annual', all),
      ('"pay in:history"', all),
      ('tag:"team in:history"', all),
      ('in:', all),
      ('in:unknown', all),
      ('in:tabular', all),
      ('before IN:"HiStOrY"', history),
      ('"in:tab" "annual fee"', tabs),
      ('in:example', tree),
      ('"annual fee" IN:COLLECTION', tree),
    ]) {
      expect(
        workspaceSearchSources(text, savedOnly: false),
        expected,
        reason: text,
      );
      expect(workspaceSearchSources(text, savedOnly: true), tree);
    }
    expect(search('in:"history" annual').single.id, 'req');
    expect(search('in:history in:tab'), isEmpty);
    expect(search('in:tab', saved: true), isEmpty);
  });

  test('structured filters can exclude a payload in any order', () {
    final fields = request.copyWith(responseHeaders: _UnreadHeaders());
    for (final filter in [
      'tag:other',
      'method:get',
      'status:4xx',
      'in:tab',
      'favorite:true',
    ]) {
      for (final query in ['fee $filter', '$filter fee']) {
        expect(
          searchWorkspace((
            text: query,
            savedOnly: false,
            roots: const [],
            tags: const {},
            tabs: const [],
            history: [fields],
          )),
          isEmpty,
          reason: query,
        );
      }
    }
  });

  test('each phrase may match a different field or the same one', () {
    for (final query in [
      'fee annual method:post',
      'method:post fee annual',
      'annual annual "annual fee" receipt',
      'tag:"team a" "annual fee" tag:pay',
      'https://example.test "annual fee"',
    ]) {
      expect(search(query).first.id, 'leaf', reason: query);
    }
    expect(search('annual missing'), isEmpty);
    expect(search('method:post method:get'), isEmpty);
    expect(search('method:'), isEmpty);
    expect(search('https://example.test/absent'), isEmpty);
    expect(search('status:2xx tag:pay favorite:true'), hasLength(3));
    expect(search('in:example "annual fee"').single.id, 'ex');
    expect(search('in:example favorite:false'), isEmpty);
    expect(search('favorite:true in:collection').single.id, 'leaf');
  });

  test('search keeps tab matches without submitting live media buffers', () {
    HttpResponseEntity response(int code, String body) => HttpResponseEntity(
      statusCode: code,
      body: body,
      headers: {'x-$code': 'hop-$code'},
      durationMs: 14,
      bodyBytes: Uint8List(1024 * 1024),
    );

    final current = response(201, 'green');
    final older = response(410, 'archived');
    final tab = HttpRequestTabEntity(
      tabId: 'live',
      collectionNodeId: 'leaf',
      collectionName: 'Merchant',
      config: request,
      response: current,
      responseHistory: [
        ResponseHistoryEntry(id: '1', response: current, capturedAt: 2),
        ResponseHistoryEntry(id: '2', response: older, capturedAt: 1),
      ],
      inspection: RequestInspection()
        ..hops.add((
          method: 'GET',
          url: 'https://sample.invalid',
          status: 201,
          body: 'trace-marker',
          headers: const {},
          previewOnly: false,
        )),
    );
    final tabs = workspaceTabInputs([tab, tab.copyWith(tabId: 'second')]);
    List<SearchHit> hits(String query) => searchWorkspace((
      text: query,
      savedOnly: false,
      roots: [folder],
      tags: library.tags,
      tabs: tabs,
      history: [request],
    ));
    final matches = hits(
      'in:tab merchant tag:pay favorite:true green archived '
      'x-201 hop-410 status:201 afterreceipt',
    );
    expect(matches.map((h) => h.id), ['live', 'second']);
    expect(matches.first.title, 'Merchant');
    expect(matches.first.node, 'leaf');
    expect(hits('in:tab status:410'), isEmpty);
    expect(hits('in:tab trace-marker'), isEmpty);
    expect(current.bodyBytes, hasLength(1024 * 1024));
    expect(older.bodyBytes, hasLength(1024 * 1024));
    // The live entity links to the media, past buffers and inspection.
    expect(tabs.first, isNot(isA<HttpRequestTabEntity>()));
    expect(tabs.first.responses, [
      (body: 'green', headers: current.headers),
      (body: 'archived', headers: older.headers),
    ]);
  });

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

  final both = library
      .copyWith(
        operations: const {'folder': 'orders', 'leaf': 'pay'},
        sourceOrder: const {'folder': 1, 'leaf': 2},
      )
      .capture([folder], folder)
      .capture([leaf], leaf);

  for (final folderFirst in [true, false]) {
    test(
      'keep shared metadata until last purge, folder first $folderFirst',
      () {
        final first = folderFirst ? folder : leaf;
        final last = folderFirst ? leaf : folder;
        final kept = both.removeTrash(first.id, purgeAgainst: []);
        expect(kept.trash.keys, [last.id]);
        expect(kept.tags, {
          if (!folderFirst) 'folder': {'team a'},
          'leaf': {'pay'},
        });
        expect(kept.operations, {
          if (!folderFirst) 'folder': 'orders',
          'leaf': 'pay',
        });
        expect(kept.sourceOrder, {if (!folderFirst) 'folder': 1, 'leaf': 2});
        final empty = kept.removeTrash(last.id, purgeAgainst: []);
        expect(empty.trash, isEmpty);
        expect(empty.tags, isEmpty);
        expect(empty.operations, isEmpty);
        expect(empty.sourceOrder, isEmpty);
      },
    );
  }

  test('bulk purge scans live roots once and keeps unrelated annotations', () {
    var scans = 0;
    Iterable<CollectionNodeEntity> live() sync* {
      scans++;
      yield CollectionNodeEntity(id: 'new', name: 'New', children: [leaf]);
    }

    final tagged = both.tag('other', ['personal']);
    final after = tagged.purgeTrash(both.trash.keys, live());
    expect(scans, 1);
    expect(after.trash, isEmpty);
    expect(after.tags, {
      'other': {'personal'},
      'leaf': {'pay'},
    });
    expect(after.operations, {'leaf': 'pay'});
    expect(after.sourceOrder, {'leaf': 2});
    final empty = both.purgeTrash(both.trash.keys, []);
    expect(empty.tags, isEmpty);
    expect(empty.operations, isEmpty);
    expect(empty.sourceOrder, isEmpty);
    expect(both.trash, hasLength(2));
  });
}
