// Widget tests for closePanelWithSavePrompt:
//   (a) no dirty tabs → confirm → RemovePanel dispatched
//   (b) dirty + "DISCARD ALL & CLOSE" → RemovePanel, no CollectionsBloc add
//   (c) dirty + "REVIEW & SAVE…" → save path → RemovePanel
//   (d) dirty + "REVIEW & SAVE…" → "CANCEL REVIEW" → no RemovePanel

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/tab_close_plan.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/panel_close_coordinator.dart';
import 'package:mocktail/mocktail.dart';

// ---------------------------------------------------------------------------
// Mocks / fakes
// ---------------------------------------------------------------------------

class MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class MockCollectionsBloc extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;

class _FakeTabsEvent extends Fake implements TabsEvent;

class _FakeCollectionsEvent extends Fake implements CollectionsEvent;

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

const String _panelId = 'p1';
const String _panel2Id = 'p2';

HttpRequestTabEntity _tab(String id, {String? nodeId, String? name}) =>
    HttpRequestTabEntity(
      tabId: id,
      collectionNodeId: nodeId,
      collectionName: name,
      config: HttpRequestConfigEntity(id: id),
    );

/// A [TabDirtyChecker] that delegates to a callback so each test controls the
/// dirty verdict per tab.
class _FakeDirtyChecker implements TabDirtyChecker {
  new({required this.isDirty});
  final bool Function(HttpRequestTabEntity) isDirty;

  @override
  bool call({
    required HttpRequestTabEntity tab,
    required Map<String, HttpRequestConfigEntity> savedConfigs,
  }) => isDirty(tab);
}

PanelEntity _panel(String id, List<HttpRequestTabEntity> tabs) => PanelEntity(
  id: id,
  name: 'Panel $id',
  tabs: tabs,
  activeTabId: tabs.first.tabId,
);

TabsState _state({
  required List<PanelEntity> panels,
  String activePanelId = _panelId,
}) => TabsState(
  panels: panels,
  activePanelId: activePanelId,
  tabs: panels.firstWhere((p) => p.id == activePanelId).tabs,
);

Widget _host(
  WidgetTester tester, {
  required MockTabsBloc tabsBloc,
  required MockCollectionsBloc collectionsBloc,
  required TabDirtyChecker dirtyChecker,
  required String panelId,
}) {
  return MaterialApp(
    theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
    home: Scaffold(
      body: MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<CollectionsBloc>.value(value: collectionsBloc),
          RepositoryProvider<TabDirtyChecker>.value(value: dirtyChecker),
        ],
        child: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              key: const ValueKey('close_panel_trigger'),
              onPressed: () => closePanelWithSavePrompt(context, panelId),
              child: const Text('Close Panel'),
            ),
          ),
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeTabsEvent());
    registerFallbackValue(_FakeCollectionsEvent());
  });

  late MockTabsBloc tabsBloc;
  late MockCollectionsBloc collectionsBloc;

  setUp(() {
    tabsBloc = MockTabsBloc();
    collectionsBloc = MockCollectionsBloc();
    when(() => tabsBloc.isClosed).thenReturn(false);
    when(() => collectionsBloc.isClosed).thenReturn(false);

    when(() => tabsBloc.add(any())).thenAnswer((call) {
      final event = call.positionalArguments.single;
      if (event is RemovePanel) event.accepted!.complete(true);
      if (event is PrepareTabSave && event.newLink == null) {
        event.ready.complete(tabsBloc.state.findTab(event.tabId)?.config);
      }
    });
    when(() => collectionsBloc.add(any())).thenReturn(null);
    when(() => collectionsBloc.confirmRequestSaves(any()))
        .thenAnswer((_) async => true);

    // CollectionsState with no nodes → configById is empty.
    when(() => collectionsBloc.state).thenReturn(CollectionsState());
  });

  void expectRemoval(PanelEntity panel) {
    final action =
        verify(() => tabsBloc.add(captureAny(that: isA<RemovePanel>())))
                .captured
                .single
            as RemovePanel;
    expect(action.panelId, panel.id);
    expect(action.origin, tabsBloc.state.panelOrigin(panel));
    expect(action.approval, TabClosePlan(panel));
  }

  // First inspect the queued draft. Only acceptance by the tree can link it.
  Future<HttpRequestTabEntity> acceptNew(
    WidgetTester tester,
    HttpRequestTabEntity current,
  ) async {
    final read =
        verify(() => tabsBloc.add(captureAny(that: isA<PrepareTabSave>())))
                .captured
                .single
            as PrepareTabSave;
    expect(read.tabId, current.tabId);
    expect(read.previousNodeId, current.collectionNodeId);
    expect(read.newLink, isNull);
    final create =
        verify(
              () => collectionsBloc.add(
                captureAny(that: isA<SaveRequestToCollection>()),
              ),
            ).captured.single
            as SaveRequestToCollection;
    if (current.collectionNodeId == null) {
      expect(create.config, current.config);
    } else {
      expect(create.config.id, isNot(current.config.id));
      expect(create.config.withId(current.config.id), current.config);
    }
    expect(create.canSave!(), isTrue);
    when(() => collectionsBloc.state).thenReturn(
      CollectionsState(
        collections: [
          CollectionNodeEntity(
            id: create.id!,
            name: create.name,
            isFolder: false,
            config: create.config,
          ),
        ],
      ),
    );
    create.accepted!.complete(true);
    await tester.pump();
    final save =
        verify(() => tabsBloc.add(captureAny(that: isA<PrepareTabSave>())))
                .captured
                .single
            as PrepareTabSave;
    expect(save.newLink?.nodeId, create.id);
    expect(save.canLink!(), isTrue);
    final saved = current.copyWith(
      config: create.config,
      collectionNodeId: create.id,
      collectionName: create.name,
    );
    final next = tabsBloc.state.withTab(saved, relinking: true);
    when(() => tabsBloc.state).thenReturn(next);
    save.ready.complete(create.config);
    await tester.pumpAndSettle();
    return saved;
  }

  group('close review stays tied to the approved requests', () {
    final first = _tab('first', nodeId: 'n1', name: 'First');
    final second = _tab('second', nodeId: 'n2', name: 'Second');
    final clean = _tab('clean');
    HttpRequestTabEntity edit(HttpRequestTabEntity tab) => tab.copyWith(
      config: tab.config.copyWith(body: 'Changed during review'),
    );

    void setPanel(List<HttpRequestTabEntity> rows) {
      when(() => tabsBloc.state).thenReturn(
        _state(
          panels: [
            _panel(_panelId, rows),
            _panel(_panel2Id, [_tab('other')]),
          ],
          activePanelId: _panel2Id,
        ),
      );
    }

    Future<void> open(
      WidgetTester tester,
      List<HttpRequestTabEntity> rows,
    ) async {
      setPanel(rows);
      await tester.pumpWidget(
        _host(
          tester,
          tabsBloc: tabsBloc,
          collectionsBloc: collectionsBloc,
          dirtyChecker: const TabDirtyChecker(),
          panelId: _panelId,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('close_panel_trigger')));
      await tester.pumpAndSettle();
    }

    Future<void> choose(WidgetTester tester, String action) async {
      await tester.tap(find.text(action).hitTestable());
      await tester.pumpAndSettle();
    }

    void expectStopped() {
      verifyNever(() => tabsBloc.add(any(that: isA<RemovePanel>())));
      expect(find.text('Tabs changed. Review before closing.'), findsOneWidget);
    }

    for (final review in [false, true]) {
      testWidgets(
        'Escape leaves the dirty panel open on a phone, review=$review',
        (tester) async {
          tester.view.physicalSize = const Size(390, 760);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await open(tester, [first, second]);
          if (review) await choose(tester, 'REVIEW & SAVE…');
          final discard = find.text(review ? 'DISCARD' : 'DISCARD ALL & CLOSE');
          expect(discard, findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(discard, findsNothing);
          expect(
            find.byKey(const ValueKey('close_panel_trigger')).hitTestable(),
            findsOneWidget,
          );
          verifyNever(() => tabsBloc.add(any()));
          verifyNever(() => collectionsBloc.add(any()));
        },
      );
    }

    testWidgets('a late discard after cancel cannot close the panel', (
      tester,
    ) async {
      await open(tester, [first]);
      final discard = tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'DISCARD ALL & CLOSE'),
          )
          .onPressed!;
      final cancel = tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'CANCEL'))
          .onPressed!;
      cancel();
      discard();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('close_panel_trigger')).hitTestable(),
        findsOneWidget,
      );
      verifyNever(() => tabsBloc.add(any()));
      verifyNever(() => collectionsBloc.add(any()));
    });

    testWidgets('a pristine panel acquires an edit before confirmation', (
      tester,
    ) async {
      await open(tester, [clean]);
      setPanel([edit(clean)]);
      await choose(tester, 'CLOSE');
      expectStopped();
    });

    testWidgets('a deleted baseline makes a previously clean tab dirty', (
      tester,
    ) async {
      when(() => collectionsBloc.state).thenReturn(
        CollectionsState(
          collections: [
            CollectionNodeEntity(
              id: 'n1',
              name: 'First',
              isFolder: false,
              config: first.config,
            ),
          ],
        ),
      );
      await open(tester, [first]);
      when(() => collectionsBloc.state).thenReturn(CollectionsState());
      await choose(tester, 'CLOSE');
      expectStopped();
    });

    testWidgets('discard all must not include a new tab', (tester) async {
      await open(tester, [first]);
      setPanel([first, second]);
      await choose(tester, 'DISCARD ALL & CLOSE');
      expectStopped();
    });

    testWidgets('the review summary cannot authorize a different target', (
      tester,
    ) async {
      await open(tester, [first]);
      setPanel([second]);
      await choose(tester, 'REVIEW & SAVE…');
      expect(find.text('DISCARD'), findsNothing);
      expectStopped();
    });

    testWidgets('discard cannot drop an edit made in an earlier step', (
      tester,
    ) async {
      await open(tester, [first, second]);
      await choose(tester, 'REVIEW & SAVE…');
      await choose(tester, 'DISCARD');
      setPanel([edit(first), second]);
      await choose(tester, 'DISCARD');
      expectStopped();
    });

    testWidgets('a new edit during a name prompt prevents the stale save', (
      tester,
    ) async {
      await open(tester, [first]);
      await choose(tester, 'REVIEW & SAVE…');
      await choose(tester, 'SAVE');
      expect(find.byKey(const ValueKey('name_prompt_field')), findsOneWidget);
      setPanel([edit(first)]);
      await choose(tester, 'SAVE');
      expectStopped();
      verifyNever(() => collectionsBloc.add(any()));
      verifyNever(() => tabsBloc.add(any(that: isA<PrepareTabSave>())));
    });

    testWidgets('cancel review stays quiet after a concurrent edit', (
      tester,
    ) async {
      await open(tester, [first]);
      await choose(tester, 'REVIEW & SAVE…');
      setPanel([edit(first)]);
      await choose(tester, 'CANCEL REVIEW');
      verifyNever(() => tabsBloc.add(any()));
      verifyNever(() => collectionsBloc.add(any()));
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a reviewed save becoming dirty again stops the close', (
      tester,
    ) async {
      final baseline = CollectionNodeEntity(
        id: 'n1',
        name: 'First',
        isFolder: false,
        config: first.config.copyWith(url: 'https://before.dev'),
      );
      var state = CollectionsState(collections: [baseline]);
      when(() => collectionsBloc.state).thenAnswer((_) => state);
      when(() => collectionsBloc.add(any(that: isA<UpdateNodeRequest>())))
          .thenAnswer((call) {
            final event = call.positionalArguments.single as UpdateNodeRequest;
            expect(event.id, 'n1');
            expect(event.config, first.config);
            state = CollectionsState(
              collections: [baseline.copyWith(config: first.config)],
            );
            event.accepted!.complete(true);
          });
      await open(tester, [first, second]);
      await choose(tester, 'REVIEW & SAVE…');
      await choose(tester, 'SAVE');
      expect(state.configById['n1'], first.config);
      // Another saved copy or a reload drops the earlier save.
      state = CollectionsState(collections: [baseline]);
      await choose(tester, 'DISCARD');
      expectStopped();
    });

    testWidgets('skip an already saved tab in the remaining review', (
      tester,
    ) async {
      await open(tester, [first, second]);
      await choose(tester, 'REVIEW & SAVE…');
      when(() => collectionsBloc.state).thenReturn(
        CollectionsState(
          collections: [
            CollectionNodeEntity(
              id: 'n2',
              name: 'Second',
              isFolder: false,
              config: second.config,
            ),
          ],
        ),
      );
      await choose(tester, 'DISCARD');
      expect(find.text('DISCARD'), findsNothing);
      expectRemoval(_panel(_panelId, [first, second]));
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('network progress, save and reorder keep review valid', (
      tester,
    ) async {
      await open(tester, [first, second]);
      await choose(tester, 'REVIEW & SAVE…');
      await choose(tester, 'SAVE');
      await choose(tester, 'SAVE');
      final saved = await acceptNew(tester, first);
      setPanel([
        second.copyWith(
          response: const HttpResponseEntity(
            statusCode: 200,
            body: 'Complete',
            headers: {},
            durationMs: 5,
          ),
        ),
        saved,
      ]);
      await choose(tester, 'DISCARD');
      verify(
        () => tabsBloc.add(
          any(
            that: isA<RemovePanel>().having((e) => e.panelId, 'id', _panelId),
          ),
        ),
      ).called(1);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  // (a) no dirty tabs --------------------------------------------------------
  testWidgets('no dirty tabs: confirm dialog → RemovePanel dispatched', (
    tester,
  ) async {
    final tab1 = _tab('t1');
    final p1 = _panel(_panelId, [tab1]);
    final p2 = _panel(_panel2Id, [_tab('t2')]);

    when(() => tabsBloc.state).thenReturn(_state(panels: [p1, p2]));

    final dirtyChecker = _FakeDirtyChecker(isDirty: (_) => false);

    await tester.pumpWidget(
      _host(
        tester,
        tabsBloc: tabsBloc,
        collectionsBloc: collectionsBloc,
        dirtyChecker: dirtyChecker,
        panelId: _panelId,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('close_panel_trigger')));
    await tester.pumpAndSettle();

    // ConfirmDialog is shown with CLOSE label.
    expect(find.text('CLOSE PANEL?'), findsOneWidget);
    expect(find.text('CLOSE'), findsOneWidget);

    await tester.tap(find.text('CLOSE'));
    await tester.pumpAndSettle();

    expectRemoval(p1);
    verifyNever(() => collectionsBloc.add(any()));
  });

  // (a) cancel on confirm dialog → no RemovePanel ---------------------------
  testWidgets('no dirty tabs: CANCEL on confirm → no RemovePanel', (
    tester,
  ) async {
    final p1 = _panel(_panelId, [_tab('t1')]);
    final p2 = _panel(_panel2Id, [_tab('t2')]);

    when(() => tabsBloc.state).thenReturn(_state(panels: [p1, p2]));

    final dirtyChecker = _FakeDirtyChecker(isDirty: (_) => false);

    await tester.pumpWidget(
      _host(
        tester,
        tabsBloc: tabsBloc,
        collectionsBloc: collectionsBloc,
        dirtyChecker: dirtyChecker,
        panelId: _panelId,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('close_panel_trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();

    verifyNever(() => tabsBloc.add(any(that: isA<RemovePanel>())));
  });

  // (b) dirty + DISCARD ALL & CLOSE ------------------------------------------
  testWidgets(
    'dirty tabs: DISCARD ALL & CLOSE → RemovePanel, no save dispatched',
    (tester) async {
      final tab1 = _tab('t1');
      final p1 = _panel(_panelId, [tab1]);
      final p2 = _panel(_panel2Id, [_tab('t2')]);

      when(() => tabsBloc.state).thenReturn(_state(panels: [p1, p2]));

      final dirtyChecker = _FakeDirtyChecker(isDirty: (_) => true);

      await tester.pumpWidget(
        _host(
          tester,
          tabsBloc: tabsBloc,
          collectionsBloc: collectionsBloc,
          dirtyChecker: dirtyChecker,
          panelId: _panelId,
        ),
      );

      await tester.tap(find.byKey(const ValueKey('close_panel_trigger')));
      await tester.pumpAndSettle();

      // Summary dialog appears.
      expect(find.text('DISCARD ALL & CLOSE'), findsOneWidget);
      expect(find.text('REVIEW & SAVE…'), findsOneWidget);

      await tester.tap(find.text('DISCARD ALL & CLOSE'));
      await tester.pumpAndSettle();

      expectRemoval(p1);
      verifyNever(() => collectionsBloc.add(any()));
    },
  );

  // (d) dirty + CANCEL from summary dialog → no RemovePanel -----------------
  testWidgets('dirty tabs: CANCEL on summary → no RemovePanel', (tester) async {
    final p1 = _panel(_panelId, [_tab('t1')]);
    final p2 = _panel(_panel2Id, [_tab('t2')]);

    when(() => tabsBloc.state).thenReturn(_state(panels: [p1, p2]));

    final dirtyChecker = _FakeDirtyChecker(isDirty: (_) => true);

    await tester.pumpWidget(
      _host(
        tester,
        tabsBloc: tabsBloc,
        collectionsBloc: collectionsBloc,
        dirtyChecker: dirtyChecker,
        panelId: _panelId,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('close_panel_trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();

    verifyNever(() => tabsBloc.add(any(that: isA<RemovePanel>())));
    verifyNever(() => collectionsBloc.add(any()));
  });

  // (c) dirty + REVIEW & SAVE → SAVE (linked) → RemovePanel ----------------
  testWidgets(
    'dirty + REVIEW & SAVE: save linked tab → RemovePanel after review',
    (tester) async {
      const nodeId = 'node-1';
      final tab1 = _tab('t1', nodeId: nodeId, name: 'My Request');

      // Add the node to CollectionsBloc state so findNode returns it.
      const savedNode = CollectionNodeEntity(
        id: nodeId,
        name: 'My Request',
        isFolder: false,
        config: HttpRequestConfigEntity(id: 'cfg-orig'),
      );
      var colState = CollectionsState(collections: const [savedNode]);
      when(() => collectionsBloc.state).thenAnswer((_) => colState);
      when(() => collectionsBloc.add(any(that: isA<UpdateNodeRequest>())))
          .thenAnswer((call) {
            final event = call.positionalArguments.single as UpdateNodeRequest;
            colState = CollectionsState(
              collections: [savedNode.copyWith(config: event.config)],
            );
            event.accepted!.complete(true);
          });

      final p1 = _panel(_panelId, [tab1]);
      final p2 = _panel(_panel2Id, [_tab('t2')]);
      when(() => tabsBloc.state).thenReturn(_state(panels: [p1, p2]));

      const dirtyChecker = TabDirtyChecker();

      await tester.pumpWidget(
        _host(
          tester,
          tabsBloc: tabsBloc,
          collectionsBloc: collectionsBloc,
          dirtyChecker: dirtyChecker,
          panelId: _panelId,
        ),
      );

      await tester.tap(find.byKey(const ValueKey('close_panel_trigger')));
      await tester.pumpAndSettle();

      // Summary dialog
      await tester.tap(find.text('REVIEW & SAVE…'));
      await tester.pumpAndSettle();

      // Per-tab dialog: title contains the tab's displayTitle
      expect(find.textContaining('My Request'), findsAtLeastNWidgets(1));
      expect(find.text('SAVE'), findsOneWidget);

      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();

      // UpdateNodeRequest dispatched
      verify(() => collectionsBloc.add(any(that: isA<UpdateNodeRequest>())))
          .called(1);

      // Panel closed
      expectRemoval(p1);
    },
  );

  // (c) dirty + REVIEW & SAVE → DISCARD → RemovePanel ----------------------
  testWidgets('dirty + REVIEW & SAVE: discard single dirty tab → RemovePanel', (
    tester,
  ) async {
    final tab1 = _tab('t1');
    final p1 = _panel(_panelId, [tab1]);
    final p2 = _panel(_panel2Id, [_tab('t2')]);
    when(() => tabsBloc.state).thenReturn(_state(panels: [p1, p2]));

    final dirtyChecker = _FakeDirtyChecker(isDirty: (_) => true);

    await tester.pumpWidget(
      _host(
        tester,
        tabsBloc: tabsBloc,
        collectionsBloc: collectionsBloc,
        dirtyChecker: dirtyChecker,
        panelId: _panelId,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('close_panel_trigger')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('REVIEW & SAVE…'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('DISCARD'));
    await tester.pumpAndSettle();

    verifyNever(() => collectionsBloc.add(any()));
    expectRemoval(p1);
  });

  // (d) dirty + REVIEW & SAVE → CANCEL REVIEW → no RemovePanel -------------
  testWidgets('dirty + REVIEW & SAVE: CANCEL REVIEW → panel not removed', (
    tester,
  ) async {
    final tab1 = _tab('t1');
    final p1 = _panel(_panelId, [tab1]);
    final p2 = _panel(_panel2Id, [_tab('t2')]);
    when(() => tabsBloc.state).thenReturn(_state(panels: [p1, p2]));

    final dirtyChecker = _FakeDirtyChecker(isDirty: (_) => true);

    await tester.pumpWidget(
      _host(
        tester,
        tabsBloc: tabsBloc,
        collectionsBloc: collectionsBloc,
        dirtyChecker: dirtyChecker,
        panelId: _panelId,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('close_panel_trigger')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('REVIEW & SAVE…'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('CANCEL REVIEW'));
    await tester.pumpAndSettle();

    verifyNever(() => tabsBloc.add(any(that: isA<RemovePanel>())));
    verifyNever(() => collectionsBloc.add(any()));
  });

  // bail: only one panel → no dialog shown ----------------------------------
  testWidgets('only one panel: bails silently without any dialog', (
    tester,
  ) async {
    final p1 = _panel(_panelId, [_tab('t1')]);
    when(() => tabsBloc.state).thenReturn(_state(panels: [p1]));

    final dirtyChecker = _FakeDirtyChecker(isDirty: (_) => false);

    await tester.pumpWidget(
      _host(
        tester,
        tabsBloc: tabsBloc,
        collectionsBloc: collectionsBloc,
        dirtyChecker: dirtyChecker,
        panelId: _panelId,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('close_panel_trigger')));
    await tester.pumpAndSettle();

    // No dialog
    expect(find.text('CLOSE PANEL?'), findsNothing);
    verifyNever(() => tabsBloc.add(any(that: isA<RemovePanel>())));
  });

  // bail: unknown panelId → no dialog shown ---------------------------------
  testWidgets('unknown panelId: bails silently', (tester) async {
    final p1 = _panel(_panelId, [_tab('t1')]);
    when(() => tabsBloc.state).thenReturn(_state(panels: [p1]));

    final dirtyChecker = _FakeDirtyChecker(isDirty: (_) => false);

    await tester.pumpWidget(
      _host(
        tester,
        tabsBloc: tabsBloc,
        collectionsBloc: collectionsBloc,
        dirtyChecker: dirtyChecker,
        panelId: 'does-not-exist',
      ),
    );

    await tester.tap(find.byKey(const ValueKey('close_panel_trigger')));
    await tester.pumpAndSettle();

    expect(find.text('CLOSE PANEL?'), findsNothing);
    verifyNever(() => tabsBloc.add(any(that: isA<RemovePanel>())));
  });

  // (new) unlinked tab: SAVE → CONFIRM name prompt → RemovePanel -----------
  testWidgets('dirty + REVIEW & SAVE: unlinked tab, confirm name prompt → '
      'PrepareTabSave + SaveRequestToCollection + RemovePanel', (tester) async {
    final tab1 = _tab('t1').copyWith(
      config: const HttpRequestConfigEntity(id: 't1', body: 'edit'),
    );
    final p1 = _panel(_panelId, [tab1]);
    final p2 = _panel(_panel2Id, [_tab('t2')]);
    when(() => tabsBloc.state).thenReturn(_state(panels: [p1, p2]));

    const dirtyChecker = TabDirtyChecker();

    await tester.pumpWidget(
      _host(
        tester,
        tabsBloc: tabsBloc,
        collectionsBloc: collectionsBloc,
        dirtyChecker: dirtyChecker,
        panelId: _panelId,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('close_panel_trigger')));
    await tester.pumpAndSettle();

    // Summary dialog → REVIEW & SAVE
    await tester.tap(find.text('REVIEW & SAVE…'));
    await tester.pumpAndSettle();

    // Per-tab dialog → SAVE
    await tester.tap(find.text('SAVE'));
    await tester.pumpAndSettle();

    // Name prompt appears — clear pre-filled text, enter a name, confirm
    expect(find.byKey(const ValueKey('name_prompt_field')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('name_prompt_field')),
      'My New Request',
    );
    await tester.tap(find.text('SAVE'));
    await tester.pumpAndSettle();

    final saved = await acceptNew(tester, tab1);
    expect(saved.collectionName, 'My New Request');
    expect(saved.config, tab1.config);

    // Panel must be closed
    expectRemoval(_panel(_panelId, [saved]));
  });

  // (new) unlinked tab: SAVE → CANCEL name prompt → panel stays ------------
  testWidgets('dirty + REVIEW & SAVE: unlinked tab, cancel name prompt → '
      'no SaveRequestToCollection and no RemovePanel', (tester) async {
    // Tab with no collectionNodeId (unlinked)
    final tab1 = _tab('t1');
    final p1 = _panel(_panelId, [tab1]);
    final p2 = _panel(_panel2Id, [_tab('t2')]);
    when(() => tabsBloc.state).thenReturn(_state(panels: [p1, p2]));

    final dirtyChecker = _FakeDirtyChecker(isDirty: (_) => true);

    await tester.pumpWidget(
      _host(
        tester,
        tabsBloc: tabsBloc,
        collectionsBloc: collectionsBloc,
        dirtyChecker: dirtyChecker,
        panelId: _panelId,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('close_panel_trigger')));
    await tester.pumpAndSettle();

    // Summary dialog → REVIEW & SAVE
    await tester.tap(find.text('REVIEW & SAVE…'));
    await tester.pumpAndSettle();

    // Per-tab dialog → SAVE
    await tester.tap(find.text('SAVE'));
    await tester.pumpAndSettle();

    // Name prompt appears — CANCEL it
    expect(find.byKey(const ValueKey('name_prompt_field')), findsOneWidget);
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();

    // No save dispatched to collectionsBloc
    verifyNever(
      () => collectionsBloc.add(any(that: isA<SaveRequestToCollection>())),
    );
    // Panel must NOT be closed
    verifyNever(() => tabsBloc.add(any(that: isA<RemovePanel>())));
  });

  testWidgets('a lost save target cannot close a replacement tab', (
    tester,
  ) async {
    final first = _tab('first', nodeId: 'deleted', name: 'Original');
    final other = _panel(_panel2Id, [_tab('other')]);
    void show(HttpRequestTabEntity tab) {
      when(() => tabsBloc.state).thenReturn(
        _state(
          panels: [
            _panel(_panelId, [tab]),
            other,
          ],
          activePanelId: _panel2Id,
        ),
      );
    }

    show(first);
    await tester.pumpWidget(
      _host(
        tester,
        tabsBloc: tabsBloc,
        collectionsBloc: collectionsBloc,
        dirtyChecker: const TabDirtyChecker(),
        panelId: _panelId,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('close_panel_trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('REVIEW & SAVE…').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('SAVE').hitTestable());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('name_prompt_field')), findsOneWidget);
    show(_tab('replacement'));
    await tester.tap(find.text('SAVE').hitTestable());
    await tester.pumpAndSettle();
    verifyNever(() => tabsBloc.add(any(that: isA<RemovePanel>())));
    verifyNever(() => tabsBloc.add(any(that: isA<PrepareTabSave>())));
    verifyNever(() => collectionsBloc.add(any()));
  });
}
