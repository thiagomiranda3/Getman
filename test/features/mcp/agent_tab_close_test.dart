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

class _Realtime extends Fake implements RealtimeBloc;
class _Mcp extends Fake implements McpBloc;
class _Settings extends Fake implements SettingsBloc;
class _Environments extends Fake implements EnvironmentsBloc;
class _Journal extends Fake implements RequestJournal;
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

  @override
  Future<List<PanelEntity>> getPanels() async => const [
    PanelEntity(id: 'a', name: 'A', tabs: [_target], activeTabId: 'target'),
    PanelEntity(id: 'b', name: 'B', tabs: [_other], activeTabId: 'other'),
  ];
  @override
  Future<String?> getActivePanelId() async => 'b';
  @override
  Future<void> deleteTabs(List<String> ids) async => removed.addAll(ids);
  @override
  Future<void> putTab(HttpRequestTabEntity tab) async {}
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

  Future<void> mount(WidgetTester tester) async {
    store = _Tabs();
    requests = _Collections();
    active = true;
    tree = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(requests),
      saveCollectionsUseCase: SaveCollectionsUseCase(requests),
    )..add(const LoadCollections());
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
              RepositoryProvider<RequestJournal>.value(value: _Journal()),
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

  Future<void> save(WidgetTester tester) async {
    final saved = executeDesktopCommand(AgentCommand.save, {
      'tab': 'target',
    }, () => active);
    await tester.pump(Duration.zero);
    expect(await saved, {'node': 'node', 'tab': 'target'});
    expect(tree.state.configById['node'], _config);
    expect(requests.disk.single.config?.body, 'previous');
  }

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

  for (final change in ['none', 'stop', 'relink']) {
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
