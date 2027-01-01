// Widget test for the "Save as example" capture affordance in the response
// BODY view: it appears only when the tab is linked to a collection node and a
// response exists, and dispatches SaveExampleToNode (with the response
// snapshot) on confirm.

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_projection_dialog.dart';
import 'package:getman/features/tabs/presentation/widgets/response_section.dart';
import 'package:mocktail/mocktail.dart';
import 'package:re_editor/re_editor.dart';

class MockTabsRepository extends Mock implements TabsRepository;

class MockSendRequestUseCase extends Mock implements SendRequestUseCase;

class MockSaveSettingsUseCase extends Mock implements SaveSettingsUseCase;

class MockCollectionsRepository extends Mock implements CollectionsRepository;

class _FakeConfig extends Fake implements HttpRequestConfigEntity;

class _FakePanel extends Fake implements PanelEntity;

// Minimal empty HistoryBloc so the response pane's Compare button finds it in
// scope; no history -> the only compare target here is the saved example.
class _FakeHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  new() : super(const HistoryState());
}

HttpRequestTabEntity _tab({String? collectionNodeId}) => HttpRequestTabEntity(
  tabId: 'tab1',
  config: const HttpRequestConfigEntity(id: 'node1', url: 'https://api/users'),
  collectionNodeId: collectionNodeId,
  response: const HttpResponseEntity(
    statusCode: 200,
    body: '{"ok":true}',
    headers: {'content-type': 'application/json'},
    durationMs: 42,
  ),
);

void main() {
  late MockTabsRepository tabsRepo;
  late MockSendRequestUseCase sendUseCase;
  late MockCollectionsRepository collectionsRepo;

  setUpAll(() {
    registerFallbackValue(_FakeConfig());
    registerFallbackValue(_FakePanel());
    registerFallbackValue(<CollectionNodeEntity>[]);
    registerFallbackValue(
      const HttpRequestTabEntity(
        tabId: 'fallback',
        config: HttpRequestConfigEntity(id: 'fallback'),
      ),
    );
    registerFallbackValue(const SettingsEntity());
  });

  setUp(() {
    tabsRepo = MockTabsRepository();
    sendUseCase = MockSendRequestUseCase();
    collectionsRepo = MockCollectionsRepository();
    when(() => tabsRepo.saveTabs(any())).thenAnswer((_) async {});
    when(() => tabsRepo.putTab(any())).thenAnswer((_) async {});
    when(() => tabsRepo.deleteTabs(any())).thenAnswer((_) async {});
    when(() => tabsRepo.saveTabOrder(any())).thenAnswer((_) async {});
    when(() => tabsRepo.putPanel(any())).thenAnswer((_) async {});
    when(() => tabsRepo.deletePanels(any())).thenAnswer((_) async {});
    when(() => tabsRepo.savePanelMeta(any(), any())).thenAnswer((_) async {});
    when(() => collectionsRepo.getCollections())
        .thenAnswer((_) async => const []);
    when(() => collectionsRepo.saveCollections(any())).thenAnswer((_) async {});
  });

  Future<({TabsBloc tabs, CollectionsBloc collections})> pump(
    WidgetTester tester,
    HttpRequestTabEntity tab,
  ) async {
    when(() => tabsRepo.getPanels()).thenAnswer(
      (_) async => [
        PanelEntity(
          id: 'p1',
          name: 'Panel 1',
          tabs: [tab],
          activeTabId: tab.tabId,
        ),
      ],
    );
    when(() => tabsRepo.getActivePanelId()).thenAnswer((_) async => 'p1');
    final tabsBloc = TabsBloc(
      repository: tabsRepo,
      sendRequestUseCase: sendUseCase,
    )..add(const LoadTabs());
    await tabsBloc.stream.firstWhere((s) => !s.isLoading && s.tabs.isNotEmpty);

    final collectionsBloc =
        CollectionsBloc(
          getCollectionsUseCase: GetCollectionsUseCase(collectionsRepo),
          saveCollectionsUseCase: SaveCollectionsUseCase(collectionsRepo),
          saveDebounce: const Duration(milliseconds: 5),
        )..add(
          const ReplaceCollections([
            CollectionNodeEntity(
              id: 'node1',
              name: 'GetUsers',
              isFolder: false,
              config: HttpRequestConfigEntity(id: 'node1'),
            ),
          ]),
        );
    await collectionsBloc.stream.first;

    final settingsSave = MockSaveSettingsUseCase();
    when(() => settingsSave(any())).thenAnswer((_) async {});

    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);
    addTearDown(tabsBloc.close);
    addTearDown(collectionsBloc.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: tabsBloc),
              BlocProvider.value(value: collectionsBloc),
              BlocProvider<HistoryBloc>(create: (_) => _FakeHistoryBloc()),
              BlocProvider<SettingsBloc>(
                create: (_) => SettingsBloc(
                  saveSettingsUseCase: settingsSave,
                  initialSettings: const SettingsEntity(),
                ),
              ),
            ],
            child: ResponseSection(
              tabId: 'tab1',
              responseController: controller,
              showMetadata: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (tabs: tabsBloc, collections: collectionsBloc);
  }

  testWidgets('hidden when the tab is not linked to a collection node', (
    tester,
  ) async {
    await pump(tester, _tab());
    await tester.tap(find.byKey(const ValueKey('response_more_actions')));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.bookmark_add_outlined), findsNothing);
  });

  group('save example destination', () {
    final field = find.byKey(const ValueKey('name_prompt_field'));
    final saveExample = find.byKey(const ValueKey('save_as_example_button'));

    Future<({TabsBloc tabs, CollectionsBloc collections})> open(
      WidgetTester tester, {
      bool prompt = true,
    }) async {
      final blocs = await pump(tester, _tab(collectionNodeId: 'node1'));
      await tester.tap(find.byKey(const ValueKey('response_more_actions')));
      await tester.pumpAndSettle();
      if (prompt) {
        await tester.tap(saveExample);
        await tester.pumpAndSettle();
        await tester.enterText(field, 'Pending');
        await tester.pump();
      }
      return blocs;
    }

    testWidgets('an open projection menu cannot follow a reopened tab', (
      tester,
    ) async {
      final (:tabs, collections: _) = await open(tester, prompt: false);
      final opening = tabs.state.openings['tab1'];
      final response = tabs.state.activeTab!.response;
      tabs
        ..add(const RemoveTab('tab1'))
        ..add(const ReopenClosedTab());
      await tester.pump();
      expect(tabs.state.openings['tab1'], isNot(same(opening)));
      expect(tabs.state.activeTab!.response, same(response));
      await tester.tap(
        find.byKey(const ValueKey('jsonpath_projection_button')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(JsonProjectionDialog), findsNothing);
    });

    for (final change in ['workspace round trip', 'path change', 'relink']) {
      testWidgets('the open menu expires after a $change', (tester) async {
        final (:collections, :tabs) = await open(tester, prompt: false);
        switch (change) {
          case 'workspace round trip':
            final tree = collections.state.collections;
            collections
              ..add(const ReplaceCollections([]))
              ..add(ReplaceCollections(tree));
          case 'path change':
            // The settings path can change before the workspace listener
            // delivers a fresh opening to the collections bloc.
            tester
                .element(find.byType(ResponseSection))
                .read<SettingsBloc>()
                .add(const UpdateWorkspacePath('/synthetic'));
          case 'relink':
            tabs.add(UpdateTab(_tab(collectionNodeId: 'other')));
        }
        await tester.pumpAndSettle();
        await tester.tap(saveExample);
        await tester.pumpAndSettle();
        expect(field, findsNothing);
        expect(find.textContaining('The collection changed.'), findsOneWidget);
        expect(collections.state.collections.single.examples, isEmpty);
      });
    }

    for (final change in [
      'workspace switch',
      'queued switch',
      'removed request',
      'folder replacement',
      'tab reopening',
      'relink',
    ]) {
      testWidgets('$change keeps the draft without saving', (tester) async {
        final (:collections, :tabs) = await open(tester);
        final tree = collections.state.collections;
        if (change == 'queued switch') {
          // Enqueue the replacement immediately before the keyboard submit
          // callback, with no microtask gap to update the UI first.
          final submit = tester.widget<TextField>(field).onSubmitted!;
          collections.add(ReplaceCollections(tree));
          submit('Pending');
        } else {
          switch (change) {
            case 'workspace switch':
              collections.add(ReplaceCollections(tree));
            case 'removed request':
              collections.add(const DeleteNode('node1'));
            case 'folder replacement':
              collections
                ..add(const DeleteNode('node1'))
                ..add(const AddFolder('Folder', id: 'node1'));
            case 'tab reopening':
              final opening = tabs.state.openings['tab1'];
              tabs
                ..add(const RemoveTab('tab1'))
                ..add(const ReopenClosedTab());
              await tester.pump();
              expect(tabs.state.activeTab?.collectionNodeId, 'node1');
              expect(tabs.state.openings['tab1'], isNot(same(opening)));
            case 'relink':
              tabs.add(UpdateTab(_tab(collectionNodeId: 'other')));
          }
          await tester.pumpAndSettle();
          await tester.tap(find.text('SAVE'));
        }
        await tester.pumpAndSettle();
        final expected = switch (change) {
          'removed request' => const <CollectionNodeEntity>[],
          'folder replacement' => const [
            CollectionNodeEntity(id: 'node1', name: 'Folder'),
          ],
          _ => tree,
        };
        expect(collections.state.collections, expected);
        expect(find.textContaining('Saved example'), findsNothing);
        expect(field.hitTestable(), findsOneWidget);
        expect(tester.widget<TextField>(field).controller!.text, 'Pending');
        expect(find.textContaining('wasn’t saved'), findsOneWidget);
        await tester.tap(find.text('CANCEL'));
        await tester.pumpAndSettle();
        expect(field, findsNothing);
        expect(collections.state.collections, expected);
      });
    }

    testWidgets('a later response leaves the capture at prompt time intact', (
      tester,
    ) async {
      final (:collections, :tabs) = await open(tester);
      final tab = tabs.state.activeTab!;
      tabs.add(
        UpdateTab(
          tab.copyWith(response: tab.response!.copyWithBody('{"next":true}')),
        ),
      );
      collections.add(const RenameNode('node1', 'Renamed'));
      await tester.pumpAndSettle();
      expect(tabs.state.activeTab!.response!.body, '{"next":true}');
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      final node = collections.state.collections.single;
      expect(node.name, 'Renamed');
      expect(node.examples.single.config.responseBody, '{"ok":true}');
      expect(find.text('Saved example "Pending"'), findsOneWidget);
      expect(field, findsNothing);
    });
  });

  testWidgets('captures the request+response as an example on confirm', (
    tester,
  ) async {
    final blocs = await pump(tester, _tab(collectionNodeId: 'node1'));

    await tester.tap(find.byKey(const ValueKey('response_more_actions')));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.bookmark_add_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.bookmark_add_outlined));
    await tester.pumpAndSettle();

    // The name prompt is shown pre-filled with a default; confirm it.
    expect(find.text('SAVE AS EXAMPLE'), findsOneWidget);
    await tester.tap(find.text('SAVE'));
    await tester.pumpAndSettle();

    final node = CollectionsTreeHelper.findNode(
      blocs.collections.state.collections,
      'node1',
    )!;
    expect(node.examples, hasLength(1));
    final example = node.examples.single;
    expect(example.config.statusCode, 200);
    expect(example.config.responseBody, '{"ok":true}');
    expect(example.config.responseHeaders, {
      'content-type': 'application/json',
    });
    expect(example.config.durationMs, 42);
  });
}
