// Save all handles each saved request once, even when reopening a discarded
// draft left several versions open. Exercise both keyboard shortcuts against
// live collection state so a second save sees the first one's changes.
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/home/presentation/widgets/main_screen_actions.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/save_all_coordinator.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:getman/main.dart' show buildAppShortcuts;
import 'package:mocktail/mocktail.dart';

class _MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc {
  @override
  void add(TabsEvent event) {
    if (event is PrepareSaveAll) {
      event.ready.complete(state.panels);
      return;
    }
    if (event is PrepareTabSave && event.newLink == null) {
      final tab = state.findTab(event.tabId);
      expect(tab?.collectionNodeId, event.previousNodeId);
      event.ready.complete(tab?.config);
      return;
    }
    super.add(event);
  }
}

class _MockCollectionsBloc extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;

class _FakeCollectionsEvent extends Fake implements CollectionsEvent;

class _Repository extends Mock implements CollectionsRepository;

Future<void> _saveShortcut(WidgetTester tester, {required bool all}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  if (all) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
  if (all) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pump();
}

void main() {
  const savedA = HttpRequestConfigEntity(id: 'ca', url: 'https://a.dev');
  const savedB = HttpRequestConfigEntity(id: 'cb', url: 'https://b.dev');
  const savedConfigs = <String, HttpRequestConfigEntity>{
    'na': savedA,
    'nb': savedB,
  };

  const linkedDirtyA = HttpRequestTabEntity(
    tabId: 't1',
    config: HttpRequestConfigEntity(id: 'ca', url: 'https://a.dev/EDIT'),
    collectionNodeId: 'na',
  );
  const linkedCleanB = HttpRequestTabEntity(
    tabId: 't2',
    config: savedB,
    collectionNodeId: 'nb',
  );
  const linkedDirtyB = HttpRequestTabEntity(
    tabId: 't3',
    config: HttpRequestConfigEntity(id: 'cb', url: 'https://b.dev/EDIT'),
    collectionNodeId: 'nb',
  );
  const unlinkedDirty = HttpRequestTabEntity(
    tabId: 't4',
    config: HttpRequestConfigEntity(id: 't4', url: 'https://scratch.dev'),
  );
  const unlinkedPristine = HttpRequestTabEntity(
    tabId: 't5',
    config: HttpRequestConfigEntity(id: 't5'),
  );
  // Linked to a node that no longer exists → dirty but unsaveable in bulk.
  const staleLinked = HttpRequestTabEntity(
    tabId: 't6',
    config: HttpRequestConfigEntity(id: 'cz', url: 'https://z.dev'),
    collectionNodeId: 'gone',
  );

  group('planSaveAllTabs', () {
    test('saves equivalent copies once and skips all divergent copies even '
        'when later tabs repeat the first version', () {
      final duplicate = HttpRequestTabEntity(
        tabId: 'other-a',
        config: linkedDirtyA.config.copyWith(),
        collectionNodeId: 'na',
        isPinned: true,
      );
      final edited = HttpRequestTabEntity(
        tabId: 'other-b',
        config: linkedDirtyB.config.copyWith(method: 'POST'),
        collectionNodeId: 'nb',
      );
      final plan = planSaveAllTabs(
        panels: [
          const PanelEntity(
            id: 'p1',
            name: 'P1',
            tabs: [linkedDirtyA, linkedDirtyB, staleLinked],
            activeTabId: 't1',
          ),
          PanelEntity(
            id: 'p2',
            name: 'P2',
            tabs: [
              edited,
              duplicate,
              unlinkedDirty,
              HttpRequestTabEntity(
                tabId: 'third-b',
                config: linkedDirtyB.config,
                collectionNodeId: 'nb',
              ),
            ],
            activeTabId: 'other-b',
          ),
        ],
        savedConfigs: savedConfigs,
      );
      expect(plan.toSave, [(nodeId: 'na', config: linkedDirtyA.config)]);
      expect(plan.skippedCount, 2);
      expect(plan.hasConflicts, isTrue);
    });

    test('picks dirty linked tabs across ALL panels; skips dirty unlinked '
        'and stale-linked; ignores clean tabs', () {
      const panels = [
        PanelEntity(
          id: 'p1',
          name: 'P1',
          tabs: [linkedDirtyA, unlinkedDirty],
          activeTabId: 't1',
        ),
        PanelEntity(
          id: 'p2',
          name: 'P2',
          tabs: [linkedDirtyB, unlinkedPristine, staleLinked],
          activeTabId: 't3',
        ),
      ];

      final plan = planSaveAllTabs(panels: panels, savedConfigs: savedConfigs);

      expect(plan.toSave.map((e) => e.nodeId).toList(), [
        'na',
        'nb',
      ], reason: 'one save per dirty linked request, panel order');
      expect(plan.toSave.first.config.url, 'https://a.dev/EDIT');
      expect(plan.skippedCount, 2, reason: 'unlinkedDirty + staleLinked');
      expect(plan.hasConflicts, isFalse);
    });

    test('no dirty tabs → empty plan', () {
      const panels = [
        PanelEntity(
          id: 'p1',
          name: 'P1',
          tabs: [linkedCleanB, unlinkedPristine],
          activeTabId: 't2',
        ),
      ];
      final plan = planSaveAllTabs(panels: panels, savedConfigs: savedConfigs);
      expect(plan.toSave, isEmpty);
      expect(plan.skippedCount, 0);
    });
  });

  group('saveAllSnackBarMessage', () {
    test('conflicts give a next step even when nothing else was saved', () {
      for (final (language, message) in [
        ('en', 'Conflicting versions skipped. Save the tab you want.'),
        ('pt', 'Versões diferentes ignoradas. Salve a aba desejada.'),
        (
          'es',
          'Se omitieron versiones distintas. Guarda la pestaña que prefieras.',
        ),
      ]) {
        expect(
          saveAllSnackBarMessage(
            savedCount: 0,
            skippedCount: 0,
            hasConflicts: true,
            localizations: lookupAppLocalizations(Locale(language)),
          ),
          message,
        );
      }
    });

    test('spec strings', () {
      expect(
        saveAllSnackBarMessage(savedCount: 4, skippedCount: 2),
        'Saved 4 requests · 2 unlinked tabs skipped',
      );
      expect(
        saveAllSnackBarMessage(savedCount: 1, skippedCount: 0),
        'Saved 1 request',
      );
      expect(
        saveAllSnackBarMessage(savedCount: 2, skippedCount: 1),
        'Saved 2 requests · 1 unlinked tab skipped',
      );
      expect(
        saveAllSnackBarMessage(savedCount: 0, skippedCount: 0),
        'Nothing to save',
      );
      expect(
        saveAllSnackBarMessage(savedCount: 0, skippedCount: 2),
        'Nothing to save · 2 unlinked tabs skipped',
      );
    });
  });

  group('saveAllTabs (widget)', () {
    setUpAll(() {
      registerFallbackValue(_FakeCollectionsEvent());
      registerFallbackValue(const LoadTabs());
      registerFallbackValue(const HttpRequestConfigEntity(id: 'fallback'));
    });

    testWidgets('repeated Cmd+Alt+S preserves conflicting versions across '
        'panels and Cmd+S saves only the active version', (tester) async {
      final repo = _Repository();
      when(repo.getCollections).thenAnswer(
        (_) async => const [
          CollectionNodeEntity(
            id: 'na',
            name: 'A',
            config: savedA,
            isFolder: false,
          ),
          CollectionNodeEntity(
            id: 'nb',
            name: 'B',
            config: savedB,
            isFolder: false,
          ),
        ],
      );
      when(() => repo.saveCollections(any())).thenAnswer((_) async {});
      final collections = CollectionsBloc(
        getCollectionsUseCase: GetCollectionsUseCase(repo),
        saveCollectionsUseCase: SaveCollectionsUseCase(repo),
        saveDebounce: Duration.zero,
      )..add(const LoadCollections());
      addTearDown(collections.close);
      final tabs = _MockTabsBloc();
      when(() => tabs.isClosed).thenReturn(false);
      when(() => tabs.state).thenReturn(
        const TabsState().withPanels(const [
          PanelEntity(
            id: 'p1',
            name: 'P1',
            tabs: [linkedDirtyA, linkedCleanB, unlinkedDirty],
            activeTabId: 't1',
          ),
          PanelEntity(
            id: 'p2',
            name: 'P2',
            tabs: [linkedDirtyB],
            activeTabId: 't3',
          ),
        ], 'p2'),
      );
      await tester.pumpWidget(
        Shortcuts(
          shortcuts: buildAppShortcuts(useMeta: true),
          child: MaterialApp(
            theme: resolveTheme('brutalist')(
              Brightness.light,
              isCompact: false,
            ),
            home: Scaffold(
              body: MultiBlocProvider(
                providers: [
                  BlocProvider<TabsBloc>.value(value: tabs),
                  BlocProvider<CollectionsBloc>.value(value: collections),
                  RepositoryProvider<TabDirtyChecker>.value(
                    value: const TabDirtyChecker(),
                  ),
                ],
                child: const MainScreenActions(child: SizedBox.expand()),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(collections.state.configById, savedConfigs);

      for (var i = 0; i < 2; i++) {
        await _saveShortcut(tester, all: true);
        expect(collections.state.configById, {
          'na': linkedDirtyA.config,
          'nb': savedB,
        });
        expect(find.byType(Dialog), findsNothing);
        expect(find.textContaining('1 unlinked tab skipped'), findsOneWidget);
        expect(find.textContaining('Save the tab you want'), findsOneWidget);
      }
      await _saveShortcut(tester, all: false);
      expect(collections.state.configById['nb'], linkedDirtyB.config);
      await _saveShortcut(tester, all: true);
      expect(collections.state.configById['nb'], linkedDirtyB.config);
      verifyNever(() => tabs.add(any()));
    });

    testWidgets(
      'dispatches one UpdateNodeRequest per dirty linked tab and shows the '
      'count snackbar',
      (tester) async {
        final tabsBloc = _MockTabsBloc();
        final collectionsBloc = _MockCollectionsBloc();
        when(() => collectionsBloc.add(any())).thenReturn(null);
        when(() => collectionsBloc.isClosed).thenReturn(false);
        when(() => collectionsBloc.confirmRequestSaves({'na'}))
            .thenAnswer((_) async => true);

        // 'na' and 'nb' are real saved nodes; configById derives from these.
        when(() => collectionsBloc.state).thenReturn(
          CollectionsState(
            collections: const [
              CollectionNodeEntity(id: 'na', name: 'A', config: savedA),
              CollectionNodeEntity(id: 'nb', name: 'B', config: savedB),
            ],
          ),
        );

        const panel = PanelEntity(
          id: 'p1',
          name: 'P1',
          tabs: [linkedDirtyA, linkedCleanB, unlinkedDirty],
          activeTabId: 't1',
        );
        when(() => tabsBloc.state).thenReturn(
          const TabsState(
            panels: [panel],
            activePanelId: 'p1',
            tabs: [linkedDirtyA, linkedCleanB, unlinkedDirty],
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: resolveTheme('brutalist')(
              Brightness.light,
              isCompact: false,
            ),
            home: Scaffold(
              body: MultiBlocProvider(
                providers: [
                  BlocProvider<TabsBloc>.value(value: tabsBloc),
                  BlocProvider<CollectionsBloc>.value(value: collectionsBloc),
                  RepositoryProvider<TabDirtyChecker>.value(
                    value: const TabDirtyChecker(),
                  ),
                ],
                child: Builder(
                  builder: (context) => Center(
                    child: ElevatedButton(
                      key: const ValueKey('save_all_trigger'),
                      onPressed: () => saveAllTabs(context),
                      child: const Text('Save All'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('save_all_trigger')));
        await tester.pump();

        // Dispatches for the dirty linked tab ('na') — not the clean linked
        // tab ('nb') or the dirty unlinked tab; the snackbar's "1 request ·
        // 1 skipped" (asserted below) corroborates no other dispatch fired.
        final update =
            verify(() => collectionsBloc.add(captureAny())).captured.single
                as UpdateNodeRequest;
        expect(update.id, 'na');
        expect(update.config, linkedDirtyA.config);
        expect(find.byType(SnackBar), findsNothing);
        when(() => collectionsBloc.state).thenReturn(
          CollectionsState(
            collections: [
              CollectionNodeEntity(id: 'na', name: 'A', config: update.config),
              const CollectionNodeEntity(id: 'nb', name: 'B', config: savedB),
            ],
          ),
        );
        update.accepted!.complete(true);
        await tester.pump();

        expect(
          find.text('Saved 1 request · 1 unlinked tab skipped'),
          findsOneWidget,
        );
      },
    );
  });
}
