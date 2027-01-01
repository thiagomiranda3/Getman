// Close a background editor through the desktop dispatcher. No MCP client,
// native window, network, storage or credentials are needed.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/mcp/domain/agent_commands.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';

import '../../support/saved_collections_bloc.dart';

class _PendingEdits extends SavedCollectionsBloc {
  new() : super(CollectionsState(collections: _Collections().disk));
  final ready = Completer<void>();

  @override
  Future<void> waitForPendingEdits() => ready.future;
}

class _Realtime extends Fake implements RealtimeBloc;
class _Mcp extends Fake implements McpBloc;
class _Settings extends Fake implements SettingsBloc;
class _Environments extends Fake implements EnvironmentsBloc;

class _Journal extends Fake implements RequestJournal {
  Completer<void>? read;
  @override
  Future<List<RequestRevision>> revisions(String id) async {
    await read?.future;
    return [
      (
        name: 'before',
        capturedAt: 1000,
        config: _config.copyWith(body: 'before'),
      ),
    ];
  }
}

class _Send extends Fake implements SendRequestUseCase;

const _config = HttpRequestConfigEntity(id: 'request', body: 'draft');
const _target = HttpRequestTabEntity(
  tabId: 'target',
  collectionNodeId: 'node',
  config: _config,
);
const _other = HttpRequestTabEntity(
  tabId: 'other',
  config: HttpRequestConfigEntity(id: 'other'),
);

class _Tabs extends Fake implements TabsRepository {
  final removed = <String>[];
  final written = <String>[];
  Completer<void>? reload;

  @override
  Future<List<PanelEntity>> getPanels() async {
    if (reload case final pending?) await pending.future;
    return const [
      PanelEntity(id: 'a', name: 'A', tabs: [_target], activeTabId: 'target'),
      PanelEntity(id: 'b', name: 'B', tabs: [_other], activeTabId: 'other'),
    ];
  }

  @override
  Future<String?> getActivePanelId() async => 'b';
  @override
  Future<void> deleteTabs(List<String> ids) async => removed.addAll(ids);
  @override
  Future<void> putTab(HttpRequestTabEntity tab) async => written.add(tab.tabId);
  @override
  Future<void> putPanel(PanelEntity panel) async {}
  @override
  Future<void> putPanels(List<PanelEntity> panels) async {}
  @override
  Future<void> savePanelMeta(List<String> order, String active) async {}
}

class _Collections implements CollectionsRepository {
  List<CollectionNodeEntity> disk = [
    CollectionNodeEntity(
      id: 'node',
      name: 'Example',
      isFolder: false,
      config: _config.copyWith(body: 'previous'),
    ),
  ];
  bool fail = false;
  int writes = 0;
  final gate = Completer<void>();

  @override
  Future<List<CollectionNodeEntity>> getCollections() async => disk;

  @override
  Future<void> saveCollections(List<CollectionNodeEntity> collections) async {
    writes++;
    if (!gate.isCompleted) await gate.future;
    if (fail) throw const PersistenceFailure('private details');
    disk = collections;
  }
}

void main() {
  late _Tabs store;
  late _Collections requests;
  late TabsBloc tabs;
  late CollectionsBloc tree;
  late bool active;
  late _Journal journal;

  Future<void> mount(
    WidgetTester tester, {
    CollectionsBloc? collections,
  }) async {
    store = _Tabs();
    requests = _Collections();
    active = true;
    journal = _Journal();
    tree =
        collections ??
        (CollectionsBloc(
          getCollectionsUseCase: GetCollectionsUseCase(requests),
          saveCollectionsUseCase: SaveCollectionsUseCase(requests),
        )..add(const LoadCollections()));
    tabs = TabsBloc(repository: store, sendRequestUseCase: _Send())
      ..add(const LoadTabs());
    addTearDown(tabs.close);
    addTearDown(tree.close);
    addTearDown(() {
      if (!requests.gate.isCompleted) requests.gate.complete();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: MultiRepositoryProvider(
            providers: [
              RepositoryProvider<RealtimeBloc>.value(value: _Realtime()),
              RepositoryProvider<McpBloc>.value(value: _Mcp()),
              RepositoryProvider<SettingsBloc>.value(value: _Settings()),
              RepositoryProvider<EnvironmentsBloc>.value(
                value: _Environments(),
              ),
              RepositoryProvider<RequestJournal>.value(value: journal),
              RepositoryProvider<CollectionsBloc>.value(value: tree),
              RepositoryProvider<TabsBloc>.value(value: tabs),
              RepositoryProvider<TabDirtyChecker>.value(
                value: const TabDirtyChecker(),
              ),
            ],
            child: SizedBox(key: agentShellKey),
          ),
        ),
      ),
    );
    expect(tabs.state.activeTab, _other);
    expect(tree.state.configById['node']?.body, 'previous');
  }

  Future<AgentJson> close() => executeDesktopCommand(AgentCommand.tab, {
    'action': 'close',
    'tab': 'target',
  }, () => active);

  Future<AgentJson> revert() => executeDesktopCommand(AgentCommand.tab, {
    'action': 'revert',
    'tab': 'target',
  }, () => active);

  testWidgets('panel close reports only a real confirmation prompt', (
    tester,
  ) async {
    await mount(tester);
    Future<AgentJson> closePanel() => executeDesktopCommand(
      AgentCommand.panel,
      {'action': 'close', 'panel': 'b'},
      () => active,
    );
    final reload = store.reload = Completer<void>();
    tabs.add(const LoadTabs());
    await tester.pump();
    expect(tabs.state.isLoading, isTrue);
    final stale = closePanel();
    await tester.pump(Duration.zero);
    reload.complete();
    expect(await stale, {'error': 'Panel changed'});
    await tester.pump();
    expect(find.text('CLOSE PANEL?'), findsNothing);
    final retry = closePanel();
    await tester.pumpAndSettle();
    expect((await retry)['pendingDialog'], isTrue);
    expect(find.text('CLOSE').hitTestable(), findsOneWidget);
    await tester.tap(find.text('CANCEL').hitTestable());
    await tester.pumpAndSettle();
    expect(tabs.state.panels, hasLength(2));
  });

  testWidgets('panel rename reports the live decision, including expiry', (
    tester,
  ) async {
    await mount(tester);
    Future<AgentJson> rename(String name) => executeDesktopCommand(
      AgentCommand.panel,
      {'action': 'rename', 'panel': 'a', 'name': name},
      () => active,
    );

    tabs.add(const RenamePanel('a', 'Latest'));
    final stale = rename('Earlier');
    await tester.pump(Duration.zero);
    expect(await stale, {'error': 'Panel changed'});
    expect(tabs.state.panels.byId('a')?.name, 'Latest');

    final retry = rename('Retry');
    await tester.pump(Duration.zero);
    expect(await retry, {'ok': true});
    expect(tabs.state.panels.byId('a')?.name, 'Retry');

    final expired = rename('Expired');
    active = false;
    await tester.pump(Duration.zero);
    expect(await expired, {'error': 'Session ended'});
    expect(tabs.state.panels.byId('a')?.name, 'Retry');
  });

  testWidgets('panel order reports a conflict without moving its neighbor', (
    tester,
  ) async {
    await mount(tester);
    Future<AgentJson> reorder(int index) => executeDesktopCommand(
      AgentCommand.panel,
      {'action': 'reorder', 'panel': 'b', 'index': index},
      () => active,
    );

    tabs.add(const ReorderPanels(0, 1));
    final stale = reorder(0);
    await tester.pump(Duration.zero);
    expect(await stale, {'error': 'Panel order changed'});
    expect(tabs.state.panels.map((p) => p.id), ['b', 'a']);

    final retry = reorder(1);
    await tester.pump(Duration.zero);
    expect(await retry, {'ok': true});
    expect(tabs.state.panels.map((p) => p.id), ['a', 'b']);

    final expired = reorder(0);
    active = false;
    await tester.pump(Duration.zero);
    expect(await expired, {'error': 'Session ended'});
    expect(tabs.state.panels.map((p) => p.id), ['a', 'b']);
  });

  testWidgets('reorder reports a competing change and accepts the retry', (
    tester,
  ) async {
    await mount(tester);
    tabs.add(const AddTab());
    await tester.pump();
    final created = tabs.state.activeTab!.tabId;
    Future<AgentJson> reorder(int index) => executeDesktopCommand(
      AgentCommand.tab,
      {'action': 'reorder', 'tab': 'other', 'index': index},
      () => active,
    );

    tabs.add(const ReorderTabs(0, 1, panelId: 'b'));
    final stale = reorder(1);
    await tester.pump(Duration.zero);
    expect(await stale, {'error': 'Tab order changed'});
    expect(tabs.state.tabs.map((t) => t.tabId), [created, 'other']);

    final retry = reorder(0);
    await tester.pump(Duration.zero);
    expect(await retry, {'ok': true});
    expect(tabs.state.tabs.map((t) => t.tabId), ['other', created]);
    expect(tabs.state.activeTab!.tabId, created);

    final expired = reorder(1);
    active = false;
    await tester.pump(Duration.zero);
    expect(await expired, {'error': 'Session ended'});
    expect(tabs.state.tabs.map((t) => t.tabId), ['other', created]);
  });

  testWidgets('restore refuses an intervening edit and Undo during lookup', (
    tester,
  ) async {
    await mount(tester);
    journal.read = Completer<void>();
    Future<AgentJson> restore() => executeDesktopCommand(AgentCommand.tab, {
      'action': 'restore',
      'tab': 'target',
      'index': 0,
    }, () => active);
    final lateRestore = restore();
    await tester.pump();
    tabs
      ..add(const EditTabText('target', TabTextField.body, 'change'))
      ..add(const EditTabText('target', TabTextField.body, 'draft'));
    await tester.pump();
    journal.read!.complete();
    await tester.pump(Duration.zero);
    expect(await lateRestore, {'error': 'Request changed'});
    expect(tabs.state.findTab('target')?.config, _config);
    final retry = restore();
    await tester.pump(Duration.zero);
    expect(await retry, {'ok': true});
    expect(tabs.state.findTab('target')?.config.body, 'before');
    expect(tabs.state.activeTab, _other);
    await tabs.flushPendingSaves();
  });

  for (final id in ['target', 'scratch']) {
    testWidgets('apply_playground reports a queued edit to $id', (
      tester,
    ) async {
      await mount(tester);
      tabs.add(const StartPlayground('target', createdTabId: 'scratch'));
      await tester.pump();
      tabs.add(const EditTabText('scratch', TabTextField.body, 'proposal'));
      await tester.pump();
      Future<AgentJson> apply() => executeDesktopCommand(AgentCommand.tab, {
        'action': 'apply_playground',
        'tab': 'scratch',
      }, () => active);
      tabs.add(EditTabText(id, TabTextField.body, 'later'));
      final stale = apply();
      await tester.pump(Duration.zero);
      expect(await stale, {'error': 'Request changed'});
      expect(tabs.state.findTab(id)?.config.body, 'later');
      final draft = tabs.state.findTab('scratch')!.config.body;
      final retry = apply();
      await tester.pump(Duration.zero);
      expect(await retry, {'ok': true});
      expect(tabs.state.findTab('target')?.config.body, draft);
      expect(tabs.state.findTab('scratch'), isNull);
      await tabs.flushPendingSaves();
    });
  }

  testWidgets('agent revert can target an inactive tab without activating it', (
    tester,
  ) async {
    await mount(tester);
    final result = revert();
    await tester.pump(Duration.zero);
    expect(await result, {'ok': true});
    expect(tabs.state.findTab('target')!.config.body, 'previous');
    expect(tabs.state.activeTab, _other);
    await tabs.flushPendingSaves();
  });

  testWidgets('agent revert refuses a saved copy removed in the same turn', (
    tester,
  ) async {
    await mount(tester);
    requests.gate.complete();
    tree
      ..add(const RenameNode('node', 'New name'))
      ..add(const ReplaceCollections([]));
    final result = revert();
    await tester.pump(Duration.zero);
    expect(await result, contains('error'));
    expect(tabs.state.findTab('target'), _target);
    expect(tabs.state.activeTab, _other);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('agent revert refuses a request that started sending', (
    tester,
  ) async {
    await mount(tester);
    tabs.add(UpdateTab(_target.copyWith(isSending: true)));
    final result = revert();
    await tester.pump(Duration.zero);
    expect(await result, contains('error'));
    final target = tabs.state.findTab('target')!;
    expect(target.config, _config);
    expect(target.isSending, isTrue);
    await tabs.flushPendingSaves();
  });

  for (final end in ['session', 'editor']) {
    testWidgets('agent revert requires a live $end at approval', (
      tester,
    ) async {
      final pending = _PendingEdits();
      await mount(tester, collections: pending);
      final result = revert();
      if (end == 'session') {
        active = false;
      } else {
        await tester.pumpWidget(const SizedBox.shrink());
      }
      pending.ready.complete();
      await tester.pump(Duration.zero);
      expect(await result, {'error': 'Session ended'});
      expect(tabs.state.findTab('target'), _target);
    });
  }

  group('reviewed save', () {
    Future<AgentJson> saveAs({String? parent}) => executeDesktopCommand(
      AgentCommand.save,
      {'tab': 'other', 'name': 'Copy', 'parent': ?parent},
      () => active,
    );

    testWidgets(
      'overlapping first saves cannot create duplicate associations',
      (tester) async {
        await mount(tester);
        requests.gate.complete();
        final results = Future.wait([saveAs(), saveAs()]);
        await tester.pump(Duration.zero);
        final replies = await results;
        expect(tree.state.collections, hasLength(2));
        final created = tabs.state.findTab('other')!.collectionNodeId;
        expect(created, isNotNull);
        expect(
          replies.where((r) => r['linked'] == true && r['node'] == created),
          hasLength(1),
        );
        expect(replies.where((r) => r.containsKey('error')), hasLength(1));
        await tree.flushPendingSaves();
      },
    );

    testWidgets(
      'a named copy can be saved in a folder without replacing the original',
      (tester) async {
        await mount(tester);
        requests.gate.complete();
        tree.add(const AddFolder('Folder', id: 'folder'));
        await tester.pump();
        final result = executeDesktopCommand(AgentCommand.save, {
          'tab': 'target',
          'name': 'Copy',
          'parent': 'folder',
        }, () => active);
        await tester.pump(Duration.zero);
        final receipt = await result;
        final folder = tree.state.collections.firstWhere(
          (node) => node.id == 'folder',
        );
        final copy = folder.children.single;
        expect(receipt, {'node': copy.id, 'linked': false});
        expect(copy.config!.id, isNot(_config.id));
        expect(copy.config!.withId(_config.id), _config);
        expect(tabs.state.findTab('target'), _target);
        expect(tabs.state.activeTab, _other);
        await tree.flushPendingSaves();
      },
    );

    testWidgets('a queued edit survives Save as new', (tester) async {
      await mount(tester);
      requests.gate.complete();
      tabs.add(const EditTabText('other', TabTextField.body, 'keep this'));
      final result = saveAs();
      await tester.pump(Duration.zero);
      final answer = await result;
      final current = tabs.state.findTab('other')!;
      expect(current.config.body, 'keep this');
      if (answer.containsKey('error')) {
        expect(current.collectionNodeId, isNull);
        expect(tree.state.collections, hasLength(1));
      } else {
        expect(current.collectionNodeId, answer['node']);
        expect(tree.state.configById[current.collectionNodeId], current.config);
      }
      await tabs.flushPendingSaves();
      await tree.flushPendingSaves();
    });

    testWidgets('a removed folder cannot redirect Save as new to root', (
      tester,
    ) async {
      await mount(tester);
      requests.gate.complete();
      tree.add(const AddFolder('Folder', id: 'folder'));
      await tester.pump();
      tree.add(const DeleteNode('folder'));
      final result = saveAs(parent: 'folder');
      await tester.pump(Duration.zero);
      expect(await result, contains('error'));
      expect(tree.state.collections.single.id, 'node');
      expect(tabs.state.findTab('other'), _other);
      await tree.flushPendingSaves();
    });

    testWidgets('a queued destination change wins over a saved snapshot', (
      tester,
    ) async {
      await mount(tester);
      requests.gate.complete();
      final newer = _config.copyWith(body: 'newer');
      tree.add(UpdateNodeRequest('node', newer));
      final result = executeDesktopCommand(AgentCommand.save, {
        'tab': 'target',
      }, () => active);
      await tester.pump(Duration.zero);
      expect(await result, contains('error'));
      expect(tree.state.configById['node'], newer);
      expect(tabs.state.findTab('target'), _target);
      await tree.flushPendingSaves();
    });
  });

  Future<void> save(WidgetTester tester) async {
    final saved = executeDesktopCommand(AgentCommand.save, {
      'tab': 'target',
    }, () => active);
    await tester.pump(Duration.zero);
    expect(await saved, {'node': 'node', 'tab': 'target'});
    expect(tree.state.configById['node'], _config);
    expect(requests.disk.single.config?.body, 'previous');
  }

  testWidgets('desktop duplicate keeps the Playground in memory', (
    tester,
  ) async {
    await mount(tester);
    tabs.add(const StartPlayground('target', createdTabId: 'scratch'));
    await tester.pump();
    tabs.add(const EditTabText('scratch', TabTextField.body, 'unsaved'));
    await tester.pump();
    final scratch = tabs.state.findTab('scratch')!;
    tabs.add(const ActivateTab('target'));
    await tester.pump();
    final result = executeDesktopCommand(AgentCommand.tab, {
      'action': 'duplicate',
      'tab': 'scratch',
    }, () => active);
    await tester.pump(Duration.zero);
    final id = (await result)['tab']! as String;
    final copy = tabs.state.findTab(id)!;
    expect(tabs.state.activeTab, copy);
    expect(copy.playground, scratch.playground);
    expect(copy.variableNodeId, 'node');
    expect(copy.collectionNodeId, isNull);
    expect(copy.config.id, isNot(scratch.config.id));
    expect(copy.config.body, 'unsaved');
    expect(copy.response, isNull);
    await tabs.flushPendingSaves();
    expect(store.written, isEmpty);

    for (final action in ['checkpoint', 'baseline']) {
      final blocked = executeDesktopCommand(AgentCommand.tab, {
        'action': action,
        'tab': id,
      }, () => active);
      await tester.pump(Duration.zero);
      expect(await blocked, {'error': 'Save the Playground first'});
    }

    final normal = executeDesktopCommand(AgentCommand.tab, {
      'action': 'duplicate',
      'tab': 'target',
    }, () => active);
    await tester.pump(Duration.zero);
    final savedId = (await normal)['tab'];
    expect(tabs.state.activeTab?.tabId, savedId);
    expect(tabs.state.activeTab?.playground, isNull);
    await tabs.flushPendingSaves();
    expect(store.written, [savedId]);
  });

  testWidgets('close waits for local save and the editor decision', (
    tester,
  ) async {
    await mount(tester);
    await save(tester);
    var replied = false;
    final result = close().whenComplete(() => replied = true);
    await tester.pump(Duration.zero);
    final early = replied;
    final before = tabs.state.findTab('target');
    requests.gate.complete();
    await tester.pump(Duration.zero);
    expect(early, isFalse);
    expect(before, _target);
    expect(await result, {'ok': true});
    expect(requests.disk.single.config, _config);
    expect(store.removed, ['target']);
    expect(tabs.state.activeTab, _other);
    expect(find.byType(Dialog), findsNothing);
    tabs.add(const ReopenClosedTab());
    await tester.pump();
    expect(tabs.state.activeTab, _target);
  });

  testWidgets('write failure keeps the tab and permits Retry', (tester) async {
    await mount(tester);
    await save(tester);
    requests.fail = true;
    requests.gate.complete();
    final result = close();
    await tester.pump(Duration.zero);
    expect(await result, {'error': 'Request not saved. Retry in Getman.'});
    expect(tree.state.saveFailed, isTrue);
    expect(tabs.state.findTab('target'), _target);
    expect(store.removed, isEmpty);
    expect(find.byType(Dialog), findsNothing);

    // A known failure is still an unsaved request. Only the user can
    // approve a deliberate discard, and cancellation does not retry it.
    final prompt = close();
    await tester.pumpAndSettle();
    expect((await prompt)['pendingDialog'], isTrue);
    await tester.tap(find.text('CANCEL').hitTestable());
    await tester.pumpAndSettle();
    expect(requests.writes, 1);
    expect(store.removed, isEmpty);

    requests.fail = false;
    await tree.flushPendingSaves();
    final retried = close();
    await tester.pump(Duration.zero);
    expect(await retried, {'ok': true});
    expect(requests.writes, 2);
    expect(requests.disk.single.config, _config);
    expect(store.removed, ['target']);
  });

  for (final change in [
    'edit',
    'rewrite',
    'reload',
    'move',
    'relink',
    'removed',
    'stop',
    'unmount',
  ]) {
    testWidgets('close rechecks a pending save after $change', (tester) async {
      await mount(tester);
      await save(tester);
      final result = close();
      await tester.pump(Duration.zero);
      switch (change) {
        case 'edit':
          tabs.add(const EditTabText('target', TabTextField.body, 'later'));
        case 'reload':
          tabs.add(const LoadTabs());
        case 'rewrite':
          tabs
            ..add(const EditTabText('target', TabTextField.body, 'later'))
            ..add(const EditTabText('target', TabTextField.body, 'draft'));
        case 'move':
          tabs.add(const MoveTabToPanel('target', 'b'));
        case 'relink':
          tabs.add(UpdateTab(_target.copyWith(collectionNodeId: 'other')));
        case 'removed':
          tree.add(const DeleteNode('node'));
        case 'stop':
          active = false;
        case 'unmount':
          await tester.pumpWidget(const SizedBox.shrink());
      }
      await tester.pump();
      requests.gate.complete();
      await tester.pump(Duration.zero);
      expect(await result, {
        'error': change == 'stop' || change == 'unmount'
            ? 'Session ended'
            : 'Request changed',
      });
      expect(store.removed, isEmpty);
      expect(tabs.state.findTab('target'), isNotNull);
      expect(tabs.state.activeTab, _other);
      expect(find.byType(Dialog), findsNothing);
      await tree.flushPendingSaves();
      await tabs.flushPendingSaves();
    });
  }

  testWidgets('response-only changes preserve the close approval', (
    tester,
  ) async {
    await mount(tester);
    await save(tester);
    final result = close();
    await tester.pump(Duration.zero);
    tabs.add(
      UpdateTab(
        _target.copyWith(
          response: const HttpResponseEntity(
            statusCode: 204,
            body: '',
            headers: {},
            durationMs: 1,
          ),
        ),
      ),
    );
    await tester.pump();
    final received = tabs.state.findTab('target')?.response;
    requests.gate.complete();
    await tester.pump(Duration.zero);
    expect(received?.statusCode, 204);
    expect(await result, {'ok': true});
    expect(store.removed, ['target']);
    expect(tabs.state.activeTab, _other);
    await tabs.flushPendingSaves();
  });

  for (final change in ['edit', 'relink', 'move']) {
    testWidgets('close reports a queued $change refused by TabsBloc', (
      tester,
    ) async {
      await mount(tester);
      await save(tester);
      requests.gate.complete();
      await tree.flushPendingSaves();
      switch (change) {
        case 'edit':
          tabs.add(const EditTabText('target', TabTextField.body, 'later'));
        case 'move':
          tabs.add(const MoveTabToPanel('target', 'b'));
        case 'relink':
          tabs.add(UpdateTab(_target.copyWith(collectionNodeId: null)));
      }
      final result = close();
      await tester.pump(Duration.zero);
      expect(await result, {'error': 'Request changed'});
      expect(store.removed, isEmpty);
      expect(tabs.state.findTab('target'), isNotNull);
      await tabs.flushPendingSaves();
    });
  }

  for (final change in ['none', 'stop', 'relink', 'reload']) {
    testWidgets('an explicit discard belongs to the reviewed tab, $change', (
      tester,
    ) async {
      await mount(tester);
      final result = close();
      await tester.pumpAndSettle();
      expect(await result, {
        'pendingDialog': true,
        'next': 'Review the Getman dialog before continuing',
      });
      expect(store.removed, isEmpty);
      if (change == 'stop') active = false;
      if (change == 'reload') {
        final original = tabs.state.openings['target']!;
        tabs.add(const LoadTabs());
        await tester.pumpAndSettle();
        expect(tabs.state.openings['target'], isNot(same(original)));
      }
      if (change == 'relink') {
        tabs.add(UpdateTab(_target.copyWith(collectionNodeId: 'other')));
        await tester.pump();
      }
      await tester.tap(find.text('CLOSE ANYWAY').hitTestable());
      await tester.pumpAndSettle();
      expect(store.removed, change == 'none' ? ['target'] : isEmpty);
      expect(tabs.state.activeTab, _other);
      await tabs.flushPendingSaves();
    });
  }
}
