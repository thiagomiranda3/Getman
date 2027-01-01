// Context-menu coverage for RequestTabChip — the Wave-3 entries (REOPEN
// CLOSED TAB / CLOSE SAVED TABS / REVERT CHANGES) and the action items
// (DUPLICATE / COPY URL / REOPEN CLOSED TAB / MOVE TO PANEL → NEW PANEL…) —
// split out of request_tab_chip_test.dart to keep that file's main() under
// the function_lines_of_code metric gate. Small helpers (mocks, tab
// factories, pumpTab, openContextMenu) are deliberately duplicated here
// rather than shared.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/home/presentation/widgets/request_tab_chip.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsRepository extends Mock implements TabsRepository;

class MockSendRequestUseCase extends Mock implements SendRequestUseCase;

class MockCollectionsRepository extends Mock implements CollectionsRepository;

class _FakeConfig extends Fake implements HttpRequestConfigEntity;

class _FakePanel extends Fake implements PanelEntity;

/// Stub the panel reads so [LoadTabs] surfaces [tab] in the active panel.
void _stubLoad(MockTabsRepository repo, HttpRequestTabEntity tab) {
  when(() => repo.getPanels()).thenAnswer(
    (_) async => [
      PanelEntity(
        id: 'p1',
        name: 'Panel 1',
        tabs: [tab],
        activeTabId: tab.tabId,
      ),
    ],
  );
  when(() => repo.getActivePanelId()).thenAnswer((_) async => 'p1');
}

HttpRequestTabEntity _linkedTab() => const HttpRequestTabEntity(
  tabId: 'tab1',
  config: HttpRequestConfigEntity(id: 'node1', url: 'https://api/users'),
  collectionName: 'GetUsers',
  collectionNodeId: 'node1',
);

HttpRequestTabEntity _emptyTab() => const HttpRequestTabEntity(
  tabId: 'tab2',
  config: HttpRequestConfigEntity(id: 'node2'),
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
    when(() => tabsRepo.saveTabs(any())).thenAnswer((_) async {});
    when(() => tabsRepo.putTab(any())).thenAnswer((_) async {});
    when(() => tabsRepo.deleteTabs(any())).thenAnswer((_) async {});
    when(() => tabsRepo.saveTabOrder(any())).thenAnswer((_) async {});
    when(() => tabsRepo.putPanel(any())).thenAnswer((_) async {});
    when(() => tabsRepo.putPanels(any())).thenAnswer((_) async {});
    when(() => tabsRepo.deletePanels(any())).thenAnswer((_) async {});
    when(() => tabsRepo.savePanelMeta(any(), any())).thenAnswer((_) async {});
    when(() => collectionsRepo.getCollections())
        .thenAnswer((_) async => const []);
    when(() => collectionsRepo.saveCollections(any())).thenAnswer((_) async {});
  });

  Future<TabsBloc> pumpTab(
    WidgetTester tester,
    HttpRequestTabEntity tab, {
    bool isActive = true,
    VoidCallback? onTap,
    Future<bool> Function()? onClose,
  }) async {
    _stubLoad(tabsRepo, tab);
    final tabsBloc = TabsBloc(
      repository: tabsRepo,
      sendRequestUseCase: sendUseCase,
    )..add(const LoadTabs());
    await tabsBloc.stream.firstWhere((s) => !s.isLoading && s.tabs.isNotEmpty);

    final collectionsBloc = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(collectionsRepo),
      saveCollectionsUseCase: SaveCollectionsUseCase(collectionsRepo),
      saveDebounce: const Duration(milliseconds: 5),
    )..add(const ReplaceCollections([]));
    await collectionsBloc.stream.first;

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
            ],
            child: RepositoryProvider<TabDirtyChecker>.value(
              value: const TabDirtyChecker(),
              // Centered so the screen's top-left corner (Offset.zero) is
              // OUTSIDE the tab — lets the pointer move on/off it to fire
              // MouseRegion onEnter/onExit.
              child: Center(
                child: RequestTabChip(
                  tabId: tab.tabId,
                  index: 0,
                  isActive: isActive,
                  onTap: onTap ?? () {},
                  onClose: onClose ?? () async => true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tabsBloc;
  }

  Future<void> openContextMenu(
    WidgetTester tester, {
    String title = 'GetUsers',
  }) async {
    await tester.tapAt(
      tester.getCenter(find.text(title)),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
  }

  group('Wave-3 context-menu entries', () {
    testWidgets('REOPEN CLOSED TAB is present and disabled when the stack is '
        'empty', (tester) async {
      await pumpTab(tester, _linkedTab());
      await openContextMenu(tester);

      expect(find.text('REOPEN CLOSED TAB'), findsOneWidget);
      final item = tester.widget<PopupMenuItem<VoidCallback>>(
        find.ancestor(
          of: find.text('REOPEN CLOSED TAB'),
          matching: find.byWidgetPredicate(
            (w) => w is PopupMenuItem<VoidCallback>,
          ),
        ),
      );
      expect(item.enabled, isFalse);
    });

    testWidgets(
      'CLOSE SAVED TABS dispatches CloseSavedTabs for the active panel — '
      'closes the clean tab onto the reopen stack and keeps the dirty one',
      (tester) async {
        // Two tabs in the SAME panel: `dirty` (_linkedTab, linked to node1
        // with no matching saved node → DIRTY) and `clean` (_emptyTab,
        // unlinked → matches the pristine default config → CLEAN). This is
        // discriminating: a single-dirty-tab panel passes
        // `hasLength(1)` whether CLOSE SAVED TABS actually ran, used the
        // wrong panelId, or was never dispatched at all — a second, closable
        // tab is required to prove the dispatch actually reached the bloc.
        final dirty = _linkedTab();
        final clean = _emptyTab();
        when(() => tabsRepo.getPanels()).thenAnswer(
          (_) async => [
            PanelEntity(
              id: 'p1',
              name: 'Panel 1',
              tabs: [dirty, clean],
              activeTabId: dirty.tabId,
            ),
          ],
        );
        when(() => tabsRepo.getActivePanelId()).thenAnswer((_) async => 'p1');

        final tabsBloc = TabsBloc(
          repository: tabsRepo,
          sendRequestUseCase: sendUseCase,
        )..add(const LoadTabs());
        await tabsBloc.stream.firstWhere(
          (s) => !s.isLoading && s.tabs.length == 2,
        );

        final collectionsBloc = CollectionsBloc(
          getCollectionsUseCase: GetCollectionsUseCase(collectionsRepo),
          saveCollectionsUseCase: SaveCollectionsUseCase(collectionsRepo),
          saveDebounce: const Duration(milliseconds: 5),
        )..add(const ReplaceCollections([]));
        await collectionsBloc.stream.first;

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
                ],
                child: RepositoryProvider<TabDirtyChecker>.value(
                  value: const TabDirtyChecker(),
                  child: Center(
                    child: RequestTabChip(
                      tabId: dirty.tabId,
                      index: 0,
                      isActive: true,
                      onTap: () {},
                      onClose: () async => true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await openContextMenu(tester);

        await tester.tap(find.text('CLOSE SAVED TABS'));
        await tester.pumpAndSettle();

        expect(tabsBloc.state.tabs.map((t) => t.tabId), [
          dirty.tabId,
        ], reason: 'the clean tab closed; the dirty tab was kept');
        expect(
          tabsBloc.canReopenClosedTab,
          isTrue,
          reason: 'the closed clean tab landed on the reopen stack',
        );
      },
    );

    testWidgets('CLOSE SAVED TABS keeps both blanks already queued', (
      tester,
    ) async {
      final tabs = await pumpTab(tester, _emptyTab());
      await openContextMenu(tester, title: 'NEW REQUEST');
      final item = tester.widget<PopupMenuItem<VoidCallback>>(
        find.byKey(const ValueKey('tab_context_close_saved')).hitTestable(),
      );
      // Only the second blank will be selected when the close arrives.
      tabs
        ..add(const AddTab())
        ..add(const AddTab());
      item.value!();
      await tester.pump();
      expect(tabs.state.tabs, hasLength(2));
      expect(tabs.state.activeTab, tabs.state.tabs.last);
      expect(tabs.state.tabs, isNot(contains(_emptyTab())));
      verify(() => tabsRepo.deleteTabs([_emptyTab().tabId])).called(1);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
    });

    testWidgets('REVERT CHANGES appears only for a DIRTY linked tab, confirms, '
        'and reverts', (tester) async {
      // Seed collections so the linked node exists with a DIFFERENT config →
      // dirty. The harness's collectionsBloc is reachable via the tree.
      const saved = HttpRequestConfigEntity(
        id: 'node1',
        url: 'https://api/users?orig=1',
      );
      await pumpTab(tester, _linkedTab()); // config url https://api/users
      final chipState = tester.state<State<RequestTabChip>>(
        find.byType(RequestTabChip),
      );
      chipState.context.read<CollectionsBloc>().add(
        const ReplaceCollections([
          CollectionNodeEntity(
            id: 'node1',
            name: 'GetUsers',
            isFolder: false,
            config: saved,
          ),
        ]),
      );
      await tester.pumpAndSettle();

      await openContextMenu(tester);
      expect(find.text('REVERT CHANGES'), findsOneWidget);

      await tester.tap(find.text('REVERT CHANGES'));
      await tester.pumpAndSettle();

      expect(
        find.text('Discard unsaved changes to this request?'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(TextButton, 'REVERT'));
      await tester.pumpAndSettle();

      final tabsBloc = chipState.context.read<TabsBloc>();
      expect(tabsBloc.state.tabs.first.config, saved);

      // RevertTab schedules TabsBloc's 10s save debounce; flush it so no
      // Timer is left pending when the test ends (mirrors url_bar_test.dart).
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('REVERT CHANGES is absent for a clean linked tab', (
      tester,
    ) async {
      await pumpTab(tester, _linkedTab());
      final chipState = tester.state<State<RequestTabChip>>(
        find.byType(RequestTabChip),
      );
      // Saved node config IDENTICAL to the tab's → clean.
      chipState.context.read<CollectionsBloc>().add(
        const ReplaceCollections([
          CollectionNodeEntity(
            id: 'node1',
            name: 'GetUsers',
            isFolder: false,
            config: HttpRequestConfigEntity(
              id: 'node1',
              url: 'https://api/users',
            ),
          ),
        ]),
      );
      await tester.pumpAndSettle();

      await openContextMenu(tester);
      expect(find.text('REVERT CHANGES'), findsNothing);
    });
  });

  group('context-menu actions', () {
    testWidgets('held menu selection cannot target a reopened tab', (
      tester,
    ) async {
      final tabs = await pumpTab(tester, _linkedTab());
      await openContextMenu(tester);
      tabs.add(const LoadTabs());
      await tester.pumpAndSettle();
      await tester.tap(find.text('DUPLICATE'));
      await tester.pumpAndSettle();
      expect(tabs.state.tabs, hasLength(1));
      expect(find.text('Tab duplicated'), findsNothing);
    });

    testWidgets('DUPLICATE dispatches DuplicateTab and shows a snackbar', (
      tester,
    ) async {
      final tabsBloc = await pumpTab(tester, _linkedTab());
      await openContextMenu(tester);

      await tester.tap(find.text('DUPLICATE'));
      await tester.pumpAndSettle();

      expect(tabsBloc.state.tabs, hasLength(2));
      expect(find.text('Tab duplicated'), findsOneWidget);

      // DuplicateTab schedules TabsBloc's save debounce; flush it.
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('COPY URL puts the tab URL on the clipboard', (tester) async {
      final clipboardLog = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') clipboardLog.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await pumpTab(tester, _linkedTab());
      await openContextMenu(tester);

      await tester.tap(find.text('COPY URL'));
      await tester.pumpAndSettle();

      expect(clipboardLog, hasLength(1));
      expect(
        (clipboardLog.single.arguments as Map<Object?, Object?>)['text'],
        'https://api/users',
      );
      expect(find.text('URL copied'), findsOneWidget);
    });

    testWidgets(
      'REOPEN CLOSED TAB is enabled after a close and restores the tab',
      (tester) async {
        final tabsBloc = await pumpTab(tester, _linkedTab());

        // Duplicate first so a close leaves the chip's own tab in place.
        await openContextMenu(tester);
        await tester.tap(find.text('DUPLICATE'));
        await tester.pumpAndSettle();
        expect(tabsBloc.state.tabs, hasLength(2));

        // Close the duplicate (clean? both are linked copies — close via
        // CLOSE OTHERS which prompts for the dirty duplicate).
        await openContextMenu(tester);
        await tester.tap(find.text('CLOSE OTHERS'));
        await tester.pumpAndSettle();
        // The duplicate is dirty (linked node1 has no saved config) → confirm.
        await tester.tap(find.text('CLOSE ANYWAY'));
        await tester.pumpAndSettle();
        expect(tabsBloc.state.tabs, hasLength(1));
        expect(tabsBloc.canReopenClosedTab, isTrue);

        await openContextMenu(tester);
        final item = tester.widget<PopupMenuItem<VoidCallback>>(
          find.ancestor(
            of: find.text('REOPEN CLOSED TAB'),
            matching: find.byWidgetPredicate(
              (w) => w is PopupMenuItem<VoidCallback>,
            ),
          ),
        );
        expect(item.enabled, isTrue);

        await tester.tap(find.text('REOPEN CLOSED TAB'));
        await tester.pumpAndSettle();

        expect(tabsBloc.state.tabs, hasLength(2));

        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets('MOVE TO PANEL → NEW PANEL… moves the tab into a fresh panel', (
      tester,
    ) async {
      final tab1 = _linkedTab();
      final tab2 = _emptyTab();
      when(() => tabsRepo.getPanels()).thenAnswer(
        (_) async => [
          PanelEntity(
            id: 'p1',
            name: 'Panel 1',
            tabs: [tab1],
            activeTabId: tab1.tabId,
          ),
          PanelEntity(
            id: 'p2',
            name: 'Panel 2',
            tabs: [tab2],
            activeTabId: tab2.tabId,
          ),
        ],
      );
      when(() => tabsRepo.getActivePanelId()).thenAnswer((_) async => 'p1');

      final tabsBloc = TabsBloc(
        repository: tabsRepo,
        sendRequestUseCase: sendUseCase,
      )..add(const LoadTabs());
      await tabsBloc.stream.firstWhere(
        (s) => !s.isLoading && s.tabs.isNotEmpty,
      );

      final collectionsBloc = CollectionsBloc(
        getCollectionsUseCase: GetCollectionsUseCase(collectionsRepo),
        saveCollectionsUseCase: SaveCollectionsUseCase(collectionsRepo),
        saveDebounce: const Duration(milliseconds: 5),
      )..add(const ReplaceCollections([]));
      await collectionsBloc.stream.first;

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
              ],
              child: RepositoryProvider<TabDirtyChecker>.value(
                value: const TabDirtyChecker(),
                child: Center(
                  child: RequestTabChip(
                    tabId: tab1.tabId,
                    index: 0,
                    isActive: true,
                    onTap: () {},
                    onClose: () async => true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await openContextMenu(tester);
      await tester.tap(find.byKey(const ValueKey('tab_context_move_to_panel')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('tab_move_to_new_panel')));
      await tester.pumpAndSettle();

      expect(tabsBloc.state.panels, hasLength(3));
      final newPanel = tabsBloc.state.panels.last;
      verify(() => tabsRepo.putPanels(any())).called(1);
      expect(newPanel.tabs.single.tabId, tab1.tabId);

      await tester.pump(const Duration(seconds: 11));
    });
  });
}
