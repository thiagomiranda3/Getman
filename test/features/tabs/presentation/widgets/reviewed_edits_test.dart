// Confirm changes through the real dialogs. The repository can delay a
// removal without blocking the next explicit tab selection.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/playground_bar.dart';
import 'package:getman/features/tabs/presentation/widgets/request_time_machine.dart';

const _source = HttpRequestTabEntity(
  tabId: 'source',
  collectionNodeId: 'node',
  config: HttpRequestConfigEntity(id: 'request', body: 'draft'),
);
const _other = HttpRequestTabEntity(
  tabId: 'other',
  config: HttpRequestConfigEntity(id: 'other'),
);

class _Tabs extends Fake implements TabsRepository {
  Completer<void>? delay;
  @override
  Future<List<PanelEntity>> getPanels() async => const [
    PanelEntity(
      id: 'a',
      name: 'Main',
      tabs: [_source, _other],
      activeTabId: 'source',
    ),
  ];
  @override
  Future<String?> getActivePanelId() async => 'a';
  @override
  Future<void> putTab(HttpRequestTabEntity tab) async {}
  @override
  Future<void> putPanel(PanelEntity panel) async {}
  @override
  Future<void> savePanelMeta(List<String> ids, String active) async {}
  @override
  Future<void> deleteTabs(List<String> ids) async {
    await delay?.future;
  }
}

class _Send extends Fake implements SendRequestUseCase;

class _Journal extends Fake implements RequestJournal {
  @override
  Future<RevisionSnapshot> revisionSnapshot(String id) async =>
      (receipt: (configId: id, token: 'displayed'), items: await revisions(id));

  @override
  Future<List<RequestRevision>> revisions(String id) async => [
    (
      name: 'version',
      capturedAt: 1000,
      config: _source.config.copyWith(body: 'older'),
    ),
  ];
}

void main() {
  late TabsBloc tabs;
  late _Tabs store;
  tearDown(() async {
    final gate = store.delay;
    if (gate != null && !gate.isCompleted) gate.complete();
    await tabs.close();
  });

  Future<void> mount(WidgetTester tester, {bool scratch = true}) async {
    store = _Tabs();
    tabs = TabsBloc(repository: store, sendRequestUseCase: _Send())
      ..add(const LoadTabs());
    await tester.pump();
    expect(tabs.state.activeTab?.tabId, 'source');
    await tester.pumpWidget(
      RepositoryProvider<RequestJournal>.value(
        value: _Journal(),
        child: BlocProvider.value(
          value: tabs,
          child: MaterialApp(
            theme: brutalistTheme(Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    PlaygroundBar(tabId: 'copy', onSave: () {}),
                    TextButton(
                      onPressed: () =>
                          RequestTimeMachine.show(context, 'source'),
                      child: const Text('Versions'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (scratch) {
      tabs.add(const StartPlayground('source', createdTabId: 'copy'));
      await tester.pump();
      tabs.add(const EditTabText('copy', TabTextField.body, 'proposed'));
    }
    await tester.pumpAndSettle();
    if (scratch) expect(tabs.state.activeTab?.tabId, 'copy');
  }

  Future<void> start(WidgetTester tester, String action) async {
    await tester.tap(find.byTooltip(action));
    await tester.pumpAndSettle();
  }

  Future<void> confirm(
    WidgetTester tester,
    String action, {
    bool parts = false,
  }) async {
    await tester.tap(
      find
          .widgetWithText(parts ? FilledButton : TextButton, action)
          .hitTestable()
          .last,
    );
    await tester.pumpAndSettle();
  }

  const apply = 'Apply to original';
  const restore = 'Restore version';
  const message = 'The request changed. Review it and try again.';

  for (final action in [apply, 'Playground merge', 'DISCARD']) {
    for (final id in ['source', 'copy']) {
      if (id == 'source' && action == 'DISCARD') continue;
      testWidgets('$action protects a newer $id edit', (tester) async {
        await mount(tester);
        await start(tester, action);
        tabs.add(EditTabText(id, TabTextField.body, 'newer'));
        await tester.pump();
        final before = tabs.state.tabs;
        final merge = action == 'Playground merge';
        await confirm(tester, merge ? apply : action, parts: merge);
        expect(tabs.state.tabs, before);
        expect(tabs.state.findTab(id)?.config.body, 'newer');
        expect(tabs.state.activeTab?.tabId, 'copy');
        expect(find.text(message), findsOneWidget);
        await tabs.flushPendingSaves();
      });
    }
  }

  for (final parts in [false, true]) {
    testWidgets('restore preserves a newer edit, partial=$parts', (
      tester,
    ) async {
      await mount(tester, scratch: false);
      await tester.tap(find.text('Versions'));
      await tester.pumpAndSettle();
      await start(tester, parts ? 'Select changes' : restore);
      tabs.add(const EditTabText('source', TabTextField.body, 'newer'));
      await tester.pump();
      await confirm(tester, restore, parts: parts);
      expect(tabs.state.activeTab?.config.body, 'newer');
      expect(find.text(message), findsOneWidget);
      expect(find.byType(RequestTimeMachine), findsOneWidget);
      await tabs.flushPendingSaves();
    });
  }

  testWidgets('a completed response does not cancel the reviewed apply', (
    tester,
  ) async {
    await mount(tester);
    await start(tester, apply);
    const response = HttpResponseEntity(
      statusCode: 200,
      body: 'reply',
      headers: {},
      durationMs: 4,
    );
    tabs.add(UpdateTab(_source.copyWith(response: response)));
    await tester.pump();
    await confirm(tester, apply);
    expect(tabs.state.activeTab?.tabId, 'source');
    expect(tabs.state.activeTab?.config.body, 'proposed');
    expect(tabs.state.activeTab?.response, response);
    expect(tabs.state.findTab('copy'), isNull);
    expect(find.text(message), findsNothing);
    await tabs.flushPendingSaves();
  });

  testWidgets('a late close cannot pull focus from the next tab', (
    tester,
  ) async {
    await mount(tester);
    await start(tester, apply);
    store.delay = Completer<void>();
    await confirm(tester, apply);
    expect(tabs.state.findTab('copy'), isNull);
    tabs.add(const ActivateTab('other'));
    await tester.pump();
    store.delay!.complete();
    await tester.pumpAndSettle();
    expect(tabs.state.activeTab, _other);
    expect(tabs.state.findTab('source')?.config.body, 'proposed');
    await tabs.flushPendingSaves();
  });

  for (final id in ['source', 'copy']) {
    testWidgets('a queued edit and Undo invalidates approval of the $id', (
      tester,
    ) async {
      await mount(tester);
      final review = tabs.reviewPlayground('copy')!;
      final tab = tabs.state.findTab(id)!;
      tabs
        ..add(EditTabText(id, TabTextField.body, 'changed'))
        ..add(EditTabText(id, TabTextField.body, tab.config.body));
      final applied = tabs.applyPlayground(review);
      final merged = tabs.applyPlayground(review, parts: {RequestPart.body});
      final rejected = id == 'source'
          ? tabs.restoreRevision(
              review.source,
              tab.config.copyWith(body: 'old'),
            )
          : tabs.discardPlayground(review.copy);
      await tester.pump();
      expect(await applied, isFalse);
      expect(await merged, isFalse);
      expect(await rejected, isFalse);
      expect(tabs.state.findTab(id)?.config, tab.config);
      expect(tabs.state.findTab('copy')?.config.body, 'proposed');
      expect(tabs.state.findTab('source')?.config.body, 'draft');
      await tabs.flushPendingSaves();
    });
  }

  testWidgets('a reopened tab needs its own confirmation', (tester) async {
    await mount(tester);
    final review = tabs.reviewPlayground('copy')!;
    tabs
      ..add(const RemoveTab('source'))
      ..add(const ReopenClosedTab());
    await tester.pump();
    final reopened = tabs.state.findTab('source')!;
    expect(reopened.config, _source.config);
    expect(tabs.openRevision(reopened), isNot(review.source));
    final applied = tabs.applyPlayground(review);
    final restored = tabs.restoreRevision(
      review.source,
      _source.config.copyWith(body: 'older'),
    );
    await tester.pump();
    expect(await applied, isFalse);
    expect(await restored, isFalse);
    expect(tabs.state.findTab('copy')?.config.body, 'proposed');
    expect(tabs.state.findTab('source')?.config, _source.config);
    await tabs.flushPendingSaves();
  });

  testWidgets('merging only the body respects a later selection', (
    tester,
  ) async {
    await mount(tester);
    tabs.add(
      const EditTabText('copy', TabTextField.url, 'https://test.invalid'),
    );
    await tester.pump();
    final review = tabs.reviewPlayground('copy')!;
    tabs.add(const ActivateTab('other'));
    final parts = {RequestPart.body};
    final done = tabs.applyPlayground(review, parts: parts);
    parts.add(RequestPart.address);
    await tester.pump();
    expect(await done, isTrue);
    expect(tabs.state.activeTab, _other);
    expect(
      tabs.state.findTab('source')?.config,
      _source.config.copyWith(body: 'proposed'),
    );
    expect(tabs.state.findTab('copy'), isNull);
    await tabs.flushPendingSaves();
  });

  testWidgets('DISCARD works even after the source closed', (tester) async {
    await mount(tester);
    tabs.add(const RemoveTab('source'));
    await tester.pumpAndSettle();
    await start(tester, 'DISCARD');
    await confirm(tester, 'DISCARD');
    expect(tabs.state.findTab('copy'), isNull);
    expect(tabs.state.tabs, [_other]);
    expect(find.text(message), findsNothing);
    await tabs.flushPendingSaves();
  });

  for (final parts in [false, true]) {
    testWidgets(
      'retry with the reviewed draft restores the version, partial=$parts',
      (tester) async {
        await mount(tester, scratch: false);
        await tester.tap(find.text('Versions'));
        await tester.pumpAndSettle();
        await start(tester, parts ? 'Select changes' : restore);
        tabs.add(const EditTabText('source', TabTextField.body, 'later'));
        await tester.pump();
        await confirm(tester, restore, parts: parts);
        expect(find.text(message), findsOneWidget);
        expect(tabs.state.findTab('source')?.config.body, 'later');
        await start(tester, parts ? 'Select changes' : restore);
        await confirm(tester, restore, parts: parts);
        expect(tabs.state.findTab('source')?.config.body, 'older');
        expect(find.byType(RequestTimeMachine), findsNothing);
        await tabs.flushPendingSaves();
      },
    );
  }
}
