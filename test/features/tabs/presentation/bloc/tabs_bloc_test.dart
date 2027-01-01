import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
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

/// Records errors reported to `Bloc.observer.onError` so a test can assert an
/// event handler did NOT throw (e.g. a stale reorder must early-return, not
/// RangeError against a concurrently-shrunk list).
class _RecordingBlocObserver extends BlocObserver {
  final List<Object> errors = <Object>[];

  @override
  void onError(BlocBase<dynamic> bloc, Object error, StackTrace stackTrace) {
    errors.add(error);
    super.onError(bloc, error, stackTrace);
  }
}

void main() {
  late MockTabsRepository repository;
  late MockSendRequestUseCase sendRequestUseCase;
  late TabsBloc bloc;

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

  setUp(() {
    repository = MockTabsRepository();
    sendRequestUseCase = MockSendRequestUseCase();
    when(() => repository.saveTabs(any())).thenAnswer((_) async {});
    when(() => repository.putTab(any())).thenAnswer((_) async {});
    when(() => repository.deleteTabs(any())).thenAnswer((_) async {});
    when(() => repository.saveTabOrder(any())).thenAnswer((_) async {});
    // Panel-aware persistence stubs (Task 4): the bloc now reads/writes panels.
    when(() => repository.getPanels()).thenAnswer((_) async => <PanelEntity>[]);
    when(() => repository.getActivePanelId()).thenAnswer((_) async => null);
    when(() => repository.putPanel(any())).thenAnswer((_) async {});
    when(() => repository.deletePanels(any())).thenAnswer((_) async {});
    when(() => repository.savePanelMeta(any(), any())).thenAnswer((_) async {});
    bloc = TabsBloc(
      repository: repository,
      sendRequestUseCase: sendRequestUseCase,
    );
  });

  tearDown(() => bloc.close());

  HttpRequestTabEntity tab(String id, {bool isSending = false}) =>
      HttpRequestTabEntity(
        tabId: id,
        isSending: isSending,
        config: HttpRequestConfigEntity(id: id, url: 'https://$id.dev'),
      );

  Matcher hasTabId(String id) =>
      isA<HttpRequestTabEntity>().having((t) => t.tabId, 'tabId', id);

  Matcher hasPanelTabIds(List<String> ids) => isA<PanelEntity>().having(
    (p) => p.tabs.map((t) => t.tabId).toList(),
    'tab ids',
    ids,
  );

  /// Seed the bloc with [tabs] as the active panel ("p1") and drive a load.
  ///
  /// An empty list mirrors a true first run (no persisted panels), so the bloc
  /// seeds its own "Panel 1" with the sample request.
  Future<void> loadWith(List<HttpRequestTabEntity> tabs) async {
    if (tabs.isEmpty) {
      when(() => repository.getPanels())
          .thenAnswer((_) async => <PanelEntity>[]);
      when(() => repository.getActivePanelId()).thenAnswer((_) async => null);
    } else {
      final panel = PanelEntity(
        id: 'p1',
        name: 'Panel 1',
        tabs: tabs,
        activeTabId: tabs.first.tabId,
      );
      when(() => repository.getPanels()).thenAnswer((_) async => [panel]);
      when(() => repository.getActivePanelId()).thenAnswer((_) async => 'p1');
    }
    bloc.add(const LoadTabs());
    await expectLater(
      bloc.stream,
      emitsThrough(predicate<TabsState>((s) => !s.isLoading)),
    );
  }

  void stubSend(Future<HttpResponseEntity> Function() answer) {
    when(
      () => sendRequestUseCase.call(
        config: any(named: 'config'),
        envVars: any(named: 'envVars'),
        cancelHandle: any(named: 'cancelHandle'),
      ),
    ).thenAnswer((_) => answer());
  }

  test('an edit and Undo queued before paste invalidate its target', () async {
    final before = tab('before');
    await loadWith([before]);
    final target = bloc.state.activeDraft!;
    final applied = Completer<bool>();
    bloc
      ..add(EditTabText(before.tabId, TabTextField.body, 'draft'))
      ..add(EditTabText(before.tabId, TabTextField.body, before.config.body))
      ..add(
        ApplySmartPaste(target, before.config.copyWith(body: 'old'), applied),
      );
    expect(await applied.future, isFalse);
    expect(bloc.state.activeTab!.config, before.config);
    expect(bloc.state.activeTab!.requestRevision, 2);
  });

  test('paste preserves a fresh response on the same draft', () async {
    final before = tab('before');
    await loadWith([before]);
    final target = bloc.state.activeDraft!;
    const response = HttpResponseEntity(
      statusCode: 200,
      body: 'fresh',
      headers: {},
      durationMs: 5,
    );
    stubSend(() async => response);
    bloc.add(SendRequest(tabId: before.tabId));
    await bloc.stream.firstWhere((s) => s.activeTab!.response != null);
    final applied = Completer<bool>();
    final updated = before.config.copyWith(body: 'new');
    bloc.add(ApplySmartPaste(target, updated, applied));
    expect(await applied.future, isTrue);
    expect(bloc.state.activeTab!.config, updated);
    expect(bloc.state.activeTab!.response, response);
    expect(bloc.state.activeTab!.editedSinceResponse, isTrue);
  });

  test('script edits revert, duplicate, reopen and flush on exit', () async {
    const savedScripts = RequestScripts(
      preRequest: 'saved();',
      postResponse: 'after();',
      postResponseEnabled: false,
    );
    const saved = HttpRequestConfigEntity(id: 'config', scripts: savedScripts);
    const original = HttpRequestTabEntity(
      tabId: 'script-tab',
      config: saved,
      collectionNodeId: 'node',
    );
    await loadWith([original]);
    final edited = original.copyWith(
      config: saved.copyWith(
        scripts: savedScripts.copyWith(preRequest: 'edited();'),
      ),
    );
    bloc.add(UpdateTab(edited));
    await bloc.stream.first;
    expect(bloc.state.tabs.single.config.scripts.preRequest, 'edited();');
    final accepted = Completer<bool>();
    bloc.add(
      RevertTab(
        target: bloc.openRevision(bloc.state.tabs.single),
        savedConfig: saved,
        readSaved: (_) => saved,
        accepted: accepted,
      ),
    );
    expect(await accepted.future, isTrue);
    expect(bloc.state.tabs.single.config.scripts, savedScripts);
    bloc.add(const DuplicateTab('script-tab'));
    await bloc.stream.first;
    final duplicate = bloc.state.tabs.last;
    expect(duplicate.config.id, isNot(saved.id));
    expect(duplicate.config.scripts, savedScripts);
    bloc.add(RemoveTab(duplicate.tabId));
    await bloc.stream.first;
    bloc.add(const ReopenClosedTab());
    await bloc.stream.first;
    expect(bloc.state.tabs.last.config.scripts, savedScripts);
    clearInteractions(repository);
    bloc.add(UpdateTab(bloc.state.tabs.first.copyWith(config: edited.config)));
    await bloc.stream.first;
    await bloc.close();
    final written = verify(() => repository.putTab(captureAny())).captured
        .cast<HttpRequestTabEntity>();
    expect(
      written.any(
        (tab) =>
            tab.tabId == 'script-tab' &&
            tab.config.scripts.preRequest == 'edited();',
      ),
      isTrue,
    );
  });

  group('LoadTabs', () {
    test('seeds a single sample request when nothing is persisted', () async {
      await loadWith([]);
      expect(bloc.state.tabs, hasLength(1));
      expect(bloc.state.activeIndex, 0);
      expect(bloc.state.tabs.single.config.url, 'https://httpbin.org/get');
    });

    test('resets stale isSending flags from a previous session', () async {
      await loadWith([tab('a', isSending: true), tab('b')]);
      expect(bloc.state.tabs.map((t) => t.isSending), everyElement(isFalse));
    });

    test(
      'persists the auto-created tab and the seeded panel on a fresh boot',
      () async {
        await loadWith([]);
        await pumpEventQueue();

        final id = bloc.state.tabs.single.tabId;
        verify(() => repository.putTab(any(that: hasTabId(id)))).called(1);
        verify(() => repository.putPanel(any(that: hasPanelTabIds([id]))))
            .called(1);
        verify(
          () => repository.savePanelMeta([bloc.state.activePanelId], any()),
        ).called(1);
        verifyNever(() => repository.saveTabs(any()));
        verifyNever(() => repository.saveTabOrder(any()));
      },
    );
  });

  group('incremental persistence', () {
    test(
      'AddTab persists the new tab and the panel, never the full list',
      () async {
        await loadWith([tab('a')]);
        bloc.add(const AddTab());
        await pumpEventQueue();

        final newId = bloc.state.tabs.last.tabId;
        verify(() => repository.putTab(any(that: hasTabId(newId)))).called(1);
        verify(
          () => repository.putPanel(any(that: hasPanelTabIds(['a', newId]))),
        ).called(1);
        verifyNever(() => repository.saveTabs(any()));
        verifyNever(() => repository.saveTabOrder(any()));
      },
    );

    test('RemoveTab deletes the tab and rewrites only the panel', () async {
      await loadWith([tab('a'), tab('b'), tab('c')]);
      bloc.add(const RemoveTab('c'));
      await pumpEventQueue();

      verify(() => repository.deleteTabs(['c'])).called(1);
      verify(() => repository.putPanel(any(that: hasPanelTabIds(['a', 'b']))))
          .called(1);
      verifyNever(() => repository.putTab(any()));
      verifyNever(() => repository.saveTabs(any()));
      verifyNever(() => repository.saveTabOrder(any()));
    });

    test(
      'a Playground copy keeps its folder, source and history policy',
      () async {
        final original = tab('original').copyWith(collectionNodeId: 'saved');
        await loadWith([original]);
        await _checkPlaygroundCopy(
          bloc,
          original,
          repository,
          sendRequestUseCase,
        );
      },
    );

    test('DuplicateTab persists the copy and the panel', () async {
      await loadWith([tab('a'), tab('b')]);
      bloc.add(const DuplicateTab('a'));
      await pumpEventQueue();

      final copyId = bloc.state.tabs[1].tabId;
      verify(() => repository.putTab(any(that: hasTabId(copyId)))).called(1);
      verify(
        () =>
            repository.putPanel(any(that: hasPanelTabIds(['a', copyId, 'b']))),
      ).called(1);
      verifyNever(() => repository.saveTabs(any()));
      verifyNever(() => repository.saveTabOrder(any()));
    });

    test('ReorderTabs persists only the panel', () async {
      await loadWith([tab('a'), tab('b'), tab('c')]);
      // onReorderItem convention: newIndex is already adjusted for the removed
      // item, so moving index 0 to the end is (0, 2), not (0, 3).
      bloc.add(const ReorderTabs(0, 2));
      await pumpEventQueue();

      verify(
        () => repository.putPanel(any(that: hasPanelTabIds(['b', 'c', 'a']))),
      ).called(1);
      verifyNever(() => repository.putTab(any()));
      verifyNever(() => repository.deleteTabs(any()));
      verifyNever(() => repository.saveTabs(any()));
      verifyNever(() => repository.saveTabOrder(any()));
    });

    test(
      'CloseOtherTabs deletes the removed tabs and rewrites the panel',
      () async {
        await loadWith([tab('a'), tab('b'), tab('c')]);
        bloc.add(const CloseOtherTabs('b'));
        await pumpEventQueue();

        verify(() => repository.deleteTabs(['a', 'c'])).called(1);
        verify(() => repository.putPanel(any(that: hasPanelTabIds(['b']))))
            .called(1);
        verifyNever(() => repository.putTab(any()));
        verifyNever(() => repository.saveTabs(any()));
        verifyNever(() => repository.saveTabOrder(any()));
      },
    );

    test(
      'CloseTabsToTheRight deletes the removed tabs and rewrites the panel',
      () async {
        await loadWith([tab('a'), tab('b'), tab('c')]);
        bloc.add(const CloseTabsToTheRight('a'));
        await pumpEventQueue();

        verify(() => repository.deleteTabs(['b', 'c'])).called(1);
        verify(() => repository.putPanel(any(that: hasPanelTabIds(['a']))))
            .called(1);
        verifyNever(() => repository.putTab(any()));
        verifyNever(() => repository.saveTabs(any()));
        verifyNever(() => repository.saveTabOrder(any()));
      },
    );

    test(
      'CloseTabsToTheLeft deletes the removed tabs and rewrites the panel',
      () async {
        await loadWith([tab('a'), tab('b'), tab('c')]);
        bloc.add(const CloseTabsToTheLeft('c'));
        await pumpEventQueue();

        verify(() => repository.deleteTabs(['a', 'b'])).called(1);
        verify(() => repository.putPanel(any(that: hasPanelTabIds(['c']))))
            .called(1);
        verifyNever(() => repository.putTab(any()));
        verifyNever(() => repository.saveTabs(any()));
        verifyNever(() => repository.saveTabOrder(any()));
      },
    );

    test(
      'UpdateTab marks the tab dirty and the flush persists only that tab',
      () async {
        await loadWith([tab('a'), tab('b')]);
        final updated = bloc.state.tabs.first.copyWith(
          config: bloc.state.tabs.first.config.copyWith(
            url: 'https://edited.dev',
          ),
        );
        bloc.add(UpdateTab(updated));
        await pumpEventQueue();

        verifyNever(
          () => repository.putTab(any()),
        ); // debounced, not yet flushed
        await bloc.close(); // close() must flush the pending dirty set

        final persisted = verify(() => repository.putTab(captureAny()))
            .captured;
        expect(persisted, hasLength(1));
        expect(persisted.single, hasTabId('a'));
        expect(
          (persisted.single as HttpRequestTabEntity).config.url,
          'https://edited.dev',
        );
        verifyNever(() => repository.saveTabs(any()));
      },
    );

    test('failed saves stay visible until retry succeeds', () async {
      await loadWith([tab('a')]);
      when(() => repository.putTab(any()))
          .thenThrow(const PersistenceFailure('private path'));
      bloc.add(const AddTab());
      await pumpEventQueue();
      expect(bloc.state.saveFailed, isTrue);
      await expectLater(
        bloc.flushPendingSaves(),
        throwsA(
          isA<PersistenceFailure>().having(
            (f) => f.message,
            'message',
            isNot(contains('private path')),
          ),
        ),
      );
      bloc.add(const SetActiveIndex(0));
      await pumpEventQueue();
      expect(bloc.state.saveFailed, isTrue);
      when(() => repository.putTab(any())).thenAnswer((_) async {});
      await bloc.flushPendingSaves();
      await pumpEventQueue();
      expect(bloc.state.saveFailed, isFalse);
      expect(bloc.state.tabs, hasLength(2));
    });

    test(
      'an unreadable workspace never replaces existing panel metadata',
      () async {
        when(() => repository.getPanels())
            .thenThrow(const PersistenceFailure('unreadable'));
        bloc.add(const LoadTabs());
        await pumpEventQueue();
        expect(bloc.state.saveFailed, isTrue);
        await expectLater(
          bloc.flushPendingSaves(),
          throwsA(isA<PersistenceFailure>()),
        );
        bloc.add(const AddPanel(name: 'oops'));
        await pumpEventQueue();
        expect(bloc.state.panels, isEmpty);
        await bloc.close();
        verifyNever(() => repository.savePanelMeta(any(), any()));
      },
    );

    test(
      'retry can reopen the original workspace after a read failure',
      () async {
        when(() => repository.getPanels())
            .thenThrow(const PersistenceFailure('unreadable'));
        bloc.add(const LoadTabs());
        await pumpEventQueue();
        final panel = PanelEntity(
          id: 'p',
          name: 'existing',
          tabs: [tab('a')],
          activeTabId: 'a',
        );
        when(() => repository.getPanels()).thenAnswer((_) async => [panel]);
        when(() => repository.getActivePanelId()).thenAnswer((_) async => 'p');
        await bloc.flushPendingSaves();
        expect(bloc.state.saveFailed, isFalse);
        expect(bloc.state.activeTab?.tabId, 'a');
        verifyNever(() => repository.savePanelMeta(any(), any()));
      },
    );

    test('a dirty tab closed before the flush is not persisted', () async {
      await loadWith([tab('a'), tab('b')]);
      final updated = bloc.state.tabs.first.copyWith(
        config: bloc.state.tabs.first.config.copyWith(
          url: 'https://edited.dev',
        ),
      );
      bloc
        ..add(UpdateTab(updated))
        ..add(const RemoveTab('a'));
      await pumpEventQueue();

      await bloc.close();

      verifyNever(() => repository.putTab(any(that: hasTabId('a'))));
      verify(() => repository.deleteTabs(['a'])).called(1);
    });

    test(
      'a received response marks the tab dirty so the flush persists it',
      () async {
        await loadWith([tab('a')]);
        stubSend(
          () async => const HttpResponseEntity(
            statusCode: 200,
            body: '{"ok":true}',
            headers: {},
            durationMs: 1,
          ),
        );

        bloc.add(const SendRequest(tabId: 'a'));
        await expectLater(
          bloc.stream,
          emitsThrough(
            predicate<TabsState>((s) => s.tabs.single.response != null),
          ),
        );
        await bloc.close();

        final persisted = verify(() => repository.putTab(captureAny()))
            .captured;
        expect(persisted, hasLength(1));
        expect(persisted.single, hasTabId('a'));
        expect(
          (persisted.single as HttpRequestTabEntity).response?.statusCode,
          200,
        );
      },
    );
  });

  group('tab management', () {
    test('RemoveTab drops the tab by id and clamps the active index', () async {
      await loadWith([tab('a'), tab('b'), tab('c')]);
      bloc.add(const SetActiveIndex(2));
      await Future<void>.delayed(Duration.zero);

      bloc.add(const RemoveTab('c'));
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state.tabs.map((t) => t.tabId), ['a', 'b']);
      expect(bloc.state.activeIndex, 1);
    });

    test('RemoveTab for an unknown id is a no-op', () async {
      await loadWith([tab('a')]);
      bloc.add(const RemoveTab('ghost'));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.tabs, hasLength(1));
    });

    test('CloseOtherTabs keeps only the addressed tab', () async {
      await loadWith([tab('a'), tab('b'), tab('c')]);
      bloc.add(const CloseOtherTabs('b'));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.tabs.map((t) => t.tabId), ['b']);
      expect(bloc.state.activeIndex, 0);
    });

    test(
      'CloseTabsToTheRight keeps the addressed tab and everything left of it',
      () async {
        await loadWith([tab('a'), tab('b'), tab('c')]);
        bloc.add(const SetActiveIndex(2));
        await Future<void>.delayed(Duration.zero);

        bloc.add(const CloseTabsToTheRight('a'));
        await Future<void>.delayed(Duration.zero);

        expect(bloc.state.tabs.map((t) => t.tabId), ['a']);
        expect(bloc.state.activeIndex, 0);
      },
    );

    test(
      'CloseTabsToTheLeft keeps the addressed tab and everything right of it',
      () async {
        await loadWith([tab('a'), tab('b'), tab('c'), tab('d')]);
        // Active sits on the addressed tab; it must stay selected after the
        // left tabs collapse onto index 0.
        bloc.add(const SetActiveIndex(2));
        await Future<void>.delayed(Duration.zero);

        bloc.add(const CloseTabsToTheLeft('c'));
        await Future<void>.delayed(Duration.zero);

        expect(bloc.state.tabs.map((t) => t.tabId), ['c', 'd']);
        expect(bloc.state.activeIndex, 0);
      },
    );

    test('CloseTabsToTheLeft on the first tab is a no-op', () async {
      await loadWith([tab('a'), tab('b'), tab('c')]);
      bloc.add(const SetActiveIndex(2));
      await Future<void>.delayed(Duration.zero);

      bloc.add(const CloseTabsToTheLeft('a'));
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state.tabs.map((t) => t.tabId), ['a', 'b', 'c']);
      expect(bloc.state.activeIndex, 2);
      verifyNever(() => repository.deleteTabs(any()));
    });

    test('CloseTabsToTheLeft for an unknown id is a no-op', () async {
      await loadWith([tab('a'), tab('b')]);
      bloc.add(const CloseTabsToTheLeft('ghost'));
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state.tabs.map((t) => t.tabId), ['a', 'b']);
      verifyNever(() => repository.deleteTabs(any()));
    });

    test('CloseTabsToTheLeft shifts activeIndex left when it was on a kept '
        'right-side tab', () async {
      await loadWith([tab('a'), tab('b'), tab('c'), tab('d')]);
      // Active is on 'd' (index 3), to the right of the addressed 'c'.
      bloc.add(const SetActiveIndex(3));
      await Future<void>.delayed(Duration.zero);

      bloc.add(const CloseTabsToTheLeft('c'));
      await Future<void>.delayed(Duration.zero);

      // Two left tabs removed → 'd' moves from index 3 to index 1.
      expect(bloc.state.tabs.map((t) => t.tabId), ['c', 'd']);
      expect(bloc.state.activeIndex, 1);
    });

    test(
      'DuplicateTab inserts an unsaved copy right after the source',
      () async {
        await loadWith([tab('a'), tab('b')]);
        bloc.add(const DuplicateTab('a'));
        await Future<void>.delayed(Duration.zero);

        expect(bloc.state.tabs, hasLength(3));
        final copy = bloc.state.tabs[1];
        expect(copy.tabId, isNot('a'));
        expect(copy.config.url, 'https://a.dev');
        expect(copy.collectionNodeId, isNull);
        expect(bloc.state.activeIndex, 1);
      },
    );

    test(
      'DuplicateTab mints a fresh config id — chaining rules are keyed by '
      'config id and must not be aliased between copy and original',
      () async {
        await loadWith([tab('a')]);
        bloc.add(const DuplicateTab('a'));
        await Future<void>.delayed(Duration.zero);

        expect(bloc.state.tabs, hasLength(2));
        final copy = bloc.state.tabs[1];
        expect(copy.config.id, isNot(bloc.state.tabs.first.config.id));
        expect(copy.config.url, bloc.state.tabs.first.config.url);
      },
    );

    test("CloseOtherTabs / CloseTabsToTheRight cancel the removed tabs' "
        'in-flight requests', () async {
      await loadWith([tab('a'), tab('b'), tab('c')]);
      final handles = <String, NetworkCancelHandle>{};
      when(
        () => sendRequestUseCase.call(
          config: any(named: 'config'),
          envVars: any(named: 'envVars'),
          cancelHandle: any(named: 'cancelHandle'),
        ),
      ).thenAnswer((inv) {
        final config = inv.namedArguments[#config]! as HttpRequestConfigEntity;
        handles[config.id] =
            inv.namedArguments[#cancelHandle]! as NetworkCancelHandle;
        // Stays in flight forever — the tab is mid-send when closed.
        return Completer<HttpResponseEntity>().future;
      });

      bloc
        ..add(const SendRequest(tabId: 'a'))
        ..add(const SendRequest(tabId: 'c'));
      await Future<void>.delayed(Duration.zero);
      expect(handles['a']!.isCancelled, isFalse);

      bloc.add(const CloseTabsToTheRight('b'));
      await Future<void>.delayed(Duration.zero);
      expect(
        handles['c']!.isCancelled,
        isTrue,
        reason: "CLOSE TO THE RIGHT must cancel the closed tab's request",
      );
      expect(handles['a']!.isCancelled, isFalse);

      bloc.add(const CloseOtherTabs('b'));
      await Future<void>.delayed(Duration.zero);
      expect(
        handles['a']!.isCancelled,
        isTrue,
        reason: "CLOSE OTHERS must cancel the closed tab's request",
      );
    });

    test(
      'AddTab focuses an existing tab for the same collection node instead of '
      'duplicating',
      () async {
        await loadWith([]);
        bloc.add(
          const AddTab(
            config: HttpRequestConfigEntity(id: 'n1'),
            collectionNodeId: 'node-1',
            collectionName: 'Login',
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.tabs, hasLength(2));

        bloc.add(const SetActiveIndex(0));
        await Future<void>.delayed(Duration.zero);
        bloc.add(
          const AddTab(
            config: HttpRequestConfigEntity(id: 'n1'),
            collectionNodeId: 'node-1',
            collectionName: 'Login',
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(
          bloc.state.tabs,
          hasLength(2),
          reason: 'no duplicate tab for the same node',
        );
        expect(bloc.state.activeIndex, 1);
      },
    );
  });

  group('SetActiveIndex', () {
    test(
      'ignores out-of-range indices so widgets can index tabs safely',
      () async {
        await loadWith([]);
        expect(bloc.state.activeIndex, 0);

        bloc
          ..add(const SetActiveIndex(99))
          ..add(const SetActiveIndex(-1));
        await Future<void>.delayed(Duration.zero);

        expect(bloc.state.activeIndex, 0);
      },
    );
  });

  group('ReorderTabs bounds guard', () {
    test('a stale oldIndex (queued behind a concurrent shrink) is a no-op, '
        'not a RangeError', () async {
      final observer = _RecordingBlocObserver();
      final previous = Bloc.observer;
      Bloc.observer = observer;
      addTearDown(() => Bloc.observer = previous);

      await loadWith([tab('a'), tab('b'), tab('c')]);
      observer.errors.clear();

      // oldIndex 5 is past the end — e.g. a reorder enqueued before CLOSE
      // OTHERS shrank the list to one tab.
      bloc.add(const ReorderTabs(5, 0));
      await pumpEventQueue();

      expect(observer.errors, isEmpty);
      expect(bloc.state.tabs.map((t) => t.tabId).toList(), ['a', 'b', 'c']);
    });

    test('an out-of-range newIndex is a no-op', () async {
      final observer = _RecordingBlocObserver();
      final previous = Bloc.observer;
      Bloc.observer = observer;
      addTearDown(() => Bloc.observer = previous);

      await loadWith([tab('a'), tab('b')]);
      observer.errors.clear();

      bloc.add(const ReorderTabs(0, 5));
      await pumpEventQueue();

      expect(observer.errors, isEmpty);
      expect(bloc.state.tabs.map((t) => t.tabId).toList(), ['a', 'b']);
    });

    test('a negative index is a no-op', () async {
      final observer = _RecordingBlocObserver();
      final previous = Bloc.observer;
      Bloc.observer = observer;
      addTearDown(() => Bloc.observer = previous);

      await loadWith([tab('a'), tab('b')]);
      observer.errors.clear();

      bloc.add(const ReorderTabs(-1, 0));
      await pumpEventQueue();

      expect(observer.errors, isEmpty);
      expect(bloc.state.tabs.map((t) => t.tabId).toList(), ['a', 'b']);
    });

    test('a valid reorder to the last position still moves the tab', () async {
      await loadWith([tab('a'), tab('b'), tab('c')]);
      // newIndex == length-1 is the boundary the guard must still allow
      // (onReorderItem after-removal semantics).
      bloc.add(const ReorderTabs(0, 2));
      await pumpEventQueue();

      expect(bloc.state.tabs.map((t) => t.tabId).toList(), ['b', 'c', 'a']);
    });
  });

  // ReorderTabs panel identity (D3) — a panelId-carrying reorder applies to
  // the panel the indices were captured against, never the now-active one —
  // lives in tabs_bloc_reorder_panel_test.dart (main() here is at the
  // function_lines_of_code metric gate).

  group('SendRequest', () {
    const response = HttpResponseEntity(
      statusCode: 200,
      body: '{"ok":true}',
      headers: {'content-type': 'application/json'},
      durationMs: 42,
    );

    test('applies the response to the addressed tab', () async {
      await loadWith([tab('a')]);
      stubSend(() async => response);

      bloc.add(const SendRequest(tabId: 'a'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          predicate<TabsState>(
            (s) =>
                !s.tabs.single.isSending && s.tabs.single.response == response,
          ),
        ),
      );
    });

    test('targets the tab by id even when another tab is active', () async {
      await loadWith([tab('a'), tab('b')]);
      bloc.add(const SetActiveIndex(1));
      stubSend(() async => response);

      bloc.add(const SendRequest(tabId: 'a'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          predicate<TabsState>(
            (s) =>
                s.tabs.byId('a')?.response == response &&
                s.tabs.byId('b')?.response == null,
          ),
        ),
      );
    });

    test(
      'a cancelled request clears isSending without recording a response',
      () async {
        await loadWith([tab('a')]);
        stubSend(
          () async => throw const NetworkFailure(
            'cancelled',
            type: NetworkFailureType.cancelled,
          ),
        );

        bloc.add(const SendRequest(tabId: 'a'));
        await expectLater(
          bloc.stream,
          emitsThrough(
            predicate<TabsState>(
              (s) => !s.tabs.single.isSending && s.tabs.single.response == null,
            ),
          ),
        );
      },
    );

    test(
      'a network failure materializes as an error response on the tab',
      () async {
        await loadWith([tab('a')]);
        stubSend(
          () async => throw const NetworkFailure(
            'https://secret.invalid?api-key=private',
            type: NetworkFailureType.connectionError,
          ),
        );

        bloc.add(const SendRequest(tabId: 'a'));
        await expectLater(
          bloc.stream,
          emitsThrough(
            predicate<TabsState>((s) {
              final r = s.tabs.single.response;
              return !s.tabs.single.isSending && r != null && r.statusCode == 0;
            }),
          ),
        );
        final result = bloc.state.tabs.single;
        expect(result.networkFailure, NetworkFailureType.connectionError);
        expect(result.response!.body, 'CONNECTION_ERROR');
        expect(result.responseHistory.first.response.body, 'CONNECTION_ERROR');
      },
    );

    test(
      'an unexpected send error produces a safe, visible local result',
      () async {
        await loadWith([]);
        final tabId = bloc.state.tabs.single.tabId;
        when(
          () => sendRequestUseCase.call(
            config: any(named: 'config'),
            envVars: any(named: 'envVars'),
            cancelHandle: any(named: 'cancelHandle'),
          ),
        ).thenThrow(StateError('https://secret.invalid?api-key=private'));

        bloc.add(SendRequest(tabId: tabId));
        await expectLater(
          bloc.stream,
          emitsThrough(
            predicate<TabsState>(
              (s) => s.tabs.single.tabId == tabId && !s.tabs.single.isSending,
            ),
          ),
        );
        final result = bloc.state.tabs.single;
        expect(result.response?.statusCode, 0);
        expect(result.response?.body, 'REQUEST_FAILED');
        expect(result.networkFailure, NetworkFailureType.unknown);
      },
    );
  });

  group('response history (time-travel)', () {
    HttpResponseEntity resp(int code, String body) => HttpResponseEntity(
      statusCode: code,
      body: body,
      headers: const {},
      durationMs: code,
    );

    test('records each send as a newest-first history entry', () async {
      await loadWith([tab('a')]);
      var n = 0;
      stubSend(() async => resp(200, 'r${n++}'));

      bloc.add(const SendRequest(tabId: 'a'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          predicate<TabsState>((s) {
            final t = s.tabs.single;
            return !t.isSending &&
                t.responseHistory.length == 1 &&
                t.responseHistory.first.response.body == 'r0' &&
                t.response?.body == 'r0';
          }),
        ),
      );

      bloc.add(const SendRequest(tabId: 'a'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          predicate<TabsState>((s) {
            final t = s.tabs.single;
            return !t.isSending &&
                t.responseHistory.length == 2 &&
                t.responseHistory[0].response.body == 'r1' &&
                t.responseHistory[1].response.body == 'r0' &&
                t.response?.body == 'r1';
          }),
        ),
      );
    });

    test('trims history to the limit, dropping the oldest', () async {
      await loadWith([tab('a')]);
      var n = 0;
      stubSend(() async => resp(200, 'r${n++}'));

      for (var i = 0; i < 3; i++) {
        bloc.add(const SendRequest(tabId: 'a', responseHistoryLimit: 2));
        await expectLater(
          bloc.stream,
          emitsThrough(
            predicate<TabsState>(
              (s) =>
                  !s.tabs.single.isSending &&
                  s.tabs.single.responseHistory.first.response.body == 'r$i',
            ),
          ),
        );
      }
      expect(
        bloc.state.tabs.single.responseHistory.map((e) => e.response.body),
        ['r2', 'r1'],
      );
    });

    test('responseHistoryLimit 0 keeps history empty', () async {
      await loadWith([tab('a')]);
      stubSend(() async => resp(200, 'x'));

      bloc.add(const SendRequest(tabId: 'a', responseHistoryLimit: 0));
      await expectLater(
        bloc.stream,
        emitsThrough(
          predicate<TabsState>((s) {
            final t = s.tabs.single;
            return !t.isSending &&
                t.response?.body == 'x' &&
                t.responseHistory.isEmpty;
          }),
        ),
      );
    });

    test('records an error response in history', () async {
      await loadWith([tab('a')]);
      stubSend(
        () async => throw const NetworkFailure(
          'refused',
          type: NetworkFailureType.connectionError,
        ),
      );

      bloc.add(const SendRequest(tabId: 'a'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          predicate<TabsState>((s) {
            final t = s.tabs.single;
            return t.responseHistory.length == 1 &&
                t.responseHistory.first.response.statusCode == 0;
          }),
        ),
      );
    });

    test('a cancelled request records no history entry', () async {
      await loadWith([tab('a')]);
      stubSend(
        () async => throw const NetworkFailure(
          'cancelled',
          type: NetworkFailureType.cancelled,
        ),
      );

      bloc.add(const SendRequest(tabId: 'a'));
      await expectLater(
        bloc.stream,
        emitsThrough(
          predicate<TabsState>(
            (s) => !s.tabs.single.isSending && s.tabs.single.response == null,
          ),
        ),
      );
      expect(bloc.state.tabs.single.responseHistory, isEmpty);
    });

    test(
      'ViewResponseHistoryEntry swaps displayed response, history unchanged',
      () async {
        await loadWith([tab('a')]);
        var n = 0;
        stubSend(() async => resp(200, 'r${n++}'));

        bloc.add(const SendRequest(tabId: 'a'));
        await pumpEventQueue();
        bloc.add(const SendRequest(tabId: 'a'));
        await pumpEventQueue();

        final hist = bloc.state.tabs.single.responseHistory; // [r1, r0]
        expect(bloc.state.tabs.single.response?.body, 'r1');
        final olderId = hist[1].id;

        bloc.add(ViewResponseHistoryEntry(tabId: 'a', entryId: olderId));
        await pumpEventQueue();

        final t = bloc.state.tabs.single;
        expect(t.response?.body, 'r0');
        expect(t.responseHistory, hist);
      },
    );

    test('saveLargeResponsesInHistory false keeps the newest entry full and '
        'downgrades superseded large entries to the placeholder', () async {
      await loadWith([tab('a')]);
      final big = 'x' * (kLargeResponseViewerChars + 1);
      var n = 0;
      stubSend(() async => n++ == 0 ? resp(200, big) : resp(200, 'small'));

      bloc.add(
        const SendRequest(tabId: 'a', saveLargeResponsesInHistory: false),
      );
      await pumpEventQueue();
      // The newest entry keeps the full body — it is what "Latest" in the
      // timeline restores.
      expect(bloc.state.tabs.single.responseHistory.single.response.body, big);

      bloc.add(
        const SendRequest(tabId: 'a', saveLargeResponsesInHistory: false),
      );
      await pumpEventQueue();

      final t = bloc.state.tabs.single;
      expect(t.responseHistory, hasLength(2));
      expect(t.responseHistory.first.response.body, 'small');
      // Once superseded, the large entry is metadata-only.
      expect(
        t.responseHistory.last.response.body,
        kHistoryBodyNotKeptPlaceholder,
      );
    });

    test('with saveLargeResponsesInHistory false, viewing an older entry and '
        'returning to Latest restores the full large body', () async {
      await loadWith([tab('a')]);
      final big = 'y' * (kLargeResponseViewerChars + 1);
      var n = 0;
      stubSend(() async => n++ == 0 ? resp(200, 'first') : resp(200, big));

      bloc.add(
        const SendRequest(tabId: 'a', saveLargeResponsesInHistory: false),
      );
      await pumpEventQueue();
      bloc.add(
        const SendRequest(tabId: 'a', saveLargeResponsesInHistory: false),
      );
      await pumpEventQueue();

      final hist = bloc.state.tabs.single.responseHistory; // [big, first]
      expect(bloc.state.tabs.single.response?.body, big);

      bloc.add(ViewResponseHistoryEntry(tabId: 'a', entryId: hist[1].id));
      await pumpEventQueue();
      expect(bloc.state.tabs.single.response?.body, 'first');

      bloc.add(ViewResponseHistoryEntry(tabId: 'a', entryId: hist[0].id));
      await pumpEventQueue();
      expect(
        bloc.state.tabs.single.response?.body,
        big,
        reason: 'returning to Latest must not display the placeholder',
      );
    });

    test(
      'saveLargeResponsesInHistory true (default) keeps large entries',
      () async {
        await loadWith([tab('a')]);
        final big = 'x' * (kLargeResponseViewerChars + 1);
        stubSend(() async => resp(200, big));

        bloc.add(const SendRequest(tabId: 'a'));
        await expectLater(
          bloc.stream,
          emitsThrough(
            predicate<TabsState>(
              (s) =>
                  !s.tabs.single.isSending &&
                  s.tabs.single.responseHistory.single.response.body == big,
            ),
          ),
        );
      },
    );

    // The saveLargeResponsesInHistory bodyBytes downgrade (S5) and the
    // viewedHistoryEntryId identity tracking (G2) are covered in
    // tabs_bloc_time_travel_test.dart.
  });
}

Future<void> _checkPlaygroundCopy(
  TabsBloc bloc,
  HttpRequestTabEntity original,
  MockTabsRepository repository,
  MockSendRequestUseCase sendRequestUseCase,
) async {
  bloc.add(const StartPlayground('original', createdTabId: 'scratch'));
  await pumpEventQueue();
  bloc.add(const DuplicateTab('scratch'));
  await pumpEventQueue();
  final copy = bloc.state.activeTab!;
  expect(copy.variableNodeId, 'saved');
  expect(copy.collectionNodeId, isNull);
  bloc.add(const RemoveTab('scratch'));
  await pumpEventQueue();
  expect(bloc.canReopenClosedTab, isFalse);
  expect(bloc.state.findTab(copy.tabId)?.playground?.tabId, 'original');

  const response = HttpResponseEntity(
    statusCode: 200,
    body: 'local',
    headers: {},
    durationMs: 3,
  );
  bool? canRecord;
  when(
    () => sendRequestUseCase.call(
      config: copy.config,
      canRecordHistory: any(named: 'canRecordHistory'),
      cancelHandle: any(named: 'cancelHandle'),
    ),
  ).thenAnswer((call) async {
    final check = call.namedArguments[#canRecordHistory] as bool Function()?;
    canRecord = check?.call() ?? true;
    return response;
  });
  bloc.add(SendRequest(tabId: copy.tabId));
  await pumpEventQueue();
  expect(bloc.state.activeTab?.response, response);
  expect(canRecord, isFalse);
  await bloc.flushPendingSaves();
  verifyNever(() => repository.putTab(any()));

  bloc.add(EditTabText(copy.tabId, TabTextField.body, 'apply only this'));
  await pumpEventQueue();
  expect(
    await bloc.applyPlayground(bloc.reviewPlayground(copy.tabId)!),
    isTrue,
  );
  await pumpEventQueue();
  expect(bloc.state.tabs.single.config.body, 'apply only this');
  expect(bloc.state.tabs.single.config.id, original.config.id);
  expect(bloc.state.tabs.single.response, isNull);
  expect(bloc.canReopenClosedTab, isFalse);
}
