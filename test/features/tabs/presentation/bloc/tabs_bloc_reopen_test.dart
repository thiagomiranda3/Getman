// TabsBloc reopen-closed-tab tests (A2): every close path pushes onto the
// in-memory LIFO stack (max 10); ReopenClosedTab restores content (incl.
// response + time-travel history) into the original panel at the clamped
// original position — falling back to the active panel when the original
// panel is gone — and activates it. Harness mirrors tabs_bloc_panels_test.
import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsRepository extends Mock implements TabsRepository;

class MockSendRequestUseCase extends Mock implements SendRequestUseCase;

class _FakeConfig extends Fake implements HttpRequestConfigEntity;

class _FakePanel extends Fake implements PanelEntity;

void main() {
  late MockTabsRepository repository;
  late MockSendRequestUseCase sendRequestUseCase;

  setUpAll(() {
    registerFallbackValue(_FakeConfig());
    registerFallbackValue(_FakePanel());
    registerFallbackValue(
      const HttpRequestTabEntity(
        tabId: 'fallback',
        config: HttpRequestConfigEntity(id: 'fallback'),
      ),
    );
  });

  HttpRequestTabEntity tab(String id) => HttpRequestTabEntity(
    tabId: id,
    config: HttpRequestConfigEntity(id: id, url: 'https://$id.dev'),
  );

  const response = HttpResponseEntity(
    statusCode: 200,
    body: '{"ok":true}',
    headers: {'content-type': 'application/json'},
    durationMs: 12,
  );

  /// A tab carrying a response + one time-travel entry — reopen must restore
  /// BOTH (the whole entity round-trips, dirty edits included).
  HttpRequestTabEntity tabWithResponse(String id) => HttpRequestTabEntity(
    tabId: id,
    config: HttpRequestConfigEntity(id: id, url: 'https://$id.dev/edited'),
    response: response,
    responseHistory: const [
      ResponseHistoryEntry(id: 'h1', response: response, capturedAt: 1),
    ],
  );

  PanelEntity panel(String id, List<HttpRequestTabEntity> tabs) => PanelEntity(
    id: id,
    name: id,
    tabs: tabs,
    activeTabId: tabs.isEmpty ? '' : tabs.first.tabId,
  );

  TabsBloc buildBloc() {
    repository = MockTabsRepository();
    sendRequestUseCase = MockSendRequestUseCase();
    when(() => repository.putTab(any())).thenAnswer((_) async {});
    when(() => repository.deleteTabs(any())).thenAnswer((_) async {});
    when(() => repository.saveTabs(any())).thenAnswer((_) async {});
    when(() => repository.saveTabOrder(any())).thenAnswer((_) async {});
    when(() => repository.putPanel(any())).thenAnswer((_) async {});
    when(() => repository.putPanels(any())).thenAnswer((_) async {});
    when(() => repository.deletePanels(any())).thenAnswer((_) async {});
    when(() => repository.savePanelMeta(any(), any())).thenAnswer((_) async {});
    return TabsBloc(
      repository: repository,
      sendRequestUseCase: sendRequestUseCase,
    );
  }

  /// Bloc loaded with [panels] (first panel active unless [active] given).
  Future<TabsBloc> buildSeededBloc(
    List<PanelEntity> panels, {
    String? active,
  }) async {
    final bloc = buildBloc();
    when(() => repository.getPanels()).thenAnswer((_) async => panels);
    when(() => repository.getActivePanelId())
        .thenAnswer((_) async => active ?? panels.first.id);
    bloc.add(const LoadTabs());
    await bloc.stream.firstWhere((s) => !s.isLoading && s.panels.isNotEmpty);
    return bloc;
  }

  test(
    'a queued switch cannot select a later opening with the same ID',
    () async {
      final bloc = await buildSeededBloc([
        panel('panel', [tab('a'), tab('b')]),
      ]);
      addTearDown(bloc.close);
      final before = bloc.state.openings['b']!;
      final stale = ActivateTab('b', opening: before);
      bloc.add(const LoadTabs());
      await bloc.stream.firstWhere((s) => !s.isLoading);
      final current = bloc.state.openings['b']!;
      expect(current, isNot(same(before)));
      expect(stale, isNot(ActivateTab('b', opening: current)));
      bloc.add(stale);
      await pumpEventQueue();
      expect(bloc.state.activeTab!.tabId, 'a');
      bloc.add(ActivateTab('b', opening: current));
      await pumpEventQueue();
      expect(bloc.state.activeTab!.tabId, 'b');
    },
  );

  test(
    'button actions already queued belong to the same opening and pin',
    () async {
      final bloc = await buildSeededBloc([
        panel('p', [tab('a'), tab('b')]),
        panel('q', [tab('c')]),
      ]);
      addTearDown(bloc.close);
      void enqueue(TabActionOrigin origin) {
        bloc
          ..add(MoveTabToPanel('b', 'q', origin: origin))
          ..add(MoveTabToNewPanel('b', origin: origin))
          ..add(ToggleTabPin('b', origin: origin));
      }

      final earlier = bloc.state.actionOrigin(bloc.state.tabs.last);
      bloc.add(const LoadTabs());
      await bloc.stream.firstWhere((s) => !s.isLoading);
      final current = bloc.state.actionOrigin(bloc.state.tabs.last);
      expect(earlier, isNot(current));
      enqueue(earlier);
      await pumpEventQueue();
      expect(bloc.state.panels, hasLength(2));
      expect(bloc.state.tabs.last.tabId, 'b');
      expect(bloc.state.tabs.last.isPinned, isFalse);
      bloc.add(ToggleTabPin('b', origin: current));
      enqueue(current);
      await pumpEventQueue();
      expect(bloc.state.panels, hasLength(2));
      expect(bloc.state.tabs.first.tabId, 'b');
      expect(bloc.state.tabs.first.isPinned, isTrue);
      final pinned = bloc.state.actionOrigin(bloc.state.tabs.first);
      bloc.add(MoveTabToPanel('b', 'q', origin: pinned));
      await pumpEventQueue();
      expect(bloc.state.panels.last.tabs.first.tabId, 'b');
    },
  );

  test('pins stay first across reorder, bulk closes and reopen', () async {
    final bloc = await buildSeededBloc([
      panel('p', [tab('a'), tab('b'), tab('c')]),
    ]);
    addTearDown(bloc.close);
    bloc.add(const ToggleTabPin('c'));
    final pinned = await bloc.stream.first;
    expect(pinned.tabs.first.isPinned, isTrue);
    expect(pinned.activeIndex, 1);
    bloc
      ..add(const ReorderTabs(0, 2))
      ..add(const CloseOtherTabs('b'));
    final closed = await bloc.stream.first;
    expect(closed.tabs.map((t) => t.tabId), ['c', 'b']);
    bloc.add(const ReopenClosedTab());
    final restored = await bloc.stream.first;
    expect(restored.tabs.map((t) => t.tabId), ['c', 'a', 'b']);
    bloc.add(const CloseTabsToTheLeft('b'));
    expect((await bloc.stream.first).tabs.map((t) => t.tabId), ['c', 'b']);
    bloc.add(const ToggleTabPin('c'));
    expect((await bloc.stream.first).tabs.first.isPinned, isFalse);
  });

  test('split follows the focused side and collapses on close', () async {
    final bloc = await buildSeededBloc([
      panel('p', [tab('a'), tab('b'), tab('c')]),
    ]);
    addTearDown(bloc.close);
    bloc.add(const SetSplitView('b'));
    expect((await bloc.stream.first).splitRightId, 'b');
    bloc.add(const ActivateTab('b'));
    expect((await bloc.stream.first).activeIndex, 1);
    bloc.add(const ActivateTab('c'));
    final split = await bloc.stream.first;
    expect(split.splitLeftId, 'a');
    expect(split.splitRightId, 'c');
    bloc.add(const RemoveTab('a'));
    expect((await bloc.stream.first).isSplit, isFalse);
    expect(bloc.state.activePanel?.activeTabId, 'c');
  });

  group('ReopenClosedTab', () {
    Future<void> checkBulkOrder(
      List<HttpRequestTabEntity> original,
      TabsEvent close, {
      required List<String> kept,
      required List<String> reopened,
    }) async {
      final bloc = await buildSeededBloc([panel('p', original)]);
      addTearDown(bloc.close);
      bloc.add(close);
      expect((await bloc.stream.first).tabs.map((t) => t.tabId), kept);
      final visible = kept.toSet();
      for (final id in reopened) {
        bloc.add(const ReopenClosedTab());
        final state = await bloc.stream.first;
        visible.add(id);
        expect(state.activePanel?.activeTabId, id);
        expect(
          state.tabs,
          original.where((t) => visible.contains(t.tabId)),
          reason: 'visible order just after restoring $id',
        );
      }
      expect(bloc.canReopenClosedTab, isFalse);
    }

    test('restore every tab left of D before the surviving D and E', () async {
      await checkBulkOrder(
        [for (final id in 'ABCDE'.split('')) tab(id)],
        const CloseTabsToTheLeft('D'),
        kept: ['D', 'E'],
        reopened: ['C', 'B', 'A'],
      );
    });

    test('close others restores each side without moving the anchor', () async {
      await checkBulkOrder(
        [for (final id in 'ABCDE'.split('')) tab(id)],
        const CloseOtherTabs('C'),
        kept: ['C'],
        reopened: ['E', 'D', 'B', 'A'],
      );
    });

    test('close right restores the tail in place after a pin', () async {
      await checkBulkOrder(
        [
          tab('P').copyWith(isPinned: true),
          for (final id in 'ABCD'.split('')) tab(id),
        ],
        const CloseTabsToTheRight('A'),
        kept: ['P', 'A'],
        reopened: ['D', 'C', 'B'],
      );
    });

    test(
      'restore interleaved saved tabs between dirty edits after a pin',
      () async {
        final original = [
          tab('P').copyWith(isPinned: true),
          for (final id in 'ABCDE'.split(''))
            tab(id).copyWith(collectionNodeId: id),
        ];
        await checkBulkOrder(
          original,
          CloseSavedTabs(
            panelId: 'p',
            savedConfigs: {
              for (final id in ['A', 'C', 'E']) id: original.byId(id)!.config,
            },
          ),
          kept: ['P', 'B', 'D'],
          reopened: ['E', 'C', 'A'],
        );
      },
    );

    test('restore the most recent ten before a surviving anchor', () async {
      await checkBulkOrder(
        [for (var i = 0; i < 13; i++) tab('t$i')],
        const CloseTabsToTheLeft('t12'),
        kept: ['t12'],
        reopened: [for (var i = 11; i >= 2; i--) 't$i'],
      );
    });

    test(
      'restoring a removed panel keeps its pins and tab order together',
      () async {
        final original = [
          tab('P').copyWith(isPinned: true),
          tab('Q').copyWith(isPinned: true),
          for (final id in 'ABC'.split('')) tab(id),
        ];
        final bloc = await buildSeededBloc([
          panel('survivor', [tab('Z')]),
          panel('gone', original),
        ]);
        addTearDown(bloc.close);
        bloc.add(const RemovePanel('gone'));
        expect((await bloc.stream.first).tabs, [tab('Z')]);
        final restored = <HttpRequestTabEntity>[];
        for (final row in original.reversed) {
          bloc.add(const ReopenClosedTab());
          final state = await bloc.stream.first;
          restored.insert(0, row);
          expect(state.activePanelId, 'survivor');
          expect(state.activePanel?.activeTabId, row.tabId);
          expect(state.tabs, [...restored, tab('Z')]);
        }
      },
    );

    test(
      'canReopenClosedTab is false before any close; reopen is a no-op',
      () async {
        final bloc = await buildSeededBloc([
          panel('p1', [tab('t1')]),
        ]);
        addTearDown(bloc.close);

        expect(bloc.canReopenClosedTab, isFalse);
        bloc.add(const ReopenClosedTab());
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.tabs, hasLength(1));
      },
    );

    test(
      'reopening a pending repeat keeps the result and marks it cancelled',
      () async {
        final original = tabWithResponse('t');
        final bloc = await buildSeededBloc([
          panel('p', [original]),
        ]);
        addTearDown(bloc.close);
        final pending = Completer<HttpResponseEntity>();
        when(
          () => sendRequestUseCase(
            config: any(named: 'config'),
            envVars: any(named: 'envVars'),
            cancelHandle: any(named: 'cancelHandle'),
          ),
        ).thenAnswer((_) => pending.future);
        bloc.add(const SendRequest(tabId: 't'));
        await pumpEventQueue();
        expect(bloc.state.activeTab!.isSending, isTrue);
        bloc.add(const RemoveTab('t'));
        await pumpEventQueue();
        expect(bloc.state.tabs, isEmpty);
        bloc.add(const ReopenClosedTab());
        await pumpEventQueue();
        pending.complete(
          const HttpResponseEntity(
            statusCode: 202,
            body: 'late',
            durationMs: 2,
            headers: {},
          ),
        );
        await pumpEventQueue();
        final reopened = bloc.state.activeTab!;
        expect(reopened.response, original.response);
        expect(reopened.responseHistory, original.responseHistory);
        expect(reopened.isSending, isFalse);
        expect(reopened.scriptExecutionPhase, ScriptExecutionPhase.idle);
        expect(reopened.scriptExecutionResult?.cancelled, isTrue);
      },
    );

    test('close then reopen round-trips content, response, history, panel, '
        'and position — and activates the tab', () async {
      final closed = tabWithResponse('t2');
      final bloc = await buildSeededBloc([
        panel('p1', [tab('t1'), closed, tab('t3')]),
      ]);
      addTearDown(bloc.close);

      bloc.add(const RemoveTab('t2'));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      expect(bloc.canReopenClosedTab, isTrue);

      bloc.add(const ReopenClosedTab());
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      final restored = bloc.state.tabs[1];
      expect(restored, closed); // Equatable deep-equal: dirty config +
      // response + time-travel history all preserved
      expect(bloc.state.activeIndex, 1);
      expect(bloc.canReopenClosedTab, isFalse);
    });

    test('falls back to the active panel (clamped index) when the original '
        'panel is gone', () async {
      final bloc = await buildSeededBloc([
        panel('p1', [tab('t1')]),
        panel('p2', [tab('t2'), tab('t3')]),
      ]);
      addTearDown(bloc.close);

      bloc.add(const RemoveTab('t3')); // pushed with panelId p2, index 1
      await bloc.stream.firstWhere(
        (s) => s.panels.byId('p2')!.tabs.length == 1,
      );
      bloc.add(const RemovePanel('p2')); // p2 dies (t2 pushed too)
      await bloc.stream.firstWhere((s) => s.panels.length == 1);

      // Pop t2 (top of stack, from the panel close)…
      bloc.add(const ReopenClosedTab());
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      // …then t3: original panel p2 is gone → active panel p1, index clamped.
      bloc.add(const ReopenClosedTab());
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      expect(bloc.state.activePanelId, 'p1');
      expect(bloc.state.tabs.map((t) => t.tabId), contains('t3'));
    });

    test('CLOSE OTHERS pushes in visual order; two reopens rebuild the '
        'original strip order', () async {
      final bloc = await buildSeededBloc([
        panel('p1', [tab('t1'), tab('t2'), tab('t3')]),
      ]);
      addTearDown(bloc.close);

      bloc.add(const CloseOtherTabs('t2'));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      bloc.add(const ReopenClosedTab()); // pops t3 (rightmost pushed last)
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      bloc.add(const ReopenClosedTab()); // pops t1
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      expect(bloc.state.tabs.map((t) => t.tabId).toList(), [
        't1',
        't2',
        't3',
      ], reason: 'stored strip indices restore the original order');
    });

    test('stack keeps at most 10 — the oldest close is evicted', () async {
      final tabs = [for (var i = 1; i <= 11; i++) tab('t$i')];
      final bloc = await buildSeededBloc([panel('p1', tabs)]);
      addTearDown(bloc.close);

      for (var i = 1; i <= 11; i++) {
        bloc.add(RemoveTab('t$i'));
      }
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      for (var i = 0; i < 11; i++) {
        bloc.add(const ReopenClosedTab());
      }
      await bloc.stream.firstWhere((s) => s.tabs.length == 10);
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state.tabs, hasLength(10));
      expect(
        bloc.state.tabs.map((t) => t.tabId),
        isNot(contains('t1')),
        reason: 't1 was the oldest close — evicted at depth 10',
      );
      expect(bloc.canReopenClosedTab, isFalse);
    });

    for (final match in ['same panel', 'other panel', 'edited only']) {
      test(
        'opening a collection request picks the closest copy: $match',
        () async {
          const saved = HttpRequestConfigEntity(id: 'shared', body: 'saved');
          const exact = HttpRequestTabEntity(
            tabId: 'exact',
            config: saved,
            collectionNodeId: 'node',
          );
          final edited = exact.copyWith(
            tabId: 'edited',
            config: saved.copyWith(body: 'work in progress'),
          );
          final bloc = await buildSeededBloc([
            panel('p1', [
              tab('other'),
              edited,
              if (match == 'same panel') exact,
            ]),
            if (match == 'other panel') panel('p2', [exact]),
          ]);
          addTearDown(bloc.close);
          final before = [for (final panel in bloc.state.panels) ...panel.tabs];
          bloc.add(const AddTab(config: saved, collectionNodeId: 'node'));
          final selected = await bloc.stream.first;
          expect(selected.activeTab, match == 'edited only' ? edited : exact);
          expect([for (final panel in selected.panels) ...panel.tabs], before);
          verifyNever(() => repository.putTab(any()));
        },
      );
    }

    test(
      'reopening looks past a different draft of the same request',
      () async {
        HttpRequestTabEntity draft(String id, String body) =>
            HttpRequestTabEntity(
              tabId: id,
              config: HttpRequestConfigEntity(id: 'shared', body: body),
              collectionNodeId: 'node',
              collectionName: 'Search',
            );
        final different = draft('different', 'work in progress');
        final matching = draft('matching', 'same content');
        final closed = draft('closed', 'same content');
        final bloc = await buildSeededBloc([
          panel('p1', [different, matching, closed]),
        ]);
        addTearDown(bloc.close);
        bloc.add(const RemoveTab('closed'));
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);
        bloc.add(const ActivateTab('different'));
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.activeTab, different);
        bloc.add(const ReopenClosedTab());
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.tabs, [different, matching]);
        expect(bloc.state.activeTab, matching);
        expect(bloc.canReopenClosedTab, isFalse);
      },
    );

    test(
      'CLEAN reopen: reopening a linked tab whose node is already open '
      'elsewhere with the SAME config activates the existing tab instead '
      'of duplicating (FIX I5 — dedup still fires when nothing diverged)',
      () async {
        const linked = HttpRequestTabEntity(
          tabId: 'tL',
          config: HttpRequestConfigEntity(id: 'cfgL'),
          collectionNodeId: 'node1',
          collectionName: 'GetUsers',
        );
        final bloc = await buildSeededBloc([
          panel('p1', [tab('t1'), linked]),
        ]);
        addTearDown(bloc.close);

        bloc.add(const RemoveTab('tL'));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        // The user re-opens the SAME saved request from the tree meanwhile
        // — production always passes the node's own config (stable id), so
        // this carries the identical config the closed tab had.
        bloc.add(
          const AddTab(
            config: HttpRequestConfigEntity(id: 'cfgL'),
            collectionNodeId: 'node1',
            collectionName: 'GetUsers',
          ),
        );
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);

        bloc.add(const ReopenClosedTab());
        await Future<void>.delayed(Duration.zero);

        expect(
          bloc.state.tabs.where((t) => t.collectionNodeId == 'node1'),
          hasLength(1),
          reason: 'mirrors AddTab dedup — no duplicate linked tab',
        );
      },
    );

    test('DIRTY reopen: a DISCARDed dirty snapshot restores as its own tab '
        'instead of being silently swallowed by the clean tab reopened '
        'meanwhile (FIX I5)', () async {
      // Closed with edited (dirty) content — this is what DISCARD pushes.
      const dirty = HttpRequestTabEntity(
        tabId: 'tL',
        config: HttpRequestConfigEntity(id: 'cfgL', url: 'https://edited'),
        collectionNodeId: 'node1',
        collectionName: 'GetUsers',
      );
      final bloc = await buildSeededBloc([
        panel('p1', [tab('t1'), dirty]),
      ]);
      addTearDown(bloc.close);

      bloc.add(const RemoveTab('tL'));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      // The user re-opens the same node from the tree — clean, unedited
      // config (same id, but the ORIGINAL url, not the discarded edit).
      bloc.add(
        const AddTab(
          config: HttpRequestConfigEntity(id: 'cfgL'),
          collectionNodeId: 'node1',
          collectionName: 'GetUsers',
        ),
      );
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(const ReopenClosedTab());
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      final forNode = bloc.state.tabs.where(
        (t) => t.collectionNodeId == 'node1',
      );
      expect(
        forNode,
        hasLength(2),
        reason:
            'the dirty snapshot must restore as ITS OWN tab, not '
            'silently dedup into the clean one — that would destroy the '
            'discarded edit with no way to recover it',
      );
      expect(
        forNode.map((t) => t.config.url),
        containsAll(<String>['https://edited', '']),
        reason: 'both the dirty content and the clean tab must survive',
      );
    });
  });

  // The stack is intentionally NOT persisted (in-memory only, lost on quit —
  // session restore already covers restarts). No repository interaction may
  // store it.
  blocTest<TabsBloc, TabsState>(
    'closing a tab persists the deletion but never a closed-tab record',
    // Stubs live in `build:` (not `setUp:`): bloc_test runs setUp() before
    // build(), and buildBloc() reassigns `repository` to a fresh mock — a
    // setUp stub would land on the previous test's now-orphaned instance.
    build: () {
      final bloc = buildBloc();
      when(() => repository.getPanels()).thenAnswer(
        (_) async => [
          const PanelEntity(
            id: 'p1',
            name: 'p1',
            tabs: [
              HttpRequestTabEntity(
                tabId: 't1',
                config: HttpRequestConfigEntity(id: 't1'),
              ),
            ],
            activeTabId: 't1',
          ),
        ],
      );
      when(() => repository.getActivePanelId()).thenAnswer((_) async => 'p1');
      return bloc;
    },
    act: (b) async {
      b.add(const LoadTabs());
      await b.stream.firstWhere((s) => !s.isLoading);
      b.add(const RemoveTab('t1'));
    },
    verify: (_) {
      verify(() => repository.deleteTabs(['t1'])).called(1);
    },
  );
}
