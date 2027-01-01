// Real tab and collection queues. Save from the editor or panel review while
// the request, its link, or its destination changes in the same turn.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/home/presentation/widgets/main_screen_actions.dart';
import 'package:getman/features/home/presentation/widgets/request_tab_menu.dart';
import 'package:getman/features/scripting/data/repositories/script_trust_repository_impl.dart';
import 'package:getman/features/tabs/data/repositories/request_journal_impl.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/tab_close_plan.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/panel_close_coordinator.dart';
import 'package:getman/features/tabs/presentation/widgets/save_all_coordinator.dart';
import 'package:getman/features/tabs/presentation/widgets/save_request_coordinator.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:hive_ce/hive.dart';
import 'package:mocktail/mocktail.dart';

// Reopen with fresh blocs built solely from the persisted tab and panel data.
class _Tabs extends Fake implements TabsRepository {
  final requests = <String, HttpRequestTabEntity>{'tab': _tab};
  final panels = <String, PanelEntity>{
    'a': _panel,
    'b': const PanelEntity(id: 'b', name: 'Other', tabs: [], activeTabId: ''),
  };
  String active = 'a';

  @override
  Future<List<PanelEntity>> getPanels() async => [
    for (final panel in panels.values)
      panel.copyWith(
        tabs: [for (final tab in panel.tabs) ?requests[tab.tabId]],
      ),
  ];

  @override
  Future<String?> getActivePanelId() async => active;

  @override
  Future<void> putTab(HttpRequestTabEntity tab) async =>
      requests[tab.tabId] = tab;

  @override
  Future<void> putPanel(PanelEntity panel) async => panels[panel.id] = panel;

  @override
  Future<void> deleteTabs(List<String> tabIds) async =>
      requests.removeWhere((id, _) => tabIds.contains(id));

  @override
  Future<void> deletePanels(List<String> panelIds) async =>
      panels.removeWhere((id, _) => panelIds.contains(id));

  @override
  Future<void> savePanelMeta(List<String> order, String activePanelId) async =>
      active = activePanelId;
}

class _Send extends Mock implements SendRequestUseCase;

class _Box<T> extends Mock implements Box<T> {
  final _items = <Object?, T>{};

  @override
  T? get(dynamic key, {T? defaultValue}) => _items[key] ?? defaultValue;

  @override
  Future<void> put(dynamic key, T value) async => _items[key] = value;

  @override
  Future<void> flush() async {}
}

class _Store implements CollectionsRepository {
  List<CollectionNodeEntity> disk = [];
  bool fail = false;
  int writes = 0;
  Completer<void>? pause;

  @override
  Future<List<CollectionNodeEntity>> getCollections() async => disk;

  @override
  Future<void> saveCollections(List<CollectionNodeEntity> collections) async {
    writes++;
    if (pause case final gate?) await gate.future;
    if (fail) throw const PersistenceFailure('write failure');
    disk = collections;
  }
}

// Delay one update before it reaches the real in-memory tree. Allows an
// independent delete or save to overtake it without a fake BLoC state.
class _Queue extends CollectionsBloc {
  new(_Store store)
    : super(
        getCollectionsUseCase: GetCollectionsUseCase(store),
        saveCollectionsUseCase: SaveCollectionsUseCase(store),
      );

  bool hold = false;
  UpdateNodeRequest? pending;

  @override
  void add(CollectionsEvent event) {
    if (event is UpdateNodeRequest && hold && event.id == 'node') {
      pending = event;
      return;
    }
    super.add(event);
  }

  void resume() {
    hold = false;
    add(pending!);
    pending = null;
  }
}

const _config = HttpRequestConfigEntity(
  id: 'original',
  url: 'https://example.test',
  body: 'edited',
  scripts: RequestScripts(preRequest: 'const count = 1;'),
);
const _response = HttpResponseEntity(
  statusCode: 200,
  body: 'baseline',
  headers: {},
  durationMs: 2,
);
const _tab = HttpRequestTabEntity(
  tabId: 'tab',
  config: _config,
  collectionNodeId: 'node',
  collectionName: 'Original',
  response: _response,
);
const _panel = PanelEntity(
  id: 'a',
  name: 'Editor',
  tabs: [_tab],
  activeTabId: 'tab',
);
final _original = CollectionNodeEntity(
  id: 'node',
  name: 'Original',
  isFolder: false,
  config: _config.copyWith(body: 'saved'),
);

typedef _SaveSession = ({
  _Store store,
  _Tabs repository,
  _Queue tree,
  TabsBloc tabs,
  BuildContext shell,
});

void main() {
  late _Store store;
  late _Queue tree;
  late TabsBloc tabs;
  late _Tabs repository;
  late HiveRequestJournal journal;
  late BuildContext shell;

  Future<_SaveSession> mount(
    WidgetTester tester, {
    bool deleted = false,
    Locale? locale,
    void Function(_Tabs)? seed,
  }) async {
    store = _Store()..disk = [_original];
    tree = _Queue(store)..add(const LoadCollections());
    addTearDown(tree.close);
    await tree.stream.firstWhere((s) => !s.isLoading);
    if (deleted) {
      tree.add(const DeleteNode('node'));
      await tree.flushPendingSaves();
    }
    repository = _Tabs();
    seed?.call(repository);
    journal = HiveRequestJournal(_Box<dynamic>());
    tabs = TabsBloc(
      repository: repository,
      sendRequestUseCase: _Send(),
      journal: journal,
    )..add(const LoadTabs());
    addTearDown(tabs.close);
    await tabs.stream.firstWhere((s) => s.tabs.isNotEmpty);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        locale: locale,
        localizationsDelegates: locale == null
            ? null
            : AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<TabsBloc>.value(value: tabs),
              BlocProvider<CollectionsBloc>.value(value: tree),
              RepositoryProvider<TabDirtyChecker>.value(
                value: const TabDirtyChecker(),
              ),
            ],
            child: MainScreenActions(
              child: Builder(
                builder: (context) {
                  shell = context;
                  return const SizedBox();
                },
              ),
            ),
          ),
        ),
      ),
    );
    return (
      store: store,
      repository: repository,
      tree: tree,
      tabs: tabs,
      shell: shell,
    );
  }

  Future<void> choose(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).hitTestable());
    await tester.pumpAndSettle();
  }

  Future<void> review(WidgetTester tester) async {
    unawaited(closePanelWithSavePrompt(shell, 'a'));
    await tester.pumpAndSettle();
    await choose(tester, 'REVIEW & SAVE…');
    await choose(tester, 'SAVE');
  }

  Completer<void> pauseWrites() {
    final gate = store.pause = Completer<void>();
    addTearDown(() {
      store.pause = null;
      if (!gate.isCompleted) gate.complete();
    });
    return gate;
  }

  _reviewedSaveTests(mount, choose, review, pauseWrites);

  group('linked destination guard', () {
    final newer = _config.copyWith(body: 'saved elsewhere');
    const changed = 'The saved request changed. Review it before saving again.';
    const reviewChanged = 'Tabs changed. Review before closing.';

    Future<void> reviewPrompt(WidgetTester tester) async {
      unawaited(closePanelWithSavePrompt(shell, 'a'));
      await tester.pumpAndSettle();
      await choose(tester, 'REVIEW & SAVE…');
      expect(find.text('SAVE').hitTestable(), findsOneWidget);
    }

    Future<void> otherSave(
      WidgetTester tester,
      HttpRequestConfigEntity update,
    ) async {
      tree
        ..hold = false
        ..add(UpdateNodeRequest('node', update));
      await tree.flushPendingSaves();
      await tester.pump();
      expect(tree.state.configById['node'], update);
    }

    for (final queued in [false, true]) {
      testWidgets('panel preserves a newer version, queued=$queued', (
        tester,
      ) async {
        await mount(tester);
        await reviewPrompt(tester);
        if (queued) {
          tree.hold = true;
          await choose(tester, 'SAVE');
          expect(tree.pending, isNotNull);
        }
        await otherSave(tester, newer);
        if (queued) {
          tree.resume();
          await tester.pumpAndSettle();
        } else {
          await choose(tester, 'SAVE');
        }
        expect(tree.state.configById['node'], newer);
        expect(tabs.state.activeTab, _tab);
        expect(find.text(reviewChanged).hitTestable(), findsOneWidget);
        await tree.flushPendingSaves();
        expect(store.disk.single.config, newer);
        expect(store.writes, 1);
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);

        // A new explicit review now includes that newer saved version.
        await review(tester);
        expect(tabs.state.panels.single.id, 'b');
        expect(store.disk.single.config, _config);
      });

      testWidgets(
        'already matching destination needs no second write, queued=$queued',
        (tester) async {
          await mount(tester);
          await reviewPrompt(tester);
          if (queued) {
            tree.hold = true;
            await choose(tester, 'SAVE');
          }
          await otherSave(tester, _config);
          if (queued) {
            tree.resume();
            await tester.pumpAndSettle();
          } else {
            await choose(tester, 'SAVE');
          }
          await tree.flushPendingSaves();
          expect(tabs.state.panels.single.id, 'b');
          expect(store.writes, 1);
          expect(find.byType(SnackBar), findsNothing);
        },
      );
    }

    testWidgets('deletion during review cannot turn Save into a new copy', (
      tester,
    ) async {
      await mount(tester);
      await reviewPrompt(tester);
      tree.add(const DeleteNode('node'));
      await tree.flushPendingSaves();
      await choose(tester, 'SAVE');
      expect(find.byType(NamePromptDialog), findsNothing);
      expect(tabs.state.activeTab, _tab);
      expect(tree.state.configById, isEmpty);
      expect(store.disk, isEmpty);
      expect(find.text(reviewChanged).hitTestable(), findsOneWidget);
    });

    for (final action in ['CANCEL REVIEW', 'DISCARD']) {
      testWidgets('$action stays quiet if only the destination changed', (
        tester,
      ) async {
        await mount(tester);
        await reviewPrompt(tester);
        await otherSave(tester, newer);
        await choose(tester, action);
        expect(tabs.state.panels, hasLength(action == 'DISCARD' ? 1 : 2));
        expect(store.disk.single.config, newer);
        expect(find.byType(SnackBar), findsNothing);
      });
    }

    testWidgets('a folder move, rename and incoming response allow the save', (
      tester,
    ) async {
      await mount(tester);
      await reviewPrompt(tester);
      tree
        ..add(const AddFolder('Folder', id: 'folder'))
        ..add(const MoveNode('node', 'folder'))
        ..add(const RenameNode('node', 'Renamed'));
      tabs
        ..add(
          UpdateTab(
            _tab.copyWith(response: _response.copyWithBody('new response')),
          ),
        )
        ..add(UpdateTab(_tab.copyWith(collectionName: 'Renamed')));
      await tester.pump();
      expect(tabs.state.activeTab!.response?.body, 'new response');
      await choose(tester, 'SAVE');
      expect(tabs.state.panels.single.id, 'b');
      final saved = store.disk.single.children.single;
      expect(saved.name, 'Renamed');
      expect(saved.config, _config);
      expect(find.byType(SnackBar), findsNothing);
      await tabs.flushPendingSaves();
    });

    testWidgets(
      'Save all protects the original target while the tab queue drains',
      (tester) async {
        await mount(tester);
        final other = _config.withId('second');
        tree.add(
          SaveRequestToCollection(
            'Second',
            other.copyWith(body: 'before'),
            id: 'second',
          ),
        );
        await tree.flushPendingSaves();
        tabs.add(AddTab(config: other, collectionNodeId: 'second'));
        await tester.pump();
        tree.add(UpdateNodeRequest('node', newer));
        saveAllTabs(shell);
        await tester.pumpAndSettle();
        expect(tree.state.configById['node'], newer);
        expect(tree.state.configById['second'], other);
        expect(store.disk.singleWhere((n) => n.id == 'node').config, newer);
        expect(store.disk.singleWhere((n) => n.id == 'second').config, other);
        expect(find.textContaining('Saved 1 request'), findsOneWidget);
        expect(find.textContaining(changed), findsOneWidget);
      },
    );

    testWidgets('workspace replacement expires panel Save for an equal node', (
      tester,
    ) async {
      await mount(tester);
      await reviewPrompt(tester);
      tree.add(ReplaceCollections([_original]));
      await tree.flushPendingSaves();
      await tester.pump();
      await choose(tester, 'SAVE');
      expect(tree.state.configById['node'], _original.config);
      expect(tabs.state.activeTab, _tab);
      expect(find.text(reviewChanged).hitTestable(), findsOneWidget);
      await tree.flushPendingSaves();
      expect(store.disk.single.config, _original.config);
    });

    for (final origin in ['editor', 'shell', 'all']) {
      testWidgets('$origin Save stays in the workspace that received it', (
        tester,
      ) async {
        await mount(tester);
        tree.hold = true;
        switch (origin) {
          case 'editor':
            unawaited(saveTabToCollection(shell, 'tab'));
          case 'shell':
            saveFromShell(shell, _tab);
          case 'all':
            saveAllTabs(shell);
        }
        await tester.pump();
        expect(tree.pending, isNotNull);
        final opening = tree.state.workspaceOpening;
        tree.add(ReplaceCollections([_original]));
        await tree.flushPendingSaves();
        expect(tree.state.workspaceOpening, isNot(same(opening)));
        tree.resume();
        await tester.pumpAndSettle();
        expect(tree.state.configById['node'], _original.config);
        expect(tabs.state.activeTab, _tab);
        expect(find.text(changed).hitTestable(), findsOneWidget);
        await tree.flushPendingSaves();
        expect(store.disk.single.config, _original.config);

        // Saving explicitly in this workspace is still possible.
        expect(await saveTabToCollection(shell, 'tab'), isTrue);
        await tree.flushPendingSaves();
        expect(store.disk.single.config, _config);
      });
    }

    testWidgets('a workspace change while naming never creates a copy', (
      tester,
    ) async {
      await mount(tester, deleted: true);
      final result = saveTabToCollection(shell, 'tab');
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('name_prompt_field')),
        'Copy',
      );
      tree.add(const ReplaceCollections([]));
      await tree.flushPendingSaves();
      await tester.pump();
      await choose(tester, 'SAVE');
      expect(await result, isFalse);
      expect(tree.state.collections, isEmpty);
      expect(tabs.state.activeTab, _tab);
      expect(find.text(changed).hitTestable(), findsOneWidget);
      await tree.flushPendingSaves();
      expect(store.disk, isEmpty);
    });

    for (final origin in ['editor', 'shell', 'all']) {
      testWidgets('$origin preserves a changed version before acceptance', (
        tester,
      ) async {
        await mount(tester);
        tree.hold = true;
        Future<bool>? editorResult;
        switch (origin) {
          case 'editor':
            editorResult = saveTabToCollection(shell, 'tab');
          case 'shell':
            saveFromShell(shell, _tab);
          case 'all':
            saveAllTabs(shell);
        }
        await tester.pump();
        expect(tree.pending, isNotNull);
        await otherSave(tester, newer);
        tree.resume();
        await tester.pumpAndSettle();
        expect(tree.state.configById['node'], newer);
        expect(tabs.state.activeTab, _tab);
        if (editorResult != null) expect(await editorResult, isFalse);
        expect(find.text(changed).hitTestable(), findsOneWidget);
        expect(find.text('Nothing to save'), findsNothing);
        await tree.flushPendingSaves();
        expect(store.disk.single.config, newer);
        expect(store.writes, 1);

        // A fresh deliberate Save can replace the current destination.
        expect(await saveTabToCollection(shell, 'tab'), isTrue);
        await tree.flushPendingSaves();
        expect(store.disk.single.config, _config);
      });
    }
  });

  _saveAllTests(mount, pauseWrites);

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('accessible Save name remains stable in $locale', (
      tester,
    ) async {
      await mount(tester, deleted: true, locale: locale);
      final text = lookupAppLocalizations(locale);
      final saving = saveTabToCollection(shell, 'tab');
      await tester.pumpAndSettle();
      final prompt = find.byKey(const ValueKey('name_prompt_field'));
      final field = find.descendant(
        of: prompt,
        matching: find.byType(EditableText),
      );
      final bounds = tester.getRect(prompt);
      final focus = FocusManager.instance.primaryFocus;
      final samples = <(String, String, String)>[];
      void probe() {
        final node = tester.getSemantics(field);
        expect(node, isSemantics(isTextField: true, hasSetTextAction: true));
        samples.add((node.label, node.hint, node.value));
      }

      probe();
      await tester.enterText(prompt, '');
      await tester.pumpAndSettle();
      probe();
      expect(find.text(text.requestName), findsOneWidget);
      const name = 'Synthetic draft';
      tester.semantics.setText(find.semantics.byLabel(text.requestName), name);
      await tester.pump();
      probe();
      await tester.pumpAndSettle();
      probe();
      expect(samples, [
        (text.requestName, '', text.newRequest),
        (text.requestName, '', ''),
        (text.requestName, '', name),
        (text.requestName, '', name),
      ]);
      expect(tester.getRect(prompt), bounds);
      expect(FocusManager.instance.primaryFocus, same(focus));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(await saving, isTrue);
      expect(tabs.state.activeTab!.collectionName, name);
      await tree.flushPendingSaves();
      await tabs.flushPendingSaves();
    });
  }

  testWidgets('saving a linked request includes an edit already queued', (
    tester,
  ) async {
    await mount(tester);
    tabs.add(const EditTabText('tab', TabTextField.body, 'latest'));
    final saving = saveTabToCollection(shell, 'tab');
    await tester.pump();
    expect(await saving, isTrue);
    expect(tree.state.configById['node']?.body, 'latest');
    expect(tree.state.configById['node'], tabs.state.activeTab!.config);
    await tree.flushPendingSaves();
    await tabs.flushPendingSaves();
  });

  for (final duplicate in [false, true]) {
    testWidgets(
      'saving promotes just the chosen Playground, duplicate=$duplicate',
      (tester) async {
        await mount(tester);
        tabs.add(const StartPlayground('tab', createdTabId: 'scratch'));
        await tester.pump();
        final first = tabs.state.activeTab!;
        if (duplicate) {
          tabs.add(const DuplicateTab('scratch'));
          await tester.pump();
          expect(tabs.state.activeTab!.config.id, isNot(first.config.id));
        }
        final scratch = tabs.state.activeTab!;
        expect(scratch.playground, isNotNull);
        final saving = saveTabToCollection(shell, scratch.tabId);
        await tester.pumpAndSettle();
        await choose(tester, 'SAVE');
        expect(await saving, isTrue);
        final linked = tabs.state.activeTab!;
        expect(linked.playground, isNull);
        expect(linked.config, scratch.config);
        expect(tree.state.configById[linked.collectionNodeId], scratch.config);
        expect(tabs.state.tabs.first, _tab);
        if (duplicate) {
          expect(tabs.state.findTab(first.tabId), first);
        }
        await tree.flushPendingSaves();
        await tabs.flushPendingSaves();
      },
    );
  }

  for (final deleted in [false, true]) {
    testWidgets('wait for pending SAVE, destination deleted=$deleted', (
      tester,
    ) async {
      await mount(tester);
      tree.hold = true;
      await review(tester);
      expect(tree.pending, isNotNull);
      expect(tabs.state.panels, hasLength(2));
      if (deleted) tree.add(const DeleteNode('node'));
      tree.resume();
      await tester.pump();
      if (deleted) {
        expect(tabs.state.activeTab, _tab);
        expect(tree.state.collections, isEmpty);
        await tester.pumpAndSettle();
        expect(
          find.text('Tabs changed. Review before closing.').hitTestable(),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);
      } else {
        expect(tree.state.configById['node'], _config);
        expect(tabs.state.panels.single.id, 'b');
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);
      }
      await tree.flushPendingSaves();
    });
  }

  testWidgets('a new panel name retires its pending review save', (
    tester,
  ) async {
    await mount(tester);
    tree.hold = true;
    await review(tester);
    expect(tree.pending, isNotNull);
    tabs.add(const RenamePanel('a', 'Latest'));
    await tester.pump();
    tree.resume();
    await tester.pump();
    expect(tabs.state.activePanel?.name, 'Latest');
    expect(tabs.state.activeTab, _tab);
    expect(tree.state.configById['node'], _original.config);
    await tester.pumpAndSettle();
    expect(find.text(english.panelCloseChanged).hitTestable(), findsOneWidget);
    await tree.flushPendingSaves();
    expect(store.writes, 0);
  });

  testWidgets('an edit during pending SAVE keeps its panel open', (
    tester,
  ) async {
    await mount(tester);
    tree.hold = true;
    await review(tester);
    tabs.add(const EditTabText('tab', TabTextField.body, 'later'));
    await tester.pump();
    tree.resume();
    await tester.pump();
    expect(tabs.state.panels, hasLength(2));
    expect(tabs.state.activeTab!.config.body, 'later');
    expect(tree.state.configById['node'], _config);
    await tester.pumpAndSettle();
    expect(find.text('Tabs changed. Review before closing.'), findsOneWidget);
    await tree.flushPendingSaves();
    await tabs.flushPendingSaves();
  });

  Future<void> closeClean(WidgetTester tester) async {
    unawaited(closePanelWithSavePrompt(shell, 'a'));
    await tester.pumpAndSettle();
    await choose(tester, 'CLOSE');
  }

  Future<void> closeViaMenu(WidgetTester tester, String action) async {
    showRequestTabMenu(shell, Offset.zero, tabs.state.activeTab!.tabId, () {});
    await tester.pumpAndSettle();
    await choose(tester, action);
  }

  Future<void> failSaving(WidgetTester tester) async {
    store.fail = true;
    await saveTabToCollection(shell, 'tab');
    await expectLater(
      tree.flushPendingSaves(),
      throwsA(isA<PersistenceFailure>()),
    );
    await tester.pump();
    expect(tree.state.saveFailed, isTrue);
  }

  testWidgets('Close shortcut waits for the linked draft, never a later edit', (
    tester,
  ) async {
    await mount(tester);
    final gate = pauseWrites();
    await saveTabToCollection(shell, 'tab');
    await tester.pump();
    Actions.invoke(shell, const CloseTabIntent());
    await tester.pump();
    final active = tabs.state.activeTab;
    tabs.add(const EditTabText('tab', TabTextField.body, 'new draft'));
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(active, _tab);
    expect(store.disk.single.config, _config);
    expect(tabs.state.activeTab!.config.body, 'new draft');
    expect(find.byType(Dialog), findsNothing);
    await tabs.flushPendingSaves();
  });

  testWidgets('Close shortcut cannot discard typing queued in the same turn', (
    tester,
  ) async {
    await mount(tester);
    await saveTabToCollection(shell, 'tab');
    await tree.flushPendingSaves();
    tabs.add(const EditTabText('tab', TabTextField.body, 'just typed'));
    Actions.invoke(shell, const CloseTabIntent());
    await tester.pump();
    expect(tabs.state.activeTab?.config.body, 'just typed');
    expect(tabs.canReopenClosedTab, isFalse);
    await tabs.flushPendingSaves();
  });

  testWidgets(
    'Close shortcut after a failed write requires deliberate discard',
    (tester) async {
      await mount(tester);
      await failSaving(tester);
      Actions.invoke(shell, const CloseTabIntent());
      await tester.pumpAndSettle();
      expect(tabs.state.activeTab, _tab);
      await choose(tester, 'CANCEL');
      expect(tabs.state.activeTab, _tab);
      Actions.invoke(shell, const CloseTabIntent());
      await tester.pumpAndSettle();
      await choose(tester, 'CLOSE ANYWAY');
      expect(tabs.state.tabs, isEmpty);
      expect(store.writes, 1);
      tabs.add(const ReopenClosedTab());
      await tester.pump();
      expect(tabs.state.activeTab, _tab);
    },
  );

  _savedTabTests(mount, pauseWrites, closeViaMenu);

  testWidgets('Close saved tabs leaves failed drafts until Retry', (
    tester,
  ) async {
    await mount(tester);
    await failSaving(tester);
    tabs.add(const AddTab());
    await tester.pump();
    await closeViaMenu(tester, 'CLOSE SAVED TABS');
    expect(tabs.state.tabs, [_tab]);
    expect(store.writes, 1);
    expect(find.byType(Dialog), findsNothing);
    store.fail = false;
    await tree.flushPendingSaves();
    await closeViaMenu(tester, 'CLOSE SAVED TABS');
    expect(tabs.state.tabs, isEmpty);
    expect(store.disk.single.config, _config);
    tabs.add(const ReopenClosedTab());
    await tester.pump();
    expect(tabs.state.activeTab, _tab);
  });

  testWidgets('Close saved tabs cannot close a new selection during a write', (
    tester,
  ) async {
    await mount(tester);
    final gate = pauseWrites();
    await saveTabToCollection(shell, 'tab');
    await tester.pump();
    await closeViaMenu(tester, 'CLOSE SAVED TABS');
    final before = tabs.state.activeTab;
    tabs.add(const AddTab());
    await tester.pump();
    final newTab = tabs.state.activeTab;
    gate.complete();
    await tester.pumpAndSettle();
    expect(before, _tab);
    expect(tabs.state.tabs, [newTab]);
    expect(tabs.state.activeTab, newTab);
    expect(store.disk.single.config, _config);
    expect(tabs.canReopenClosedTab, isTrue);
  });

  testWidgets('Close saved tabs preserves a tab selected while saving', (
    tester,
  ) async {
    await mount(tester);
    tabs.add(const AddTab());
    await tester.pump();
    final second = tabs.state.activeTab!;
    tabs.add(const ActivateTab('tab'));
    await tester.pump();
    final gate = pauseWrites();
    await saveTabToCollection(shell, 'tab');
    await tester.pump();
    await closeViaMenu(tester, 'CLOSE SAVED TABS');
    tabs.add(ActivateTab(second.tabId));
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(tabs.state.tabs, [second]);
    expect(tabs.state.activeTab, second);
    expect(store.disk.single.config, _config);
  });

  testWidgets('a redundant failed write cannot make a saved tab dirty', (
    tester,
  ) async {
    await mount(tester);
    await saveTabToCollection(shell, 'tab');
    await tree.flushPendingSaves();
    expect(store.disk.single.config, _config);
    await failSaving(tester);
    Actions.invoke(shell, const CloseTabIntent());
    await tester.pumpAndSettle();
    expect(tabs.state.tabs, isEmpty);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('a pristine tab closes without flushing an unrelated save', (
    tester,
  ) async {
    await mount(tester);
    await saveTabToCollection(shell, 'tab');
    tabs.add(const AddTab());
    await tester.pump();
    Actions.invoke(shell, const CloseTabIntent());
    await tester.pump();
    expect(tabs.state.tabs, [_tab]);
    expect(store.writes, 0);
    await tree.flushPendingSaves();
  });

  for (final panel in [false, true]) {
    testWidgets(
      'an identical edit in memory is not a durable copy, panel=$panel',
      (tester) async {
        final persisted = _tab.copyWith(
          tabId: 'copy',
          config: _original.config,
        );
        await mount(
          tester,
          seed: (db) {
            db.requests['copy'] = persisted;
            final id = panel ? 'b' : 'a';
            db.panels[id] = db.panels[id]!.copyWith(
              tabs: [if (!panel) _tab, persisted],
              activeTabId: 'copy',
            );
          },
        );
        tabs.add(const EditTabText('copy', TabTextField.body, 'edited'));
        await tester.pump();
        expect(tabs.state.findTab('copy')!.config, _config);
        expect(repository.requests['copy'], persisted);
        final gate = pauseWrites();
        store.fail = true;
        await saveTabToCollection(shell, 'tab');
        await tester.pump();
        if (panel) {
          await closeClean(tester);
        } else {
          await closeViaMenu(tester, 'CLOSE OTHERS');
        }
        final before = repository.requests['tab'];
        gate.complete();
        await tester.pumpAndSettle();
        // Simulate a crash before the other tab's debounce timer fires.
        final restored = TabsBloc(
          repository: repository,
          sendRequestUseCase: _Send(),
        )..add(const LoadTabs());
        addTearDown(restored.close);
        await tester.pump();
        expect(store.disk, [_original]);
        expect(repository.requests['copy'], persisted);
        expect(restored.state.findTab('tab')?.config, _config);
        expect(before, _tab);
        expect(tree.state.saveFailed, isTrue);
        expect(tabs.state.findTab('tab'), _tab);
        store.fail = false;
        await tree.flushPendingSaves();
        if (panel) {
          await closeClean(tester);
        } else {
          await closeViaMenu(tester, 'CLOSE OTHERS');
        }
        expect(store.disk.single.config, _config);
        expect(repository.requests.containsKey('tab'), isFalse);
        expect(tabs.state.findTab('copy')?.config, _config);
        await tabs.flushPendingSaves();
      },
    );
  }

  testWidgets('Close others asks before discarding a failed draft', (
    tester,
  ) async {
    await mount(tester);
    await failSaving(tester);
    tabs.add(const AddTab());
    await tester.pump();
    await closeViaMenu(tester, 'CLOSE OTHERS');
    expect(tabs.state.tabs, hasLength(2));
    await choose(tester, 'CLOSE ANYWAY');
    expect(tabs.state.tabs.single.tabId, isNot('tab'));
    expect(store.writes, 1);
  });

  for (final edit in [false, true]) {
    testWidgets('Save on close waits for local storage, edit=$edit', (
      tester,
    ) async {
      await mount(tester);
      final gate = pauseWrites();
      await review(tester);
      final whileSaving = tabs.state;
      final diskBefore = store.disk.single;
      if (edit) {
        tabs.add(const EditTabText('tab', TabTextField.body, 'while saving'));
        await tester.pump();
      }
      gate.complete();
      await tester.pumpAndSettle();
      expect(whileSaving.activeTab, _tab);
      expect(diskBefore, _original);
      expect(store.disk.single.config, _config);
      if (edit) {
        expect(tabs.state.panels, hasLength(2));
        expect(tabs.state.activeTab!.config.body, 'while saving');
        expect(
          find.text('Tabs changed. Review before closing.'),
          findsOneWidget,
        );
        await tabs.flushPendingSaves();
        expect(repository.requests['tab']!.config.body, 'while saving');
      } else {
        expect(tabs.state.panels.single.id, 'b');
        expect(repository.requests, isEmpty);
        expect(find.byType(SnackBar), findsNothing);
      }
    });
  }

  for (final deleted in [false, true]) {
    testWidgets('failed save on close preserves the draft across restart and '
        'Retry, deleted=$deleted', (tester) async {
      await mount(tester, deleted: deleted);
      final before = store.writes;
      store.fail = true;
      await review(tester);
      if (deleted) await choose(tester, 'SAVE');
      expect(tabs.state.panels, hasLength(2));
      final copy = tree.state.collections.single;
      expect(tree.state.saveFailed, isTrue);
      expect(store.disk, deleted ? isEmpty : [_original]);
      expect(find.byType(SnackBar), findsNothing);
      expect(tabs.state.activeTab!.collectionNodeId, copy.id);

      // Even though the in-memory tree matches, another explicit close
      // must still offer a choice. Cancelling never starts another write.
      unawaited(closePanelWithSavePrompt(shell, 'a'));
      await tester.pumpAndSettle();
      expect(find.text('REVIEW & SAVE…'), findsOneWidget);
      await choose(tester, 'CANCEL');
      expect(tabs.state.panels, hasLength(2));
      expect(store.writes, before + 1);
      await tabs.flushPendingSaves();
      final restored = TabsBloc(
        repository: repository,
        sendRequestUseCase: _Send(),
      )..add(const LoadTabs());
      addTearDown(restored.close);
      await tester.pump();
      expect(restored.state.activeTab!.config, copy.config);
      expect(restored.state.activeTab!.collectionNodeId, copy.id);
      expect(restored.canReopenClosedTab, isFalse);

      store.fail = false;
      await tree.flushPendingSaves();
      expect(tree.state.saveFailed, isFalse);
      expect(store.disk, [copy]);
      await closeClean(tester);
      expect(tabs.state.panels.single.id, 'b');
      expect(store.writes, before + 2);
      tabs.add(const ReopenClosedTab());
      await tester.pump();
      expect(tabs.state.activeTab!.collectionNodeId, copy.id);
      expect(tabs.state.activeTab!.config, copy.config);
      final reopened = _Queue(store)..add(const LoadCollections());
      addTearDown(reopened.close);
      await tester.pump();
      expect(reopened.state.configById[copy.id], copy.config);
      expect(find.byType(SnackBar), findsNothing);
    });
  }

  for (final closing in [false, true]) {
    testWidgets('a queued edit survives name confirmation, closing=$closing', (
      tester,
    ) async {
      await mount(tester, deleted: true);
      if (closing) {
        await review(tester);
      } else {
        unawaited(saveTabToCollection(shell, 'tab'));
        await tester.pumpAndSettle();
      }
      final save = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'SAVE').hitTestable(),
      );
      // Same synchronous turn as pressing Save, before BLoC consumes the edit.
      tabs.add(const EditTabText('tab', TabTextField.body, 'queued'));
      save.onPressed!();
      await tester.pump();
      expect(tabs.state.panels, hasLength(2));
      expect(tabs.state.activeTab!.config.body, 'queued');
      if (!closing) {
        expect(
          tree.state.collections.single.config,
          tabs.state.activeTab!.config,
        );
      } else {
        expect(tree.state.collections, isEmpty);
        expect(tabs.state.activeTab!.collectionNodeId, 'node');
        await tester.pumpAndSettle();
        expect(
          find.text('Tabs changed. Review before closing.'),
          findsOneWidget,
        );
      }
      await tree.flushPendingSaves();
      await tabs.flushPendingSaves();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('saving a copy then restoring the original isolates local data', (
    tester,
  ) async {
    await mount(tester, deleted: true);
    final trust = ScriptTrustRepositoryImpl(_Box<String>());
    await trust.trust(_config.id, _config.scripts);
    await journal.checkpoint(_original.config!, name: 'Before deletion');
    await journal.setBaseline(_config.id, _response);
    final saving = saveTabToCollection(shell, 'tab');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('name_prompt_field')),
      'Copy',
    );
    await choose(tester, 'SAVE');
    await saving;
    final linked = tabs.state.activeTab!;
    final copy = tree.state.collections.single;
    expect(copy.id, isNot(_original.id));
    expect(copy.config, linked.config);
    expect(linked.config.withId(_config.id), _config);
    expect(linked.collectionNodeId, copy.id);
    expect(linked.requestRevision, _tab.requestRevision);
    expect(linked.response, _response);
    tree.add(
      RestoreNodeSubtree(
        node: _original,
        ancestorIds: const [],
        siblingIndex: 0,
      ),
    );
    await tree.flushPendingSaves();
    expect(store.disk, containsAll([copy, _original]));
    expect(
      await trust.isTrusted(linked.config.id, linked.config.scripts),
      isFalse,
    );
    expect(await trust.isTrusted(_config.id, _config.scripts), isTrue);
    expect(await journal.revisions(linked.config.id), isEmpty);
    expect(
      (await journal.revisions(_config.id)).single.name,
      'Before deletion',
    );
    expect(await journal.baseline(linked.config.id), isNull);
    expect(await journal.baseline(_config.id), _response);
    await tabs.flushPendingSaves();
  });
}

void _savedTabTests(
  Future<_SaveSession> Function(WidgetTester, {void Function(_Tabs)? seed})
  mount,
  Completer<void> Function() pauseWrites,
  Future<void> Function(WidgetTester, String) closeViaMenu,
) {
  const blank = HttpRequestTabEntity(
    tabId: 'blank',
    config: HttpRequestConfigEntity(id: 'blank'),
  );
  const dirty = HttpRequestTabEntity(
    tabId: 'dirty',
    config: HttpRequestConfigEntity(id: 'dirty', body: 'keep'),
  );
  Future<_SaveSession> start(WidgetTester tester) => mount(
    tester,
    seed: (db) {
      db.requests.addAll({'blank': blank, 'dirty': dirty});
      db.panels['a'] = _panel.copyWith(tabs: [_tab, blank, dirty]);
    },
  );

  Future<Completer<void>> closing(WidgetTester tester, _SaveSession app) async {
    final gate = pauseWrites();
    expect(await saveTabToCollection(app.shell, 'tab'), isTrue);
    await tester.pump();
    await closeViaMenu(tester, 'CLOSE SAVED TABS');
    expect(app.tree.unconfirmedRequestIds, contains('node'));
    expect(app.tabs.state.tabs, [_tab, blank, dirty]);
    return gate;
  }

  group('Close saved tabs', () {
    for (final selection in [false, true]) {
      testWidgets('the final queue respects a new '
          '${selection ? 'selection' : 'collection edit'}', (tester) async {
        final app = await start(tester);
        expect(await saveTabToCollection(app.shell, 'tab'), isTrue);
        await app.tree.flushPendingSaves();
        showRequestTabMenu(app.shell, Offset.zero, 'tab', () {});
        await tester.pumpAndSettle();
        final item = tester.widget<PopupMenuItem<VoidCallback>>(
          find.byKey(const ValueKey('tab_context_close_saved')).hitTestable(),
        );
        // Trigger the command before the queued event updates either bloc.
        if (selection) {
          app.tabs.add(const ActivateTab('blank'));
        } else {
          app.tree.add(UpdateNodeRequest('node', _config.copyWith(body: 'B')));
        }
        item.value!();
        await tester.pump();
        final kept = selection ? blank : _tab;
        expect(app.tabs.state.tabs, [kept, dirty]);
        expect(app.tabs.state.activeTab, kept);
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
        await app.tree.flushPendingSaves();
      });
    }

    testWidgets('a reopening survives even after leaving it', (tester) async {
      final app = await start(tester);
      final tabs = app.tabs;
      final before = tabs.openRevision(_tab);
      final gate = await closing(tester, app);
      tabs.add(const RemoveTab('tab'));
      await tester.pump();
      expect(tabs.state.findTab('tab'), isNull);
      tabs.add(const ReopenClosedTab());
      await tester.pump();
      expect(tabs.state.activeTab, _tab);
      expect(tabs.openRevision(_tab), isNot(before));
      tabs.add(const ActivateTab('dirty'));
      await tester.pump();
      gate.complete();
      await tester.pump();
      expect(tabs.state.tabs, [_tab, dirty]);
      expect(tabs.state.activeTab, dirty);
      await tabs.flushPendingSaves();
      expect(app.repository.requests.keys, unorderedEquals(['tab', 'dirty']));
      tabs.add(const ReopenClosedTab());
      await tester.pump();
      expect(tabs.state.activeTab, blank);
    });

    testWidgets('undoing an edit keeps the new revision', (tester) async {
      final app = await start(tester);
      final gate = await closing(tester, app);
      app.tabs
        ..add(const EditTabText('tab', TabTextField.body, 'typed'))
        ..add(EditTabText('tab', TabTextField.body, _config.body));
      await tester.pump();
      final edited = app.tabs.state.activeTab!;
      expect(edited.config, _config);
      expect(edited.requestRevision, 2);
      gate.complete();
      await tester.pump();
      expect(app.tabs.state.tabs, [edited, dirty]);
      expect(app.tabs.state.activeTab, edited);
      await app.tabs.flushPendingSaves();
    });

    testWidgets('an identical destination is still a different link', (
      tester,
    ) async {
      final app = await start(tester);
      app.tree.add(const SaveRequestToCollection('B', _config, id: 'other'));
      await app.tree.flushPendingSaves();
      final gate = await closing(tester, app);
      final relinked = _tab.copyWith(collectionNodeId: 'other');
      app.tabs.add(UpdateTab(relinked));
      await tester.pump();
      expect(app.tabs.state.activeTab, relinked);
      expect(app.tree.state.configById['other'], _config);
      gate.complete();
      await tester.pump();
      expect(app.tabs.state.tabs, [relinked, dirty]);
      await app.tabs.flushPendingSaves();
    });

    testWidgets('a fresh workspace protects only the linked tab', (
      tester,
    ) async {
      final app = await start(tester);
      final gate = await closing(tester, app);
      app.tree.add(const CollectionWorkspaceChanged());
      await tester.pump();
      gate.complete();
      await tester.pump();
      expect(app.tabs.state.tabs, [_tab, dirty]);
    });

    testWidgets('switching away and back preserves the new selection', (
      tester,
    ) async {
      final app = await start(tester);
      final gate = await closing(tester, app);
      app.tabs
        ..add(const ActivateTab('blank'))
        ..add(const ActivateTab('tab'));
      await tester.pump();
      gate.complete();
      await tester.pump();
      expect(app.tabs.state.tabs, [_tab, dirty]);
      expect(app.tabs.state.activeTab, _tab);
    });

    testWidgets('switching panels keeps that panel and its last selection', (
      tester,
    ) async {
      final app = await start(tester);
      final gate = await closing(tester, app);
      app.tabs
        ..add(const ActivateTab('blank'))
        ..add(const SetActivePanel('b'));
      await tester.pump();
      gate.complete();
      await tester.pump();
      final from = app.tabs.state.panels.byId('a')!;
      expect(from.tabs, [blank, dirty]);
      expect(from.activeTabId, blank.tabId);
      expect(app.tabs.state.activePanelId, 'b');
    });

    testWidgets('a response change keeps the request eligible', (tester) async {
      final app = await start(tester);
      final gate = await closing(tester, app);
      app.tabs.add(UpdateTab(_tab.copyWith(response: null)));
      await tester.pump();
      expect(app.tabs.state.activeTab!.response, isNull);
      gate.complete();
      await tester.pump();
      expect(app.tabs.state.tabs, [dirty]);
      await app.tabs.flushPendingSaves();
    });
  });
}

void _saveAllTests(
  Future<_SaveSession> Function(WidgetTester) mount,
  Completer<void> Function() pauseWrites,
) {
  testWidgets('Save all waits for the last edit and a local write, once', (
    tester,
  ) async {
    final (:tabs, :shell, :tree, :store, repository: _) = await mount(tester);
    final gate = pauseWrites();
    tabs.add(const EditTabText('tab', TabTextField.body, 'latest'));
    saveAllTabs(shell);
    await tester.pump();
    expect(tree.state.configById['node']?.body, 'latest');
    expect(find.byType(SnackBar), findsNothing);
    saveAllTabs(shell);
    await tester.pump();
    expect(tree.state.configById['node']?.body, 'latest');
    expect(store.disk.single, _original);
    expect(store.writes, 1);
    expect(find.byType(SnackBar), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();
    expect(store.disk.single.config, tabs.state.activeTab!.config);
    expect(find.text('Saved 1 request'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(store.writes, 1);
    await tabs.flushPendingSaves();
  });

  testWidgets('Save all skips a destination removed before acceptance', (
    tester,
  ) async {
    final (:tabs, :shell, :tree, :store, repository: _) = await mount(tester);
    tree.hold = true;
    saveAllTabs(shell);
    await tester.pump();
    expect(tree.pending, isNotNull);
    expect(find.byType(SnackBar), findsNothing);
    tree
      ..add(const DeleteNode('node'))
      ..resume();
    await tester.pumpAndSettle();
    expect(find.textContaining('Saved 1 request'), findsNothing);
    expect(find.textContaining('1 unlinked tab skipped'), findsOneWidget);
    expect(tabs.state.activeTab, _tab);
    await tree.flushPendingSaves();
    expect(store.disk, isEmpty);
  });

  testWidgets('Save all leaves the error to Retry, including repeated saves', (
    tester,
  ) async {
    final (:tabs, :shell, :tree, :store, repository: _) = await mount(tester);
    store.fail = true;
    saveAllTabs(shell);
    await tester.pumpAndSettle();
    expect(tree.state.saveFailed, isTrue);
    expect(store.disk.single, _original);
    expect(tree.state.configById['node'], _config);
    saveAllTabs(shell);
    await tester.pumpAndSettle();
    expect(store.writes, 1);
    expect(find.byType(SnackBar), findsNothing);
    expect(tabs.state.activeTab, _tab);

    store.fail = false;
    await tree.flushPendingSaves();
    expect(tree.state.saveFailed, isFalse);
    expect(store.disk.single.config, _config);
    expect(store.writes, 2);
    saveAllTabs(shell);
    await tester.pumpAndSettle();
    expect(find.text('Nothing to save'), findsOneWidget);
    expect(store.writes, 2);
  });

  testWidgets('Save all repeats during partial acceptance count survivors', (
    tester,
  ) async {
    final (:tabs, :shell, :tree, :store, repository: _) = await mount(tester);
    final next = _config.withId('second');
    tree.add(
      SaveRequestToCollection(
        'Second',
        next.copyWith(body: 'old'),
        id: 'second',
      ),
    );
    await tree.flushPendingSaves();
    tabs.add(AddTab(config: next, collectionNodeId: 'second'));
    await tester.pump();
    tree.hold = true;
    saveAllTabs(shell);
    await tester.pump();
    final pending = tree.pending;
    expect(tree.state.configById['second'], next);
    saveAllTabs(shell);
    await tester.pump();
    final repeated = tree.pending;
    tree
      ..add(const DeleteNode('node'))
      ..resume();
    await tester.pumpAndSettle();
    expect(repeated, same(pending));
    expect(
      find.text('Saved 1 request · 1 unlinked tab skipped'),
      findsOneWidget,
    );
    expect(store.disk.single.config, next);
    expect(store.writes, 2);
  });

  testWidgets(
    'a second Save all can persist an edit during a slow first save',
    (tester) async {
      final (:tabs, :shell, :store, tree: _, repository: _) = await mount(
        tester,
      );
      final gate = pauseWrites();
      saveAllTabs(shell);
      await tester.pump();
      tabs.add(const EditTabText('tab', TabTextField.body, 'newer'));
      saveAllTabs(shell);
      await tester.pump();
      final firstWrites = store.writes;
      gate.complete();
      await tester.pumpAndSettle();
      expect(firstWrites, 1);
      expect(store.writes, 2);
      expect(store.disk.single.config?.body, 'newer');
      expect(find.text('Saved 1 request'), findsOneWidget);
      await tabs.flushPendingSaves();
    },
  );
}

void _reviewedSaveTests(
  Future<_SaveSession> Function(
    WidgetTester, {
    bool deleted,
    void Function(_Tabs)? seed,
  })
  mount,
  Future<void> Function(WidgetTester, String) choose,
  Future<void> Function(WidgetTester) review,
  Completer<void> Function() pauseWrites,
) {
  group('reviewed save', () {
    testWidgets('a clean shell Save does not enqueue a redundant write', (
      tester,
    ) async {
      final app = await mount(
        tester,
        seed: (repository) {
          repository.requests['tab'] = _tab.copyWith(config: _original.config);
        },
      );
      Actions.invoke(app.shell, const SaveRequestIntent());
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text(english.nothingToSave), findsOneWidget);
      await app.tree.flushPendingSaves();
      expect(app.store.writes, 0);
    });

    testWidgets(
      'shell Save includes the first edit before the dirty flag appears',
      (tester) async {
        final app = await mount(
          tester,
          seed: (repository) {
            repository.requests['tab'] = _tab.copyWith(
              config: _original.config,
            );
          },
        );
        expect(
          app.tree.state.configById['node'],
          app.tabs.state.activeTab!.config,
        );
        app.tabs.add(const EditTabText('tab', TabTextField.body, 'queued'));
        Actions.invoke(app.shell, const SaveRequestIntent());
        await tester.pump();
        expect(app.tabs.state.activeTab!.config.body, 'queued');
        expect(app.tree.state.configById['node']?.body, 'queued');
        expect(find.text(english.nothingToSave), findsNothing);
        await app.tabs.flushPendingSaves();
        await app.tree.flushPendingSaves();
      },
    );

    testWidgets('repeating Save while naming keeps one prompt and one draft', (
      tester,
    ) async {
      final app = await mount(tester, deleted: true);
      final first = saveTabToCollection(app.shell, 'tab');
      final repeated = saveTabToCollection(app.shell, 'tab');
      await tester.pumpAndSettle();
      expect(
        find.byType(NamePromptDialog, skipOffstage: false),
        findsOneWidget,
      );
      await choose(tester, 'CANCEL');
      expect(await first, isFalse);
      expect(await repeated, isFalse);
      expect(app.tree.state.collections, isEmpty);
      expect(app.tabs.state.activeTab, _tab);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets(
      'the panel event checks for reopens already queued after approval',
      (tester) async {
        final app = await mount(tester);
        final plan = TabClosePlan(
          app.tabs.state.activePanel!,
          openings: app.tabs.state.openings,
        );
        app.tabs
          ..add(const RemoveTab('tab'))
          ..add(const ReopenClosedTab())
          ..add(RemovePanel('a', approval: plan));
        await tester.pump();
        expect(app.tabs.state.panels, hasLength(2));
        expect(app.tabs.state.findTab('tab'), _tab);
      },
    );

    testWidgets('a queued edit cannot promote a different Playground', (
      tester,
    ) async {
      final app = await mount(tester);
      app.tabs.add(const StartPlayground('tab', createdTabId: 'scratch'));
      await tester.pump();
      final result = saveTabToCollection(app.shell, 'scratch');
      await tester.pumpAndSettle();
      final submit = tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'SAVE'))
          .onPressed!;
      app.tabs.add(
        const EditTabText('scratch', TabTextField.body, 'temporary'),
      );
      submit();
      await tester.pump();
      expect(await result, isFalse);
      expect(app.tabs.state.findTab('scratch')!.config.body, 'temporary');
      expect(app.tabs.state.findTab('scratch')!.playground, isNotNull);
      expect(app.tree.state.collections, [_original]);
      await app.tabs.flushPendingSaves();
      expect(app.repository.requests.containsKey('scratch'), isFalse);
      await tester.pumpAndSettle();
      expect(find.text(english.saveDraftChanged), findsOneWidget);
    });

    for (final change in ['edit', 'remove']) {
      testWidgets('the tree accepts the copy before a late $change', (
        tester,
      ) async {
        final app = await mount(tester, deleted: true);
        final result = saveTabToCollection(app.shell, 'tab');
        await tester.pumpAndSettle();
        final accepted = Completer<CollectionNodeEntity>();
        final subscription = app.tree.stream.listen((state) {
          if (accepted.isCompleted || state.collections.isEmpty) return;
          final copy = state.collections.single;
          accepted.complete(copy);
          if (change == 'remove') {
            app.tree.add(DeleteNode(copy.id));
          } else {
            app.tabs.add(const EditTabText('tab', TabTextField.body, 'later'));
          }
        });
        addTearDown(subscription.cancel);
        await choose(tester, 'SAVE');
        expect(accepted.isCompleted, isTrue);
        expect(await result, isFalse);
        final tab = app.tabs.state.findTab('tab')!;
        expect(tab.collectionNodeId, 'node');
        expect(tab.config.id, _config.id);
        if (change == 'edit') {
          expect(tab.config.body, 'later');
          expect(app.tree.state.collections, [await accepted.future]);
          expect(find.text(english.copyNotLinked), findsOneWidget);
        } else {
          expect(tab.config, _config);
          expect(app.tree.state.collections, isEmpty);
          expect(find.text(english.copyNotLinked), findsNothing);
        }
        await app.tabs.flushPendingSaves();
        await app.tree.flushPendingSaves();
      });
    }

    for (final source in ['reopened', 'restored', 'playground']) {
      testWidgets('keep the $source draft on a stale name confirmation', (
        tester,
      ) async {
        final app = await mount(tester, deleted: source != 'playground');
        if (source == 'playground') {
          app.tabs.add(const StartPlayground('tab', createdTabId: 'scratch'));
          await tester.pump();
        }
        final tab = app.tabs.state.activeTab!;
        final result = saveTabToCollection(app.shell, tab.tabId);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('name_prompt_field')),
          'Copy',
        );
        switch (source) {
          case 'reopened':
            app.tabs
              ..add(const RemoveTab('tab'))
              ..add(const ReopenClosedTab());
          case 'restored':
            app.tree.add(
              RestoreNodeSubtree(
                node: _original,
                ancestorIds: const [],
                siblingIndex: 0,
              ),
            );
          case 'playground':
            app.tabs.add(
              const EditTabText('scratch', TabTextField.body, 'Later edit'),
            );
        }
        await tester.pump();
        final latest = app.tabs.state.activeTab!;
        expect(latest.tabId, tab.tabId);
        final before = app.tree.state.collections;
        await choose(tester, 'SAVE');
        expect(await result, isFalse);
        expect(app.tree.state.collections, before);
        expect(app.tabs.state.activeTab, latest);
        expect(find.byType(SnackBar), findsOneWidget);
        await app.tree.flushPendingSaves();
        await app.tabs.flushPendingSaves();
      });
    }

    testWidgets('an earlier panel save cannot close a reopened tab', (
      tester,
    ) async {
      final app = await mount(tester);
      final gate = pauseWrites();
      await review(tester);
      expect(app.tree.state.configById['node'], _config);
      expect(app.store.writes, 1);
      app.tabs
        ..add(const RemoveTab('tab'))
        ..add(const ReopenClosedTab());
      await tester.pump();
      expect(app.tabs.state.activeTab, _tab);
      gate.complete();
      await tester.pump();
      expect(app.tabs.state.findTab('tab'), _tab);
      expect(app.tabs.state.panels, hasLength(2));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);
    });
  });
}
