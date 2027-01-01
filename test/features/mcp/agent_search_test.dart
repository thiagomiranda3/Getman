// Search uses the desktop command entry point with in-memory sources only.
// A source-scoped query must leave unrelated providers entirely unread.
import 'dart:typed_data';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/mcp/domain/agent_commands.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';

class _Tabs extends Mock implements TabsBloc;

class _History extends Mock implements HistoryBloc;

class _Tree extends Mock implements CollectionsBloc;

void main() {
  testWidgets('agent search keeps source order, labels, tags and pagination', (
    tester,
  ) async {
    final tabs = _Tabs();
    final history = _History();
    final tree = _Tree();
    when(() => tree.stream).thenAnswer((_) => const Stream.empty());
    when(() => tabs.stream).thenAnswer((_) => const Stream.empty());
    when(() => history.stream).thenAnswer((_) => const Stream.empty());
    const request = HttpRequestConfigEntity(
      id: 'r',
      url: 'https://order.invalid',
      method: 'POST',
      body: 'private-text',
    );
    final current = HttpResponseEntity(
      statusCode: 204,
      headers: const {},
      body: 'latest-marker',
      durationMs: 1,
      bodyBytes: Uint8List(1024 * 1024),
    );
    final old = HttpResponseEntity(
      statusCode: 409,
      headers: const {'x-test': 'archived-marker'},
      body: 'earlier-text',
      durationMs: 10,
      bodyBytes: Uint8List(1024 * 1024),
    );
    when(() => tree.state).thenReturn(
      CollectionsState(
        collections: [
          CollectionNodeEntity(
            id: 'root',
            name: 'Orders',
            isFolder: false,
            config: request,
            examples: [
              SavedExampleEntity(
                id: 'sample',
                name: 'Example',
                capturedAt: DateTime(2025),
                config: request,
              ),
            ],
          ),
        ],
        library: const CollectionLibrary(
          tags: {
            'root': {'pay'},
          },
          smart: {'Saved': 'method:post'},
        ),
      ),
    );
    when(() => history.state)
        .thenReturn(const HistoryState(history: [request]));
    when(() => tabs.state).thenReturn(
      TabsState(
        panels: [
          PanelEntity(
            id: 'p',
            name: 'Work',
            activeTabId: 't',
            tabs: [
              HttpRequestTabEntity(
                tabId: 't',
                config: request,
                collectionNodeId: 'root',
                collectionName: 'Live',
                response: current,
                responseHistory: [
                  ResponseHistoryEntry(
                    id: 'first',
                    response: old,
                    capturedAt: 1,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<CollectionsBloc>.value(value: tree),
          BlocProvider<HistoryBloc>.value(value: history),
          BlocProvider<TabsBloc>.value(value: tabs),
        ],
        child: SizedBox(key: agentShellKey),
      ),
    );

    Future<Map<String, Object?>> search(Map<String, Object?> args) async =>
        (await tester.runAsync(
          () => executeDesktopCommand(AgentCommand.search, args, () => true),
        ))!;
    Future<List<Object?>> rows(Map<String, Object?> args) async =>
        (await search(args))['results']! as List<Object?>;
    expect(await rows({'name': 'Saved'}), [
      {
        'source': 'collection',
        'node': 'root',
        'id': 'root',
        'method': 'POST',
        'tags': ['pay'],
        'title': 'Orders',
      },
    ]);
    verifyNever(() => tabs.state);
    verifyNever(() => history.state);
    expect(
      await rows({
        'query':
            'in:"tab" tag:pay status:204 '
            'earlier-text archived-marker latest-marker',
      }),
      [
        {
          'source': 'tab',
          'node': 'root',
          'id': 't',
          'method': 'POST',
          'tags': ['pay'],
          'title': 'Live',
        },
      ],
    );
    verifyNever(() => history.state);
    clearInteractions(tabs);
    expect(await rows({'query': 'in:history method:post'}), hasLength(1));
    verifyNever(() => tabs.state);

    const query = 'private-text';
    final first = await search({'query': query, 'limit': 2});
    expect(first['nextOffset'], 2);
    final rest = await search({'query': query, 'offset': first['nextOffset']});
    expect(rest, isNot(contains('nextOffset')));
    final hits = [
      ...first['results']! as List<Object?>,
      ...rest['results']! as List<Object?>,
    ].cast<Map<String, Object?>>();
    expect(hits.map((h) => h['source']), [
      'collection',
      'example',
      'tab',
      'history',
    ]);
    expect(hits.map((h) => h['title']), [
      'Orders',
      'Orders / Example',
      'Live',
      request.url,
    ]);
    expect(hits.toString(), isNot(contains('private-text')));
    expect(hits.toString(), isNot(contains('archived-marker')));
  });
}
