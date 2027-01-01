// Widget tests for RevertTabButton (A4): visible only when the tab is dirty
// AND linked to an existing node; confirms before dispatching RevertTab;
// hides after the revert lands (config equals baseline again).
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/home/presentation/widgets/request_tab_menu.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/revert_tab_button.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../support/saved_collections_bloc.dart';

class MockTabsRepository extends Mock implements TabsRepository;

class MockSendRequestUseCase extends Mock implements SendRequestUseCase;

class MockCollectionsRepository extends Mock implements CollectionsRepository;

class _FakeConfig extends Fake implements HttpRequestConfigEntity;

class _FakePanel extends Fake implements PanelEntity;

const _saved = HttpRequestConfigEntity(id: 'cfg1', url: 'https://a.dev');
const _dirty = HttpRequestConfigEntity(id: 'cfg1', url: 'https://a.dev/EDIT');

HttpRequestTabEntity _tab(HttpRequestConfigEntity config, {String? nodeId}) =>
    HttpRequestTabEntity(
      tabId: 't1',
      config: config,
      collectionNodeId: nodeId,
      collectionName: nodeId == null ? null : 'A',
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
  });

  setUp(() {
    tabsRepo = MockTabsRepository();
    sendUseCase = MockSendRequestUseCase();
    collectionsRepo = MockCollectionsRepository();
    when(() => tabsRepo.putTab(any())).thenAnswer((_) async {});
    when(() => tabsRepo.deleteTabs(any())).thenAnswer((_) async {});
    when(() => tabsRepo.saveTabs(any())).thenAnswer((_) async {});
    when(() => tabsRepo.saveTabOrder(any())).thenAnswer((_) async {});
    when(() => tabsRepo.putPanel(any())).thenAnswer((_) async {});
    when(() => tabsRepo.deletePanels(any())).thenAnswer((_) async {});
    when(() => tabsRepo.savePanelMeta(any(), any())).thenAnswer((_) async {});
    when(() => collectionsRepo.getCollections())
        .thenAnswer((_) async => const []);
    when(() => collectionsRepo.saveCollections(any())).thenAnswer((_) async {});
  });

  Future<({TabsBloc tabs, CollectionsBloc collections})> pumpButton(
    WidgetTester tester,
    HttpRequestTabEntity tab, {
    List<CollectionNodeEntity> nodes = const [],
    bool inactive = false,
    CollectionsBloc? collections,
  }) async {
    when(() => tabsRepo.getPanels()).thenAnswer(
      (_) async => [
        PanelEntity(
          id: 'p1',
          name: 'Panel 1',
          tabs: [
            tab,
            if (inactive)
              const HttpRequestTabEntity(
                tabId: 'other',
                config: HttpRequestConfigEntity(id: 'other'),
              ),
          ],
          activeTabId: inactive ? 'other' : tab.tabId,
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
        collections ??
        (CollectionsBloc(
          getCollectionsUseCase: GetCollectionsUseCase(collectionsRepo),
          saveCollectionsUseCase: SaveCollectionsUseCase(collectionsRepo),
          saveDebounce: const Duration(milliseconds: 5),
        )..add(ReplaceCollections(nodes)));
    if (collections == null) await collectionsBloc.stream.first;

    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: tabsBloc),
              BlocProvider.value(value: collectionsBloc),
            ],
            child: const RevertTabButton(tabId: 't1', iconSize: 20, gap: 8),
          ),
        ),
      ),
    );
    await tester.pump();
    return (tabs: tabsBloc, collections: collectionsBloc);
  }

  const savedNode = CollectionNodeEntity(
    id: 'n1',
    name: 'A',
    isFolder: false,
    config: _saved,
  );

  Future<({TabsBloc tabs, CollectionsBloc collections})> openReview(
    WidgetTester tester, {
    bool menu = false,
    bool deferMenu = false,
    CollectionsBloc? collections,
  }) async {
    final blocs = await pumpButton(
      tester,
      _tab(_dirty, nodeId: 'n1'),
      nodes: const [savedNode],
      inactive: menu,
      collections: collections,
    );
    addTearDown(blocs.tabs.close);
    addTearDown(blocs.collections.close);
    if (menu) {
      showRequestTabMenu(
        tester.element(find.byType(RevertTabButton)),
        const Offset(50, 50),
        't1',
        () {},
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('tab_context_revert')),
      );
      await tester.pumpAndSettle();
      if (deferMenu) return blocs;
      await tester.tap(find.text(english.revertChanges).hitTestable());
    } else {
      await tester.tap(find.byKey(const ValueKey('revert_tab_button')));
    }
    await tester.pumpAndSettle();
    expect(find.text(english.discardQuestion), findsOneWidget);
    return blocs;
  }

  VoidCallback confirm(WidgetTester tester) => tester
      .widget<TextButton>(find.widgetWithText(TextButton, english.revert))
      .onPressed!;

  for (final menu in [false, true]) {
    testWidgets('revert applies a stable saved copy, menu $menu', (
      tester,
    ) async {
      final tree = SavedCollectionsBloc(
        CollectionsState(collections: const [savedNode]),
      );
      final (:tabs, collections: _) = await openReview(
        tester,
        menu: menu,
        collections: tree,
      );
      await tester.tap(find.widgetWithText(TextButton, english.revert));
      await tester.pumpAndSettle();
      expect(tabs.state.findTab('t1')!.config, _saved);
      expect(tabs.state.activeTab!.tabId, menu ? 'other' : 't1');
      expect(find.byType(SnackBar), findsNothing);
      await tabs.flushPendingSaves();
    });

    testWidgets('revert rejects a replaced baseline, menu $menu', (
      tester,
    ) async {
      final (:tabs, :collections) = await openReview(tester, menu: menu);
      final newer = _saved.copyWith(body: 'newer');
      collections.add(
        ReplaceCollections([
          savedNode.copyWith(config: newer),
        ], expected: collections.state.collections),
      );
      await tester.pump();
      expect(collections.state.configById['n1'], newer);
      await tester.tap(find.widgetWithText(TextButton, english.revert));
      await tester.pump();
      expect(tabs.state.findTab('t1')!.config, _dirty);
      await tester.pumpAndSettle();
      expect(find.text(english.revertChanged), findsOneWidget);
      expect(tabs.state.activeTab!.tabId, menu ? 'other' : 't1');
    });

    testWidgets('revert ignores a response and a rename, menu $menu', (
      tester,
    ) async {
      final (:tabs, :collections) = await openReview(tester, menu: menu);
      const result = HttpResponseEntity(
        statusCode: 201,
        body: 'created',
        headers: {},
        durationMs: 21,
      );
      const history = [
        ResponseHistoryEntry(id: 'h', response: result, capturedAt: 1),
      ];
      collections.add(const RenameNode('n1', 'Moved'));
      tabs.add(
        UpdateTab(
          tabs.state
              .findTab('t1')!
              .copyWith(response: result, responseHistory: history),
        ),
      );
      if (menu) {
        tabs
          ..add(const ActivateTab('t1'))
          ..add(const ActivateTab('other'));
      }
      await tester.pump();
      expect(tabs.state.findTab('t1')!.response, result);
      confirm(tester)();
      await tester.pump();
      final target = tabs.state.findTab('t1')!;
      expect(target.config, _saved);
      expect(target.response, same(result));
      expect(target.responseHistory, history);
      expect(tabs.state.activeTab!.tabId, menu ? 'other' : 't1');
      expect(find.byType(SnackBar), findsNothing);
      await tabs.flushPendingSaves();
      await collections.flushPendingSaves();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('revert refuses an update queued ahead of the action', (
    tester,
  ) async {
    final (:tabs, :collections) = await openReview(tester);
    final submit = confirm(tester);
    collections
      ..add(const RenameNode('n1', 'New name'))
      ..add(const ReplaceCollections([]));
    submit();
    await tester.pump();
    expect(tabs.state.activeTab!.config, _dirty);
    await tester.pumpAndSettle();
    expect(find.text(english.revertChanged), findsOneWidget);
  });

  for (final action in ['edit', 'undo', 'relink', 'reopen']) {
    testWidgets('revert refuses a queued $action', (tester) async {
      final (:tabs, collections: _) = await openReview(tester);
      final original = tabs.state.activeTab!;
      final newer = original.copyWith(
        config: original.config.copyWith(body: 'new'),
      );
      final relinked = original.copyWith(collectionNodeId: 'other');
      final submit = confirm(tester);
      switch (action) {
        case 'edit':
          tabs.add(UpdateTab(newer));
        case 'undo':
          tabs
            ..add(UpdateTab(newer))
            ..add(UpdateTab(original));
        case 'relink':
          tabs.add(UpdateTab(relinked));
        case 'reopen':
          tabs
            ..add(const RemoveTab('t1'))
            ..add(const ReopenClosedTab());
      }
      submit();
      await tester.pump();
      expect(
        tabs.state.activeTab!.config,
        action == 'edit' ? newer.config : _dirty,
      );
      expect(
        tabs.state.activeTab!.collectionNodeId,
        action == 'relink' ? 'other' : 'n1',
      );
      await tabs.flushPendingSaves();
      await tester.pumpAndSettle();
      expect(find.text(english.revertChanged), findsOneWidget);
    });
  }

  testWidgets('revert uses the version shown when opening the menu', (
    tester,
  ) async {
    final (:tabs, collections: _) = await openReview(
      tester,
      menu: true,
      deferMenu: true,
    );
    final newer = _dirty.copyWith(body: 'newer');
    tabs.add(UpdateTab(tabs.state.findTab('t1')!.copyWith(config: newer)));
    await tester.pump();
    await tester.tap(find.text(english.revertChanges).hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(english.discardQuestion), findsNothing);
    expect(find.text(english.revertChanged), findsOneWidget);
    expect(tabs.state.findTab('t1')!.config, newer);
    await tabs.flushPendingSaves();
  });

  testWidgets('revert cancellation remains quiet after a reload', (
    tester,
  ) async {
    final (:tabs, :collections) = await openReview(tester);
    collections.add(const ReplaceCollections([]));
    await tester.pump();
    await tester.tap(find.text(english.cancel));
    await tester.pumpAndSettle();
    expect(tabs.state.activeTab!.config, _dirty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('visible for a dirty linked tab', (tester) async {
    final blocs = await pumpButton(
      tester,
      _tab(_dirty, nodeId: 'n1'),
      nodes: const [savedNode],
    );
    addTearDown(blocs.tabs.close);
    addTearDown(blocs.collections.close);

    expect(find.byKey(const ValueKey('revert_tab_button')), findsOneWidget);
  });

  testWidgets('hidden for a CLEAN linked tab and for an UNLINKED tab', (
    tester,
  ) async {
    final clean = await pumpButton(
      tester,
      _tab(_saved, nodeId: 'n1'),
      nodes: const [savedNode],
    );
    addTearDown(clean.tabs.close);
    addTearDown(clean.collections.close);
    expect(
      find.byKey(const ValueKey('revert_tab_button')).hitTestable(),
      findsNothing,
    );

    final unlinked = await pumpButton(tester, _tab(_dirty));
    addTearDown(unlinked.tabs.close);
    addTearDown(unlinked.collections.close);
    expect(
      find.byKey(const ValueKey('revert_tab_button')).hitTestable(),
      findsNothing,
    );
  });

  testWidgets('tap → confirm → RevertTab restores baseline and the icon '
      'hides', (tester) async {
    final blocs = await pumpButton(
      tester,
      _tab(_dirty, nodeId: 'n1'),
      nodes: const [savedNode],
    );
    addTearDown(blocs.tabs.close);
    addTearDown(blocs.collections.close);

    await tester.tap(find.byKey(const ValueKey('revert_tab_button')));
    await tester.pumpAndSettle();
    expect(
      find.text('Discard unsaved changes to this request?'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(TextButton, 'REVERT'));
    await tester.pumpAndSettle();

    expect(blocs.tabs.state.tabs.first.config, _saved);
    expect(
      find.byKey(const ValueKey('revert_tab_button')).hitTestable(),
      findsNothing,
    );

    // RevertTab schedules TabsBloc's debounced save (10s); flush it so no
    // pending timer leaks past this test (url_bar_test precedent).
    await tester.pump(const Duration(seconds: 11));
  });
}
