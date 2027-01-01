// Same production persistence contract on the native worker and browser Hive.
// The caller supplies the isolated profile and resets DI in test cleanup.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/di/injection_container.dart' as di;
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/domain/logic/workspace_search.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';

Future<void> checkWorkspaceStorage(Future<void> Function() boot) async {
  await boot();
  var tree = di.sl<CollectionsBloc>();
  addTearDown(() => tree.close());
  Future<void> change(CollectionsEvent event) async {
    final changed = tree.stream.first;
    tree.add(event);
    await changed.timeout(const Duration(seconds: 5));
  }

  Future<void> restart() async {
    await tree.close();
    await di.reset();
    await boot();
    tree = di.sl<CollectionsBloc>();
    final loaded = tree.stream.firstWhere((s) => !s.isLoading);
    tree.add(const LoadCollections());
    await loaded.timeout(const Duration(seconds: 5));
  }

  const request = HttpRequestConfigEntity(
    id: 'invoice-config',
    method: 'POST',
    url: '{{api}}/invoices',
    body: '{"total":42}',
  );
  const response = HttpResponseEntity(
    statusCode: 201,
    body: '{"paid":true}',
    durationMs: 17,
    headers: {'x-result': 'created'},
    timingUs: [9000, 17000],
  );
  final example = SavedExampleEntity(
    id: 'example',
    name: 'Created',
    capturedAt: DateTime.fromMillisecondsSinceEpoch(1735000000000),
    config: request.copyWith(
      statusCode: 201,
      responseBody: response.body,
      responseHeaders: response.headers,
    ),
  );
  final payments = CollectionNodeEntity(
    id: 'payments',
    name: 'Payments',
    variables: const {'api': 'https://local.test'},
    secretKeys: const {'api'},
    children: [
      CollectionNodeEntity(
        id: 'invoice',
        name: 'Invoice',
        isFolder: false,
        config: request,
        examples: [example],
      ),
    ],
  );
  await change(
    ReplaceCollections([
      CollectionNodeEntity(
        id: 'shop',
        name: 'Shop',
        children: [
          CollectionNodeEntity(
            id: 'accounts',
            name: 'Accounts',
            children: [payments],
          ),
        ],
      ),
    ]),
  );
  await change(const SetNodeTags('payments', {'Finance'}));
  await change(const SaveSmartCollection('Writes', 'method:post tag:finance'));
  const library = EditorLibrary(
    groups: {'tab': 'Orders'},
    collapsed: {'Orders'},
    colors: {'Orders': 1},
    snippets: {
      'Trace': (kind: SnippetKind.headers, text: 'X-Trace: {{trace}}'),
    },
  );
  final editor = di.sl<EditorLibraryCubit>();
  expect(editor.state.loadFailed, isFalse);
  editor
    ..group('tab', 'Orders', 1)
    ..snippet('Trace', library.snippets['Trace']!)
    ..collapse('Orders');
  await editor.flushPendingSaves();
  await editor.close();
  final journal = di.sl<RequestJournal>();
  await journal.checkpoint(request, name: 'Before edit');
  await journal.setBaseline(request.id, response);
  // Delete again before the first disk write completes. The second deletion
  // removes the original parent, so restore must find the surviving ancestor.
  await change(const DeleteNode('payments'));
  await change(const DeleteNode('accounts'));
  final previous = tree.state.library.trash['payments']!.receipt;
  await restart();
  final trash = tree.state.library.trash;
  expect(trash.keys, unorderedEquals(['payments', 'accounts']));
  final item = trash['payments']!;
  expect(item.ancestors, ['shop', 'accounts']);
  expect(item.node, payments);
  expect(item.receipt, isNot(same(previous)));
  await change(RestoreNodeSubtree.fromTrash(item));
  expect(tree.state.collections.single.children.single, payments);

  // A stale confirmation may target the same ID and the same payload.
  // Reject the whole batch, including the unchanged sibling.
  await change(const DeleteNode('payments'));
  final current = tree.state.library.trash['payments']!;
  final accounts = trash['accounts']!.receipt;
  final accepted = Completer<bool>();
  tree.add(
    PurgeTrash({
      'payments': item.receipt,
      'accounts': accounts,
    }, accepted: accepted),
  );
  expect(await accepted.future.timeout(const Duration(seconds: 5)), isFalse);
  expect(tree.state.library.containsCapture('accounts', accounts), isTrue);
  expect(
    tree.state.library.containsCapture('payments', current.receipt),
    isTrue,
  );
  await change(RestoreNodeSubtree.fromTrash(current));
  await change(PurgeTrash({'accounts': accounts}));
  await restart();
  final state = tree.state;
  expect(state.library.trash, isEmpty);
  expect(state.collections.single.children.single, payments);
  final hits = searchWorkspace((
    text: state.library.smart['Writes']!,
    savedOnly: true,
    tags: state.library.tags,
    roots: state.collections,
    tabs: [],
    history: [],
  ));
  expect(hits.single.title, 'Shop / Payments / Invoice');
  expect(await di.sl<EditorLibraryRepository>().load(), library);
  final reopened = di.sl<EditorLibraryCubit>();
  expect(reopened.state.data, library);
  await reopened.close();
  final after = di.sl<RequestJournal>();
  final revision = (await after.revisions(request.id)).single;
  expect(revision.name, 'Before edit');
  expect(revision.config, request);
  expect(await after.baseline(request.id), response);
}
