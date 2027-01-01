// Hidden request pages in the real shell. In-memory repositories and
// controlled replies let the editor resize while a request is in flight.
import 'dart:async';
import 'dart:convert';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/navigation/url_focus_registry.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/realtime_frame.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/review_service.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/review_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/home/presentation/screens/main_screen.dart';
import 'package:getman/features/home/presentation/widgets/request_tab_chip.dart';
import 'package:getman/features/home/presentation/widgets/tab_content_stack.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';
import 'package:getman/features/scripting/domain/entities/script_error.dart';
import 'package:getman/features/scripting/domain/entities/script_error_kind.dart';
import 'package:getman/features/scripting/domain/entities/script_phase.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/screens/request_view.dart';
import 'package:getman/features/tabs/presentation/widgets/find_bar.dart';
import 'package:getman/features/tabs/presentation/widgets/live_tabs_builder.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_tree_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_controls.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_summary.dart';
import 'package:getman/features/tabs/presentation/widgets/response_section.dart';
import 'package:getman/features/updates/domain/repositories/update_repository.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:re_editor/re_editor.dart';

import '../../../../support/saved_collections_bloc.dart';

class _TabsRepository extends Mock implements TabsRepository;

class _Send extends Mock implements SendRequestUseCase;

class _Settings extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc;

class _Environments extends MockBloc<EnvironmentsEvent, EnvironmentsState>
    implements EnvironmentsBloc;

class _Realtime extends MockBloc<RealtimeEvent, RealtimeState>
    implements RealtimeBloc;

class _History extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc;

class _Review extends Mock implements ReviewService;

class _Workspace extends Mock implements WorkspaceSyncService;

class _Updates extends Mock implements UpdateRepository;

String _source(String id) => [
  '{',
  for (var i = 0; i < 90; i++) '  "$id$i": $i,',
  '  "end":0',
  '}',
].join('\n');

HttpRequestTabEntity _entry(String id) => HttpRequestTabEntity(
  tabId: id,
  config: HttpRequestConfigEntity(
    id: id,
    method: 'POST',
    url: 'https://$id.invalid',
    body: _source(id),
  ),
  response: HttpResponseEntity(
    statusCode: 200,
    body: _source('reply-$id'),
    headers: const {'content-type': 'application/json'},
    durationMs: 17,
  ),
);

PanelEntity _panel(String id) => PanelEntity(
  id: id,
  name: id,
  activeTabId: '${id}0',
  tabs: [for (var i = 0; i < kMaxLiveTabViews; i++) _entry('$id$i')],
);

const _nextReply = HttpResponseEntity(
  statusCode: 201,
  body: 'done',
  headers: {'content-type': 'text/plain'},
  durationMs: 22,
);

Future<TabsBloc> _boot(
  WidgetTester tester, {
  Completer<HttpResponseEntity>? receipt,
  RealtimeBloc? session,
  Widget child = const MainScreen(),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1540, 920);
  addTearDown(tester.view.reset);
  final repo = _TabsRepository();
  when(repo.getPanels).thenAnswer((_) async => [_panel('a'), _panel('b')]);
  when(repo.getActivePanelId).thenAnswer((_) async => 'a');
  when(() => repo.putTab(any())).thenAnswer((_) async {});
  when(() => repo.putPanel(any())).thenAnswer((_) async {});
  when(() => repo.savePanelMeta(any(), any())).thenAnswer((_) async {});
  when(() => repo.deleteTabs(any())).thenAnswer((_) async {});
  final workspace = _Workspace();
  when(() => workspace.mirrored).thenAnswer((_) => const Stream.empty());
  final send = _Send();
  when(
    () => send(
      config: any(named: 'config'),
      cancelHandle: any(named: 'cancelHandle'),
    ),
  ).thenAnswer((_) => receipt?.future ?? Future.syncValue(_nextReply));
  final tabs = TabsBloc(repository: repo, sendRequestUseCase: send)
    ..add(const LoadTabs());
  addTearDown(tabs.close);
  await tabs.stream.firstWhere((state) => state.tabs.isNotEmpty);
  final collections = SavedCollectionsBloc();
  addTearDown(collections.close);
  final settings = _Settings();
  final initial = SettingsState.initial();
  when(() => settings.state).thenReturn(
    initial.copyWith(
      settings: initial.settings.copyWith(checkForUpdatesOnStartup: false),
    ),
  );
  final environments = _Environments();
  when(() => environments.state).thenReturn(const EnvironmentsState());
  final realtime = session ?? _Realtime();
  if (session == null) {
    when(() => realtime.state).thenReturn(const RealtimeState());
  }
  final history = _History();
  when(() => history.state).thenReturn(const HistoryState());
  await tester.pumpWidget(
    MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: MultiBlocProvider(
        providers: [
          BlocProvider.value(value: tabs),
          BlocProvider(create: (_) => ReviewBloc(service: _Review())),
          BlocProvider<CollectionsBloc>.value(value: collections),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<EnvironmentsBloc>.value(value: environments),
          BlocProvider<RealtimeBloc>.value(value: realtime),
          BlocProvider<HistoryBloc>.value(value: history),
          RepositoryProvider<WorkspaceSyncService>.value(value: workspace),
          RepositoryProvider(create: (_) => UrlFocusRegistry()),
          RepositoryProvider.value(value: const TabDirtyChecker()),
          ChangeNotifierProvider(
            create: (_) => RequestSectionIndex()..value = 3,
          ),
          ChangeNotifierProvider(create: (_) => UpdateController(_Updates())),
        ],
        child: child,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return tabs;
}

Future<void> _switchTo(WidgetTester tester, TabsBloc tabs, String id) async {
  tabs.add(ActivateTab(id));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  await tester.pump();
  expect(tabs.state.activeTab?.tabId, id);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 2));
  expect(tester.takeException(), isNull);
}

Finder _request(String id, {bool includeHidden = false}) =>
    find.byKey(ValueKey('view_$id'), skipOffstage: !includeHidden);

Finder _editors(String id, {bool includeHidden = false}) => find.descendant(
  of: _request(id, includeHidden: includeHidden),
  matching: find.byType(CodeEditor, skipOffstage: !includeHidden),
  skipOffstage: !includeHidden,
);

CodeEditor _body(
  WidgetTester tester,
  String id, {
  bool includeHidden = false,
}) =>
    tester.widget<CodeEditor>(_editors(id, includeHidden: includeHidden).first);

Future<void> _resize(WidgetTester tester, double width, double height) async {
  tester.view.physicalSize = Size(width, height);
  await tester.pump();
}

Future<void> _evict(
  WidgetTester tester,
  TabsBloc tabs, {
  bool lru = false,
}) async {
  await _switchTo(tester, tabs, 'a1');
  if (lru) {
    for (var i = 2; i < kMaxLiveTabViews; i++) {
      await _switchTo(tester, tabs, 'a$i');
    }
    tabs.add(const AddTab(config: HttpRequestConfigEntity(id: 'sixth')));
    await tester.idle();
  } else {
    tester.binding.handleMemoryPressure();
  }
  await tester.pump();
  expect(_request('a0', includeHidden: true), findsNothing);
}

Future<CodeEditor> _reply(WidgetTester tester) async {
  final editor = find.byWidgetPredicate(
    (w) => w is CodeEditor && w.readOnly == true,
  );
  for (var i = 0; i < 100 && editor.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
  return tester.widget<CodeEditor>(editor);
}

Future<void> _settleDocument(WidgetTester tester) async {
  for (
    var i = 0;
    i < 100 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
    i++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> _setBody(WidgetTester tester, TabsBloc tabs, String body) async {
  final tab = tabs.state.activeTab!;
  tabs.add(
    UpdateTab(
      tab.copyWith(
        response: HttpResponseEntity(
          body: body,
          statusCode: 200,
          durationMs: 4,
          headers: const {'content-type': 'text/plain'},
        ),
      ),
    ),
  );
  await tester.idle();
  await tester.pump();
  await _settleDocument(tester);
}

Future<void> _back(WidgetTester tester, TabsBloc tabs) async {
  tabs.add(const ActivateTab('a0'));
  await tester.idle();
  await tester.pump();
}

void _treeReadingTests(TargetPlatformVariant linux) {
  final tree = find.byType(JsonTreeView);
  final toggle = find.byKey(const ValueKey('body_toggle_TREE'));
  final field = find.byKey(const ValueKey('tree_filter_field'));
  final rows = find.descendant(of: tree, matching: find.byType(ListView));
  Finder row(String text) =>
      find.descendant(of: rows, matching: find.text(text));
  TextField query(WidgetTester tester) => tester.widget<TextField>(field);
  ScrollController scroll(WidgetTester tester) =>
      tester.widget<ListView>(rows).controller!;
  Future<void> show(WidgetTester tester) async {
    await tester.tap(toggle);
    await tester.pump();
    await _settleDocument(tester);
    expect(field, findsOneWidget);
  }

  Future<void> resume(WidgetTester tester, TabsBloc tabs) async {
    await _back(tester, tabs);
    await _settleDocument(tester);
    expect(field, findsOneWidget);
    // TREE can paint before PRETTY has finished preparing the copy target.
    // Wait for the actual worker reply, without advancing its timeout.
    final controls = find.byType(ResponseBodyControls);
    String copyText() =>
        tester.widget<ResponseBodyControls>(controls).getCopyableText();
    for (var i = 0; i < 120 && !copyText().startsWith('{\n'); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(copyText().startsWith('{\n'), isTrue);
    final restored = tester.widget<ResponseBodyView>(
      find.byType(ResponseBodyView),
    );
    expect(restored.responseController.lineCount, 1);
    expect(restored.responseController.text, isEmpty);
  }

  Future<TabsBloc> open(WidgetTester tester, {bool asyncDecode = false}) async {
    final tabs = await _boot(tester);
    await _setBody(
      tester,
      tabs,
      jsonEncode({
        'users': {
          'details': {'receipt': 'match-0', 'other': true},
        },
        'archived': {'summary': 'match-1'},
        'data': {for (var i = 0; i < 120; i++) 'item$i': 'match-$i'},
        if (asyncDecode) 'pad': 'x' * 68000,
      }),
    );
    await show(tester);
    return tabs;
  }

  for (final lru in [true, false]) {
    testWidgets(
      'response TREE returns after ${lru ? 'six tabs' : 'memory pressure'}',
      (tester) async {
        if (!lru) {
          final platform = tester.binding.platformDispatcher;
          addTearDown(platform.clearAccessibilityFeaturesTestValue);
          platform.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
        }
        final tabs = await open(tester, asyncDecode: !lru);
        await tester.tap(row('details'));
        await tester.pump();
        await tester.tap(row('archived'));
        await tester.pump();
        expect(row('receipt'), findsOneWidget);
        expect(row('summary'), findsNothing);
        scroll(tester).jumpTo(435);
        await tester.pump();
        const filter = TextEditingValue(
          text: ' MaTcH ',
          selection: TextSelection(baseOffset: 4, extentOffset: 1),
        );
        await tester.enterText(field, filter.text);
        query(tester).controller!.selection = filter.selection;
        await tester.pump();
        await _settleDocument(tester);
        await tester.tap(row('details'));
        await tester.pump();
        expect(row('receipt'), findsNothing);
        scroll(tester).jumpTo(736);
        await tester.pump();
        await _evict(tester, tabs, lru: lru);
        await resume(tester, tabs);
        expect(query(tester).controller!.value, filter);
        expect(query(tester).focusNode!.hasFocus, isFalse);
        expect(scroll(tester).offset, 736);
        scroll(tester).jumpTo(0);
        await tester.pump();
        expect(row('receipt'), findsNothing);
        expect(row('summary'), findsOneWidget);
        await tester.enterText(field, '');
        await tester.pumpAndSettle();
        expect(scroll(tester).offset, 435);
        await _evict(tester, tabs);
        await resume(tester, tabs);
        expect(query(tester).controller!.text, isEmpty);
        expect(scroll(tester).offset, 435);
        scroll(tester).jumpTo(0);
        await tester.pump();
        expect(row('receipt'), findsOneWidget);
        expect(row('summary'), findsNothing);
        await _unmount(tester);
      },
      variant: linux,
    );
  }

  for (final close in [false, true]) {
    testWidgets(
      'response TREE resets on ${close ? 'reopening' : 'a fresh result'}',
      (tester) async {
        final tabs = await open(tester);
        final original = tabs.state.activeTab!;
        await tester.tap(row('details'));
        await tester.pump();
        await tester.enterText(field, 'match');
        await tester.pump();
        await _evict(tester, tabs);
        if (close) {
          tabs.add(const RemoveTab('a0'));
          await tester.pumpAndSettle();
          tabs.add(const ReopenClosedTab());
          await tester.idle();
          await tester.pump();
          expect(tabs.state.activeTab!.response, same(original.response));
        } else {
          tabs.add(
            UpdateTab(
              original.copyWith(
                response: HttpResponseEntity(
                  statusCode: 201,
                  body: original.response!.body,
                  durationMs: 42,
                  headers: const {},
                ),
              ),
            ),
          );
          await tester.pump();
          await _back(tester, tabs);
        }
        await _reply(tester);
        expect(tree, findsNothing);
        await show(tester);
        expect(query(tester).controller!.text, isEmpty);
        expect(row('receipt'), findsNothing);
        await _unmount(tester);
      },
      variant: linux,
    );
  }

  testWidgets('response TREE drops an oversized filter without hiding rows', (
    tester,
  ) async {
    final tabs = await open(tester);
    scroll(tester).jumpTo(620);
    await tester.pump();
    await tester.enterText(field, 'x' * 4097);
    await tester.pump();
    await _evict(tester, tabs);
    await resume(tester, tabs);
    expect(query(tester).controller!.text, isEmpty);
    expect(query(tester).focusNode!.hasFocus, isFalse);
    expect(scroll(tester).offset, 620);
    await _unmount(tester);
  }, variant: linux);

  testWidgets('response TREE yields to manual mode changes during decode', (
    tester,
  ) async {
    final tabs = await open(tester, asyncDecode: true);
    await tester.enterText(field, 'receipt');
    await tester.pump();
    await _settleDocument(tester);
    await _evict(tester, tabs);
    await _back(tester, tabs);
    await tester.tap(find.byKey(const ValueKey('body_toggle_RAW')));
    await tester.pump();
    await _reply(tester);
    expect(tree, findsNothing);
    await show(tester);
    expect(query(tester).controller!.text, isEmpty);
    expect(row('receipt'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('body_toggle_PRETTY')));
    await tester.pump();
    await _reply(tester);
    await _evict(tester, tabs);
    await _back(tester, tabs);
    await _reply(tester);
    expect(tree, findsNothing);
    await _unmount(tester);
  }, variant: linux);
}

void _findReadingTests(TargetPlatformVariant linux) {
  final bar = find.byType(FindBar);
  final field = find.descendant(of: bar, matching: find.byType(TextField));
  final button = find.byKey(const ValueKey('response_find_button'));
  Finder action(IconData icon) =>
      find.descendant(of: bar, matching: find.byIcon(icon));
  Future<void> waitFor(WidgetTester tester, String count) async {
    final expected = find.descendant(of: bar, matching: find.text(count));
    for (var i = 0; i < 120 && expected.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(expected, findsOneWidget);
  }

  Future<void> hideImmediately(WidgetTester tester, TabsBloc tabs) async {
    tabs.add(const ActivateTab('a1'));
    tester.binding.handleMemoryPressure();
    await tester.idle();
    await tester.pump();
    expect(_request('a0', includeHidden: true), findsNothing);
  }

  testWidgets('response Find edits win during preparation', (tester) async {
    final tabs = await _boot(tester);
    await _setBody(tester, tabs, _source('reply-${'b' * 820}'));
    await _reply(tester);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'reply-');
    await tester.pump(const Duration(milliseconds: 210));
    await waitFor(tester, '1/90');
    await tester.tap(action(Icons.keyboard_arrow_down));
    await tester.pumpAndSettle();
    await _evict(tester, tabs);
    await _back(tester, tabs);
    await tester.enterText(field, 'end');
    await tester.pump(const Duration(milliseconds: 210));
    await waitFor(tester, '1/1');
    expect(tester.widget<TextField>(field).controller!.text, 'end');
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    await _unmount(tester);
  }, variant: linux);

  testWidgets('response Find resumes pending input within the draft bound', (
    tester,
  ) async {
    final tabs = await _boot(tester);
    await _reply(tester);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'end');
    await hideImmediately(tester, tabs);
    await _back(tester, tabs);
    expect(tester.widget<TextField>(field).controller!.text, 'end');
    await waitFor(tester, '1/1');
    await tester.enterText(field, 'x' * 4097);
    await hideImmediately(tester, tabs);
    await _back(tester, tabs);
    await _reply(tester);
    expect(field, findsNothing);
    await _unmount(tester);
  }, variant: linux);

  for (final close in [false, true]) {
    testWidgets(
      'response Find resets on ${close ? 'reopen' : 'a new result'}',
      (tester) async {
        final tabs = await _boot(tester);
        final original = tabs.state.activeTab!;
        await _reply(tester);
        await tester.tap(button);
        await tester.pumpAndSettle();
        await tester.enterText(field, 'end');
        await tester.pump(const Duration(milliseconds: 210));
        await waitFor(tester, '1/1');
        await _evict(tester, tabs);
        if (close) {
          tabs.add(const RemoveTab('a0'));
          await tester.pumpAndSettle();
          tabs.add(const ReopenClosedTab());
          await tester.idle();
          await tester.pump();
          expect(tabs.state.activeTab!.response, same(original.response));
        } else {
          tabs.add(UpdateTab(original.copyWith(response: _nextReply)));
          await tester.pumpAndSettle();
          await _back(tester, tabs);
          expect(tabs.state.activeTab!.response, _nextReply);
        }
        await _reply(tester);
        expect(field, findsNothing);
        await _unmount(tester);
      },
      variant: linux,
    );
  }

  for (final kind in ['editor', 'line', 'large']) {
    testWidgets('response Find resumes $kind without taking focus', (
      tester,
    ) async {
      if (kind == 'line') {
        final platform = tester.binding.platformDispatcher;
        addTearDown(platform.clearAccessibilityFeaturesTestValue);
        platform.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
      }
      final tabs = await _boot(tester);
      final windowed = kind != 'editor';
      if (windowed) {
        final pad = kind == 'large' ? 'line\n' * 28000 : 'x' * 6200;
        await _setBody(tester, tabs, List.filled(4, pad).join('Reply-'));
      } else {
        await _reply(tester);
      }
      final count = windowed ? 3 : 90;
      const query = 'rEpLy-';
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.enterText(field, query);
      await tester.pump(const Duration(milliseconds: 210));
      await waitFor(tester, '1/$count');
      for (var i = 2; i <= 3; i++) {
        await tester.tap(action(Icons.keyboard_arrow_down));
        await tester.pumpAndSettle();
        expect(find.text('$i/$count'), findsOneWidget);
      }

      ScrollController scroll() {
        if (!windowed) {
          return tester
              .widget<CodeEditor>(_editors('a0').last)
              .scrollController!
              .verticalScroller;
        }
        final snippet = find.byKey(const ValueKey('large_find_window_text'));
        final viewport = find.ancestor(
          of: snippet,
          matching: find.byType(SingleChildScrollView),
        );
        return tester.widget<SingleChildScrollView>(viewport.first).controller!;
      }

      // The viewport and selection need not still be on the active hit.
      const selection = CodeLineSelection(
        baseIndex: 40,
        baseOffset: 8,
        extentIndex: 39,
        extentOffset: 2,
      );
      if (!windowed) {
        tester.widget<CodeEditor>(_editors('a0').last).controller!.selection =
            selection;
        await tester.pump();
      }
      scroll().jumpTo(windowed ? 106 : 680);
      const querySelection = TextSelection(baseOffset: 4, extentOffset: 1);
      tester.widget<TextField>(field).controller!.selection = querySelection;
      await tester.pumpAndSettle();
      final top = scroll().offset;
      expect(top, greaterThan(0));
      await _evict(tester, tabs, lru: kind == 'line');
      await _back(tester, tabs);
      expect(field.hitTestable(), findsOneWidget);
      expect(tester.widget<TextField>(field).controller!.text, query);
      await waitFor(tester, '3/$count');
      final restored = tester.widget<TextField>(field);
      expect(restored.controller!.selection, querySelection);
      expect(restored.focusNode!.hasFocus, isFalse);
      expect(scroll().offset, closeTo(top, 1));
      if (!windowed) {
        expect(
          tester.widget<CodeEditor>(_editors('a0').last).controller!.selection,
          selection,
        );
      }
      await tester.tap(action(Icons.keyboard_arrow_up));
      await tester.pumpAndSettle();
      expect(find.text('2/$count'), findsOneWidget);
      await tester.tap(action(Icons.close));
      await tester.pumpAndSettle();
      await _evict(tester, tabs);
      await _back(tester, tabs);
      await _settleDocument(tester);
      expect(field, findsNothing);
      await _unmount(tester);
    }, variant: linux);
  }
}

void _responseReadingTests(TargetPlatformVariant linux) {
  for (final raw in [false, true]) {
    testWidgets(
      'response reading restores ${raw ? 'Raw' : 'Pretty'} after eviction',
      (tester) async {
        final tabs = await _boot(tester);
        if (raw) {
          final tab = tabs.state.activeTab!;
          final wide = _source('y' * 820);
          tabs.add(
            UpdateTab(
              tab.copyWith(
                response: HttpResponseEntity(
                  body: wide,
                  headers: const {'content-type': 'application/json'},
                  durationMs: 12,
                  statusCode: 200,
                ),
              ),
            ),
          );
          await tester.idle();
          await tester.pump();
          await tester.tap(find.byKey(const ValueKey('body_toggle_RAW')));
          await tester.pump();
          await tester.tap(
            find.byKey(const ValueKey('word_wrap_toggle_button')),
          );
          await tester.pump();
        }
        final editor = await _reply(tester);
        final text = editor.controller!.text;
        expect(editor.wordWrap, !raw);
        expect(editor.controller!.codeLines.length, greaterThan(40));
        const selected = CodeLineSelection(
          baseIndex: 36,
          baseOffset: 7,
          extentIndex: 34,
          extentOffset: 4,
        );
        editor.controller!.selection = selected;
        await tester.pump();
        final scroll = editor.scrollController!;
        scroll.verticalScroller.jumpTo(287);
        if (raw) scroll.horizontalScroller.jumpTo(116);
        await tester.pumpAndSettle();
        final top = scroll.verticalScroller.offset;
        final left = raw ? scroll.horizontalScroller.offset : 0.0;
        expect(top, greaterThan(0));
        if (raw) expect(left, greaterThan(0));
        await _evict(tester, tabs, lru: raw);
        await _switchTo(tester, tabs, 'a0');
        final restored = await _reply(tester);
        expect(restored.controller, isNot(same(editor.controller)));
        expect(restored.wordWrap, !raw);
        expect(restored.autofocus, isFalse);
        expect(restored.controller!.text == text, isTrue);
        expect(restored.controller!.selection, selected);
        final after = restored.scrollController!;
        expect(after.verticalScroller.offset, closeTo(top, 1));
        if (raw) expect(after.horizontalScroller.offset, closeTo(left, 1));
        await _unmount(tester);
      },
      variant: linux,
    );
  }

  final headersTab = find.byKey(const ValueKey('resptab_tab_HEADERS'));
  final toggle = find.byKey(const ValueKey('row_filter_toggle'));
  final field = find.byKey(const ValueKey('row_filter_field'));
  final input = find.descendant(of: field, matching: find.byType(EditableText));

  Future<void> filter(WidgetTester tester, String query) async {
    await tester.tap(headersTab);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.enterText(field, query);
    await tester.pumpAndSettle();
  }

  for (final close in [false, true]) {
    testWidgets(
      'response reading resets after ${close ? 'reopen' : 'replacement'}',
      (tester) async {
        final tabs = await _boot(tester);
        final tab = tabs.state.activeTab!;
        final opening = tabs.state.openings['a0'];
        await tester.tap(find.byKey(const ValueKey('body_toggle_RAW')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('word_wrap_toggle_button')));
        final prior = await _reply(tester);
        prior.controller!.selection = const CodeLineSelection.collapsed(
          index: 22,
          offset: 3,
        );
        await tester.pump();
        prior.scrollController!.verticalScroller.jumpTo(245);
        await filter(tester, 'missing');
        await _evict(tester, tabs);
        if (close) {
          tabs.add(const RemoveTab('a0'));
          await tester.pumpAndSettle();
          tabs.add(const ReopenClosedTab());
          await tester.pumpAndSettle();
          expect(tabs.state.openings['a0'], isNot(same(opening)));
          expect(tabs.state.activeTab!.response, same(tab.response));
        } else {
          final old = tab.response!;
          tabs.add(
            UpdateTab(
              tab.copyWith(
                response: HttpResponseEntity(
                  statusCode: 201,
                  body: old.body,
                  headers: old.headers,
                  durationMs: 20,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await _switchTo(tester, tabs, 'a0');
          expect(tabs.state.openings['a0'], same(opening));
          expect(tabs.state.activeTab!.response!.statusCode, 201);
        }
        final fresh = await _reply(tester);
        expect(fresh.wordWrap, isTrue);
        expect(fresh.controller!.selection.extentIndex, 0);
        expect(fresh.scrollController!.verticalScroller.offset, 0);
        await tester.tap(headersTab);
        await tester.pumpAndSettle();
        expect(toggle.hitTestable(), findsOneWidget);
        expect(field, findsNothing);
        expect(find.text('application/json').hitTestable(), findsOneWidget);
        await _unmount(tester);
      },
      variant: linux,
    );
  }

  testWidgets('response reading never reapplies a truncated filter', (
    tester,
  ) async {
    final tabs = await _boot(tester);
    await filter(tester, 'a' * 4097);
    expect(find.byKey(const ValueKey('row_filter_no_matches')), findsOneWidget);
    await _evict(tester, tabs);
    await _switchTo(tester, tabs, 'a0');
    await tester.pumpAndSettle();
    expect(toggle.hitTestable(), findsOneWidget);
    expect(field, findsNothing);
    expect(find.text('application/json').hitTestable(), findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final editable = tester.widget<EditableText>(input);
    expect(editable.controller.text, isEmpty);
    expect(editable.focusNode.hasFocus, isTrue);
    await _unmount(tester);
  }, variant: linux);

  testWidgets('response reading filter handles rapid toggles and switching', (
    tester,
  ) async {
    final tabs = await _boot(tester);
    await tester.tap(headersTab);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    await tester.tap(toggle);
    tabs.add(const ActivateTab('a1'));
    await tester.idle();
    await tester.pumpAndSettle();
    final url = find.byKey(const ValueKey('url_field'));
    await tester.tap(url);
    await tester.pumpAndSettle();
    final active = FocusManager.instance.primaryFocus;
    tester.binding.handleMemoryPressure();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(active));
    expect(field, findsNothing);
    await _switchTo(tester, tabs, 'a0');
    await tester.pumpAndSettle();
    expect(field.hitTestable(), findsOneWidget);
    expect(tester.widget<EditableText>(input).focusNode.hasFocus, isFalse);
    await _unmount(tester);
  }, variant: linux);

  testWidgets('response reading follows explicit navigation', (tester) async {
    final tabs = await _boot(tester);
    await filter(tester, 'content');
    await _evict(tester, tabs);
    await _switchTo(tester, tabs, 'a0');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('resptab_tab_BODY')));
    await tester.pumpAndSettle();
    await _evict(tester, tabs);
    await _switchTo(tester, tabs, 'a0');
    await _reply(tester);
    expect(toggle.hitTestable(), findsNothing);
    await tester.tap(headersTab);
    await tester.pumpAndSettle();
    expect(field.hitTestable(), findsOneWidget);
    await _unmount(tester);
  }, variant: linux);

  testWidgets('response reading yields to a script diagnostic', (tester) async {
    final tabs = await _boot(tester);
    final tab = tabs.state.activeTab!;
    await filter(tester, 'content');
    await _evict(tester, tabs);
    const failure = ExecuteRequestResult(
      error: ScriptError(
        kind: ScriptErrorKind.runtime,
        phase: ScriptPhase.preRequest,
        message: 'Preparation stopped',
        line: 2,
      ),
    );
    tabs.add(UpdateTab(tab.copyWith(scriptExecutionResult: failure)));
    await tester.pumpAndSettle();
    await _switchTo(tester, tabs, 'a0');
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Preparation stopped').hitTestable(),
      findsOneWidget,
    );
    expect(field.hitTestable(), findsNothing);
    await _unmount(tester);
  }, variant: linux);

  for (final cookies in [false, true]) {
    final section = cookies ? 'COOKIES' : 'HEADERS';
    testWidgets('response reading restores $section without focus', (
      tester,
    ) async {
      final tabs = await _boot(tester);
      final tab = tabs.state.activeTab!;
      final headers = cookies
          ? {
              'set-cookie': [
                for (var i = 0; i < 90; i++) 'name-$i=Match-$i; Path=/',
                'other=omitted',
              ].join(', '),
            }
          : {
              for (var i = 0; i < 90; i++) 'name-$i': 'Match-$i',
              'other': 'omitted',
            };
      tabs.add(
        UpdateTab(
          tab.copyWith(
            response: HttpResponseEntity(
              body: 'ok',
              headers: headers,
              durationMs: 14,
              statusCode: 200,
            ),
          ),
        ),
      );
      await tester.idle();
      await tester.pump();
      await tester.tap(find.byKey(ValueKey('resptab_tab_$section')));
      await tester.pumpAndSettle();
      ScrollPosition position() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.descendant(
                    of: find.byType(ResponseSection),
                    matching: find.byType(ListView),
                  ),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      final url = find.byKey(const ValueKey('url_field'));
      await tester.tap(url);
      await tester.pump();
      final priorUrl = tabs.state.activeTab!.config.url;
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(input).focusNode.hasPrimaryFocus,
        isTrue,
      );
      const raw = '  MaTcH ';
      tester.testTextInput.enterText(raw);
      await tester.pumpAndSettle();
      expect(tabs.state.activeTab!.config.url, priorUrl);
      expect(tester.widget<EditableText>(input).controller.text, raw);
      position().jumpTo(670);
      await tester.pumpAndSettle();
      final top = position().pixels;
      expect(top, greaterThan(0));
      await _evict(tester, tabs, lru: cookies);
      await _switchTo(tester, tabs, 'a0');
      await tester.pumpAndSettle();
      expect(toggle.hitTestable(), findsOneWidget);
      expect(field.hitTestable(), findsOneWidget);
      final restored = tester.widget<EditableText>(input);
      expect(restored.controller.text, raw);
      expect(restored.focusNode.hasFocus, isFalse);
      expect(position().pixels, closeTo(top, 1));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await _evict(tester, tabs);
      await _switchTo(tester, tabs, 'a0');
      await tester.pumpAndSettle();
      expect(toggle.hitTestable(), findsOneWidget);
      expect(field, findsNothing);
      await tester.tap(url);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(input).focusNode.hasPrimaryFocus,
        isTrue,
      );
      tester.testTextInput.enterText('other');
      await tester.pump();
      expect(tester.widget<EditableText>(input).controller.text, 'other');
      expect(tabs.state.activeTab!.config.url, priorUrl);
      await _unmount(tester);
    }, variant: linux);
  }
}

void main() {
  setUpAll(() {
    PackageInfo.setMockInitialValues(
      appName: 'Getman',
      packageName: 'example.invalid',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    registerFallbackValue(_panel('f'));
    registerFallbackValue(_entry('f'));
    registerFallbackValue(const HttpRequestConfigEntity(id: 'f'));
  });

  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  _responseReadingTests(linux);
  _findReadingTests(linux);
  _treeReadingTests(linux);

  testWidgets('a filtered tab view reads current data on theme changes', (
    tester,
  ) async {
    final brightness = ValueNotifier(Brightness.light);
    addTearDown(brightness.dispose);
    var builds = 0;
    final edits = <String>[];
    final tabs = await _boot(
      tester,
      child: ValueListenableBuilder(
        valueListenable: brightness,
        builder: (_, mode, child) =>
            Theme(data: brutalistTheme(mode), child: child!),
        child: LiveTabsBuilder(
          buildWhen: (p, n) => p.activeIndex != n.activeIndex,
          listenWhen: (p, n) =>
              p.activeTab?.config.url != n.activeTab?.config.url,
          listener: (_, state) => edits.add(state.activeTab!.config.url),
          builder: (context, state) {
            builds++;
            final mode = Theme.of(context).brightness.name;
            return Text('$mode ${state.activeTab!.config.url}');
          },
        ),
      ),
    );
    expect(find.text('light https://a0.invalid'), findsOneWidget);
    final initialBuilds = builds;
    const edited = 'https://edited.invalid';
    tabs.add(const EditTabText('a0', TabTextField.url, edited));
    await tester.pumpAndSettle();
    expect(edits, [edited]);
    expect(builds, initialBuilds);
    brightness.value = Brightness.dark;
    await tester.pump();
    expect(find.text('dark $edited'), findsOneWidget);
    await _switchTo(tester, tabs, 'a1');
    expect(find.text('dark https://a1.invalid'), findsOneWidget);
    expect(edits, [edited, 'https://a1.invalid']);
    await _unmount(tester);
  }, variant: linux);

  testWidgets(
    'a reused chip and response read the new tab on the first frame',
    (tester) async {
      final selected = ValueNotifier('a0');
      addTearDown(selected.dispose);
      final tabs = await _boot(
        tester,
        child: Scaffold(
          body: ValueListenableBuilder<String>(
            valueListenable: selected,
            builder: (context, id, _) => Column(
              children: [
                SizedBox(
                  width: 260,
                  height: 48,
                  child: RequestTabChip(
                    tabId: id,
                    index: 0,
                    isActive: true,
                    onTap: () {},
                    onClose: () async => false,
                  ),
                ),
                Expanded(child: ResponseSection(tabId: id)),
              ],
            ),
          ),
        ),
      );
      final first = tester.widget<ResponseSummary>(
        find.byType(ResponseSummary),
      );
      final label = tester.widget<Text>(find.text('https://a0.invalid'));
      const url = 'https://later.invalid';
      tabs
        ..add(const EditTabText('a1', TabTextField.url, url))
        ..add(const SendRequest(tabId: 'a1', responseHistoryLimit: 0));
      await tester.pumpAndSettle();
      final other = tabs.state.tabs.byId('a1')!;
      expect(other.response, _nextReply);
      expect(other.responseHistory, isEmpty);
      expect(
        tester.widget<ResponseSummary>(find.byType(ResponseSummary)),
        same(first),
      );
      expect(tester.widget<Text>(find.text('https://a0.invalid')), same(label));
      // No emission follows the change of input. A builder retaining its
      // last accepted state would render the old URL and status of a1.
      selected.value = 'a1';
      await tester.pump();
      final shown = tester.widget<ResponseSummary>(
        find.byType(ResponseSummary),
      );
      expect(shown.tab.response, same(other.response));
      expect(find.text(url), findsOneWidget);
      await _unmount(tester);
    },
    variant: linux,
  );

  testWidgets('memory pressure releases warm views and restores reading', (
    tester,
  ) async {
    final tabs = await _boot(tester);
    final all = find.byType(RequestView, skipOffstage: false);
    final editors = find.byType(CodeEditor, skipOffstage: false);
    final url = find.byKey(const ValueKey('url_field'));
    const address = TextSelection(baseOffset: 11, extentOffset: 8);
    const caret = CodeLineSelection(
      baseIndex: 10,
      baseOffset: 5,
      extentIndex: 11,
      extentOffset: 4,
    );
    tester.widget<TextField>(url).controller!.selection = address;
    final body = _body(tester, 'a0');
    body.controller!.selection = caret;
    await tester.pump();
    body.scrollController!.verticalScroller.jumpTo(120);
    await tester.pump();
    final top = body.scrollController!.verticalScroller.position.pixels;
    expect(top, greaterThan(0));
    for (var i = 1; i < kMaxLiveTabViews; i++) {
      await _switchTo(tester, tabs, 'a$i');
    }
    expect(all, findsNWidgets(5));
    expect(editors, findsNWidgets(10));
    final views = tester.stateList<State<RequestView>>(all).toList();
    final active = _body(tester, 'a4').controller!;
    await tester.tap(url);
    await tester.pump();
    final focus = FocusManager.instance.primaryFocus;
    expect(focus, isNotNull);
    final before = tabs.state;
    tester.binding
      ..handleMemoryPressure()
      ..handleMemoryPressure();
    await tester.pump();
    expect(all, findsOneWidget);
    expect(editors, findsNWidgets(2));
    expect(views.where((state) => state.mounted), hasLength(1));
    expect(tabs.state, same(before));
    expect(_body(tester, 'a4').controller, same(active));
    expect(FocusManager.instance.primaryFocus, same(focus));
    tester.binding.handleMemoryPressure();
    await tester.pump();
    expect(_body(tester, 'a4').controller, same(active));

    tabs.add(const ActivateTab('a0'));
    await tester.pump();
    final restored = _body(tester, 'a0');
    expect(restored.controller, isNot(same(body.controller)));
    expect(restored.controller!.text, _source('a0'));
    expect(restored.controller!.selection, caret);
    expect(tester.widget<TextField>(url).controller!.selection, address);
    await tester.pump();
    expect(
      restored.scrollController!.verticalScroller.position.pixels,
      closeTo(top, 1),
    );
    expect(all, findsNWidgets(2));
    await _unmount(tester);
    tester.binding.handleMemoryPressure();
    await tester.pump();
    expect(tester.takeException(), isNull);
  }, variant: linux);

  testWidgets('memory pressure preserves noncanonical header drafts', (
    tester,
  ) async {
    final tabs = await _boot(tester);
    final old = tabs.state.tabs.byId('a1')!;
    tabs.add(
      UpdateTab(
        old.copyWith(
          config: old.config.copyWith(headers: const {'X-Test': ''}),
        ),
      ),
    );
    await tester.pump();
    await _switchTo(tester, tabs, 'a1');
    await tester.tap(find.byKey(const ValueKey('reqtab_tab_HEADERS')));
    await tester.pumpAndSettle();
    final revision = tabs.state.activeTab!.requestRevision;
    // The last header by this name wins. Editing the shadowed row
    // leaves both the canonical map and the request revision unchanged.
    final name = find.byKey(const ValueKey('header_key_1'));
    final value = find.byKey(const ValueKey('header_val_0'));
    await tester.enterText(name, 'X-Test');
    await tester.pump();
    await tester.showKeyboard(value);
    await tester.pump(const Duration(milliseconds: 600));
    tester.testTextInput.enterText('unfinished');
    await tester.pump(const Duration(milliseconds: 600));
    UndoHistoryState<TextEditingValue> history() => tester.state(
      find.descendant(
        of: value,
        matching: find.byType(UndoHistory<TextEditingValue>),
      ),
    );
    final initial = history();
    expect(initial.canUndo, isTrue);
    expect(tabs.state.activeTab!.config.headers, {'X-Test': ''});
    expect(tabs.state.activeTab!.requestRevision, revision);
    expect(find.text('unfinished').hitTestable(), findsOneWidget);
    await _switchTo(tester, tabs, 'a2');
    tester.binding.handleMemoryPressure();
    await tester.pump();
    expect(_request('a0', includeHidden: true), findsNothing);
    tabs.add(const ActivateTab('a1'));
    await tester.idle();
    await tester.pump();
    expect(_request('a1'), findsOneWidget);
    expect(find.text('unfinished').hitTestable(), findsOneWidget);
    expect(history(), same(initial));
    history().undo();
    await tester.pump();
    expect(find.text('unfinished'), findsNothing);
    history().redo();
    await tester.pump();
    expect(find.text('unfinished').hitTestable(), findsOneWidget);
    expect(tabs.state.activeTab!.config.headers, {'X-Test': ''});
    await _unmount(tester);
  }, variant: linux);

  testWidgets('memory pressure leaves the closed tab history alone', (
    tester,
  ) async {
    final tabs = await _boot(tester);
    final original = tabs.state.activeTab!;
    await _switchTo(tester, tabs, 'a1');
    await _switchTo(tester, tabs, 'a2');
    tabs.add(const RemoveTab('a0'));
    tester.binding.handleMemoryPressure();
    await tester.idle();
    await tester.pump();
    expect(tabs.canReopenClosedTab, isTrue);
    expect(_request('a0', includeHidden: true), findsNothing);
    expect(_request('a1', includeHidden: true), findsNothing);
    tabs.add(const ReopenClosedTab());
    await tester.idle();
    await tester.pump();
    expect(tabs.state.activeTab!.config, original.config);
    expect(tabs.state.activeTab!.response, original.response);
    expect(_body(tester, 'a0').controller!.text, _source('a0'));
    await _unmount(tester);
  }, variant: linux);

  testWidgets('memory pressure honors incoming navigation and both panes', (
    tester,
  ) async {
    final tabs = await _boot(tester);
    final original = _body(tester, 'a0').controller!;
    await _switchTo(tester, tabs, 'a1');
    final right = _body(tester, 'a1').controller!;
    await _switchTo(tester, tabs, 'a2');
    tabs.add(const ActivateTab('a0'));
    tester.binding.handleMemoryPressure();
    await tester.pump();
    expect(_body(tester, 'a0').controller, same(original));
    expect(find.byType(RequestView, skipOffstage: false), findsOneWidget);
    await _switchTo(tester, tabs, 'a1');
    final nextRight = _body(tester, 'a1').controller!;
    expect(nextRight, isNot(same(right)));
    await _switchTo(tester, tabs, 'a2');
    await _switchTo(tester, tabs, 'a0');
    tabs.add(const SetSplitView('a1'));
    tester.binding.handleMemoryPressure();
    await tester.pump();
    expect(_body(tester, 'a0').controller, same(original));
    expect(_body(tester, 'a1').controller, same(nextRight));
    expect(find.byType(RequestView, skipOffstage: false), findsNWidgets(2));
    expect(_request('a2', includeHidden: true), findsNothing);
    tester.binding.handleMemoryPressure();
    await tester.pump();
    expect(_body(tester, 'a1').controller, same(nextRight));
    await _unmount(tester);
  }, variant: linux);

  testWidgets('memory pressure leaves Undo, Redo and a pending send intact', (
    tester,
  ) async {
    final pending = Completer<HttpResponseEntity>();
    final tabs = await _boot(tester, receipt: pending);
    addTearDown(() {
      if (!pending.isCompleted) pending.complete(_nextReply);
    });
    final first = _body(tester, 'a0').controller!..replaceSelection(' ');
    final draft = first.text;
    await _switchTo(tester, tabs, 'a1');
    final second = _body(tester, 'a1').controller!..replaceSelection(' ');
    final redo = second.text;
    second.undo();
    await _switchTo(tester, tabs, 'a2');
    tabs.add(const SendRequest(tabId: 'a2'));
    await tester.pump();
    await _switchTo(tester, tabs, 'a3');
    await _switchTo(tester, tabs, 'a4');
    tester.binding.handleMemoryPressure();
    await tester.pump();
    final sending = tabs.state.tabs.byId('a2')!.isSending;
    pending.complete(_nextReply);
    expect(sending, isTrue);
    expect(_request('a3', includeHidden: true), findsNothing);
    expect(_body(tester, 'a0', includeHidden: true).controller, same(first));
    expect(_body(tester, 'a1', includeHidden: true).controller, same(second));
    await tester.pump();
    await tester.pump();
    expect(tabs.state.tabs.byId('a2')!.responseHistory, hasLength(1));
    expect(tabs.state.tabs.byId('a2')!.response, _nextReply);
    expect(tabs.state.activeTab!.tabId, 'a4');
    await _switchTo(tester, tabs, 'a0');
    expect(first.text, draft);
    first.undo();
    await tester.pump();
    expect(tabs.state.activeTab!.config.body, _source('a0'));
    await _switchTo(tester, tabs, 'a1');
    second.redo();
    await tester.pump();
    expect(tabs.state.activeTab!.config.body, redo);
    await _unmount(tester);
  }, variant: linux);

  testWidgets(
    'background editors keep their geometry until the first visible frame',
    (tester) async {
      final tabs = await _boot(tester);
      final body = _body(tester, 'a0');
      final controller = body.controller!
        ..selection = const CodeLineSelection.collapsed(index: 1, offset: 0)
        ..replaceSelection('  ');
      await tester.pump();
      final draft = controller.text;
      const selection = CodeLineSelection(
        baseIndex: 10,
        baseOffset: 6,
        extentIndex: 10,
        extentOffset: 1,
      );
      controller.selection = selection;
      await tester.pump();
      final scroll = body.scrollController!.verticalScroller..jumpTo(120);
      await tester.pump();
      for (var i = 1; i < kMaxLiveTabViews; i++) {
        await _switchTo(tester, tabs, 'a$i');
      }
      expect(
        find.byType(RequestView, skipOffstage: false),
        findsNWidgets(kMaxLiveTabViews),
      );
      final parked = _editors('a0', includeHidden: true);
      final before = tester.widgetList<CodeEditor>(parked).toList();
      expect(before, hasLength(2));
      final oldSize = tester.getSize(parked.first);
      final active = tabs.state.activeTab!.tabId;
      _body(tester, active).controller!.replaceSelection(' ');
      await tester.pump();
      final activeSize = tester.getSize(_editors(active).first);
      await _resize(tester, 1300, 780);
      expect(tester.getSize(_editors(active).first), isNot(activeSize));
      expect(tester.getSize(parked.first), oldSize);
      await _resize(tester, 860, 740);
      await _resize(tester, 1450, 810);
      expect(tester.getSize(parked.first), oldSize);
      expect(tester.widget<CodeEditor>(parked.first), same(before.first));
      expect(tester.widget<CodeEditor>(parked.last), same(before.last));
      final latest = tester.getSize(_editors(active).first);
      tabs.add(const ActivateTab('a0'));
      await tester.pump();
      expect(_editors('a0').first.hitTestable(), findsOneWidget);
      expect(tester.getSize(_editors('a0').first), latest);
      expect(_body(tester, 'a0').controller, same(controller));
      expect(controller.selection, selection);
      expect(controller.text, draft);
      expect(scroll.offset, 120);
      expect(tabs.state.activeTab!.config.body, draft);
      controller.undo();
      await tester.pump();
      expect(controller.text, _source('a0'));
      await _unmount(tester);
    },
    variant: linux,
  );

  testWidgets('both visible panes resize without disturbing the third editor', (
    tester,
  ) async {
    final tabs = await _boot(tester);
    await _switchTo(tester, tabs, 'a1');
    await _switchTo(tester, tabs, 'a2');
    tabs.add(const SetSplitView('a1'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final hidden = _body(tester, 'a0', includeHidden: true);
    final left = _editors('a2').first;
    final right = _editors('a1').first;
    final leftSize = tester.getSize(left);
    final rightSize = tester.getSize(right);
    final divider = find.byKey(const ValueKey('tab_splitter'));
    final drag = await tester.startGesture(tester.getCenter(divider));
    await drag.moveBy(const Offset(30, 0));
    await tester.pump();
    await drag.moveBy(const Offset(20, 0));
    await tester.pump();
    expect(tester.getSize(left).width, greaterThan(leftSize.width));
    expect(tester.getSize(right).width, lessThan(rightSize.width));
    expect(_body(tester, 'a0', includeHidden: true), same(hidden));
    await drag.up();
    await tester.pump();
    await _resize(tester, 1320, 850);
    expect(_body(tester, 'a0', includeHidden: true), same(hidden));
    expect(_body(tester, 'a1').controller!.text, _source('a1'));
    expect(_body(tester, 'a2').controller!.text, _source('a2'));

    // Only geometry waits. The editor must still observe its own tab.
    const replacement = '{"updated":true}';
    tabs.add(const EditTabText('a0', TabTextField.body, replacement));
    await tester.pump();
    expect(hidden.controller!.text, replacement);
    await _switchTo(tester, tabs, 'a0');
    expect(_body(tester, 'a0').controller, same(hidden.controller));
    expect(_body(tester, 'a0').controller!.text, replacement);
    await _unmount(tester);
  }, variant: linux);

  testWidgets(
    'a hidden send still opens its response after narrowing to a phone',
    (tester) async {
      final pending = Completer<HttpResponseEntity>();
      final tabs = await _boot(tester, receipt: pending);
      tabs.add(const SendRequest(tabId: 'a0'));
      await tester.pump();
      expect(tabs.state.activeTab!.isSending, isTrue);
      await _switchTo(tester, tabs, 'a1');
      await _resize(tester, 480, 880);
      final compact = _body(tester, 'a0', includeHidden: true);
      tester.binding.handleMemoryPressure();
      await _resize(tester, 460, 840);
      expect(_body(tester, 'a0', includeHidden: true), same(compact));
      tester.view.viewInsets = const FakeViewPadding(bottom: 210);
      await tester.pump();
      tester.view.resetViewInsets();
      await tester.pump();
      pending.complete(_nextReply);
      await tester.pump();
      await tester.pump();
      expect(tabs.state.activeTab!.tabId, 'a1');
      expect(tabs.state.tabs.byId('a0')!.response, _nextReply);
      expect(tabs.state.tabs.byId('a0')!.responseHistory, hasLength(1));
      expect(_body(tester, 'a1').readOnly, isFalse);
      tabs.add(const ActivateTab('a0'));
      await tester.pump();
      final phone = tester.widget<TabBarView>(find.byType(TabBarView).first);
      expect(phone.controller!.index, 5);
      final response = tester.widget<CodeEditor>(_editors('a0').hitTestable());
      expect(response.readOnly, isTrue);
      expect(response.controller!.text, contains('done'));
      await _unmount(tester);
    },
    variant: linux,
  );

  testWidgets(
    'a panel change restores the edited request and one delayed result',
    (tester) async {
      final pending = Completer<HttpResponseEntity>();
      final tabs = await _boot(tester, receipt: pending);
      final first = _body(tester, 'a0').controller!..replaceSelection(' ');
      await tester.pump();
      final draft = first.text;
      tabs.add(const SendRequest(tabId: 'a0'));
      await tester.pump();
      await _switchTo(tester, tabs, 'a1');
      await _resize(tester, 1300, 790);
      tabs.add(const SetActivePanel('b'));
      await tester.pump();
      expect(_request('b0'), findsOneWidget);
      expect(_request('a0', includeHidden: true), findsNothing);
      pending.complete(_nextReply);
      await tester.pump();
      expect(tabs.state.activeTab!.tabId, 'b0');
      tabs.add(const SetActivePanel('a'));
      await tester.pump();
      tabs.add(const ActivateTab('a0'));
      await tester.pump();
      expect(_body(tester, 'a0').controller!.text, draft);
      expect(tabs.state.activeTab!.response, _nextReply);
      expect(tabs.state.activeTab!.responseHistory, hasLength(1));
      await _unmount(tester);
    },
    variant: linux,
  );

  testWidgets('an inactive socket accepts frames and keeps its unsent draft', (
    tester,
  ) async {
    final stream = StreamController<RealtimeState>.broadcast();
    addTearDown(stream.close);
    final live = _Realtime();
    const open = RealtimeSession(connected: true, connectionKey: Object());
    const initial = RealtimeState(sessions: {'a0': open});
    whenListen(live, stream.stream, initialState: initial);
    final tabs = await _boot(tester, session: live);
    final old = tabs.state.activeTab!;
    tabs.add(
      UpdateTab(
        old.copyWith(
          config: old.config.copyWith(
            kind: RequestKind.webSocket,
            url: 'wss://test.invalid',
          ),
        ),
      ),
    );
    await tester.pump();
    final input = find.byKey(const ValueKey('realtime_message_input'));
    await tester.enterText(input, 'unsent');
    await tester.pump();
    final composer = tester.widget<TextField>(input).controller!;
    await _switchTo(tester, tabs, 'a1');
    await _resize(tester, 1230, 830);
    tester.binding.handleMemoryPressure();
    await tester.pump();
    stream.add(
      initial.withSession(
        'a0',
        open.copyWith(frames: [RealtimeFrame.incoming('live frame')]),
      ),
    );
    await tester.pump();
    tabs.add(const ActivateTab('a0'));
    await tester.pump();
    expect(tester.widget<TextField>(input).controller, same(composer));
    expect(composer.text, 'unsent');
    expect(find.text('live frame'), findsOneWidget);
    expect(live.state.sessionFor('a0').connectionKey, same(open.connectionKey));
    await _unmount(tester);
  }, variant: linux);
}
