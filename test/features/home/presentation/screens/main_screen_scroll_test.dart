// Exercise the real strip, shell shortcuts, sidebar input and request views
// with in-memory tab data and no external services.
import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/navigation/url_focus_registry.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/sidebar_search_field.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/home/presentation/widgets/main_screen_actions.dart';
import 'package:getman/features/home/presentation/widgets/tab_content_stack.dart';
import 'package:getman/features/home/presentation/widgets/tab_strip.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/main.dart' show buildAppShortcuts;
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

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

PanelEntity _panel(String id, {int active = 0}) => PanelEntity(
  id: id,
  name: id,
  activeTabId: '$id$active',
  tabs: [
    for (var i = 0; i < 9; i++)
      HttpRequestTabEntity(
        tabId: '$id$i',
        config: HttpRequestConfigEntity(id: '$id$i'),
      ),
  ],
);

const Key _searchKey = ValueKey('search');
const Key _dialogKey = ValueKey('dialog');
Finder _tab(String id) => find.byKey(ValueKey('tab_$id'));
Finder _close(String id) => find.byKey(ValueKey('tab_close_$id'));
Finder _editor(String id) => find.descendant(
  of: find.byKey(ValueKey('view_$id')),
  matching: find.byKey(const ValueKey('url_field')),
);

FocusNode _focus(WidgetTester tester, Finder field) => tester
    .widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    )
    .focusNode;

Finder get _list => find.descendant(
  of: find.byType(TabStrip),
  matching: find.byType(ReorderableListView),
);

ScrollPosition _strip(WidgetTester tester) =>
    tester.widget<ReorderableListView>(_list).scrollController!.position;

Future<TabsBloc> _pumpStrip(
  WidgetTester tester, {
  bool reduceMotion = false,
  bool secondPanel = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1400, 820);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final repo = _TabsRepository();
  when(repo.getPanels).thenAnswer(
    (_) async => [_panel('a'), if (secondPanel) _panel('b', active: 7)],
  );
  when(repo.getActivePanelId).thenAnswer((_) async => 'a');
  when(() => repo.putPanel(any())).thenAnswer((_) async {});
  when(() => repo.savePanelMeta(any(), any())).thenAnswer((_) async {});
  when(() => repo.deleteTabs(any())).thenAnswer((_) async {});
  final tabs = TabsBloc(repository: repo, sendRequestUseCase: _Send())
    ..add(const LoadTabs());
  addTearDown(tabs.close);
  await tabs.stream.firstWhere((state) => state.tabs.isNotEmpty);
  final collections = SavedCollectionsBloc();
  addTearDown(collections.close);
  final settings = _Settings();
  when(() => settings.state).thenReturn(SettingsState.initial());
  final environments = _Environments();
  when(() => environments.state).thenReturn(const EnvironmentsState());
  final realtime = _Realtime();
  when(() => realtime.state).thenReturn(const RealtimeState());
  final history = _History();
  when(() => history.state).thenReturn(const HistoryState());
  final search = SidebarSearchController((_) {});
  addTearDown(search.dispose);
  await tester.pumpWidget(
    MaterialApp(
      shortcuts: {
        ...WidgetsApp.defaultShortcuts,
        ...buildAppShortcuts(useMeta: false),
      },
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: tabs),
            BlocProvider<CollectionsBloc>.value(value: collections),
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<EnvironmentsBloc>.value(value: environments),
            BlocProvider<RealtimeBloc>.value(value: realtime),
            BlocProvider<HistoryBloc>.value(value: history),
            RepositoryProvider(create: (_) => UrlFocusRegistry()),
            ChangeNotifierProvider(create: (_) => RequestSectionIndex()),
          ],
          child: RepositoryProvider.value(
            value: const TabDirtyChecker(),
            child: MainScreenActions(
              child: BlocBuilder<TabsBloc, TabsState>(
                buildWhen: (before, after) =>
                    before.panels != after.panels ||
                    before.activePanelId != after.activePanelId,
                builder: (context, state) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(disableAnimations: reduceMotion),
                  child: Column(
                    children: [
                      TabStrip(state: state, includeMenuButton: false),
                      SidebarSearchField(
                        controller: search,
                        fieldKey: _searchKey,
                        hint: 'Search',
                      ),
                      Expanded(
                        child: TabContentStack(
                          tabs: state.tabs,
                          activeIndex: state.activeIndex,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tabs;
}

Future<void> _shortcut(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (key == LogicalKeyboardKey.tab) await tester.pump();
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
  await tester.pump();
}

Future<void> _startClosing(WidgetTester tester) async {
  await tester.showKeyboard(_editor('a0'));
  await tester.tap(_close('a0'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  expect(
    tester.getSize(_tab('a0')).width,
    inExclusiveRange(0, tester.getSize(_tab('a1')).width),
  );
}

void _expectEditorShortcut() {
  final focused = FocusManager.instance.primaryFocus!.context!;
  expect(Actions.maybeFind<BeautifyJsonIntent>(focused), isNotNull);
}

void main() {
  setUpAll(() => registerFallbackValue(_panel('fixture')));

  testWidgets('D7: keep manual scroll until a panel switch at the same index', (
    tester,
  ) async {
    final bloc = await _pumpStrip(tester, secondPanel: true);
    await _shortcut(tester, LogicalKeyboardKey.digit8);
    await tester.pumpAndSettle();
    expect(_close('a7').hitTestable(), findsOneWidget);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(_list),
        scrollDelta: const Offset(0, -2000),
      ),
    );
    await tester.pumpAndSettle();
    expect(_strip(tester).pixels, 0);
    bloc.add(const RemoveTab('a8'));
    await tester.pumpAndSettle();
    expect(bloc.state.activeTab?.tabId, 'a7');
    expect(_strip(tester).pixels, 0);
    await tester.showKeyboard(find.byKey(_searchKey));
    await _shortcut(tester, LogicalKeyboardKey.digit2, shift: true);
    await tester.pumpAndSettle();
    expect(bloc.state.activeTab?.tabId, 'b7');
    expect(_close('b7').hitTestable(), findsOneWidget);
    _expectEditorShortcut();
  });

  testWidgets('a rapid return to a visible tab cancels the previous reveal', (
    tester,
  ) async {
    final bloc = await _pumpStrip(tester);
    await _shortcut(tester, LogicalKeyboardKey.digit9);
    await tester.pump(const Duration(milliseconds: 12));
    expect(_strip(tester).pixels, greaterThan(0));
    // Retarget once first. Completion of the old animation must not hide
    // the newer animation from the next switch.
    await _shortcut(tester, LogicalKeyboardKey.digit6);
    await tester.pump(const Duration(milliseconds: 12));
    final viewport = tester.getRect(_list);
    final chip = tester.getRect(_tab('a1'));
    expect(chip.intersect(viewport), chip);
    await _shortcut(tester, LogicalKeyboardKey.digit2);
    expect(bloc.state.activeTab?.tabId, 'a1');
    final selectedAt = _strip(tester).pixels;
    await tester.pumpAndSettle();
    expect(_strip(tester).pixels, selectedAt);
    expect(_close('a1').hitTestable(), findsOneWidget);
  });

  testWidgets(
    'a reverse wrap and immediate switch back keeps the first tab visible',
    (tester) async {
      final bloc = await _pumpStrip(tester);
      await _shortcut(tester, LogicalKeyboardKey.tab, shift: true);
      expect(bloc.state.activeTab?.tabId, 'a8');
      await _shortcut(tester, LogicalKeyboardKey.tab);
      expect(bloc.state.activeTab?.tabId, 'a0');
      await tester.pumpAndSettle();
      expect(_strip(tester).pixels, 0);
      expect(_close('a0').hitTestable(), findsOneWidget);
    },
  );

  testWidgets('a manual drag stays in control when the strip resizes', (
    tester,
  ) async {
    await _pumpStrip(tester);
    final position = _strip(tester);
    var cancelled = false;
    final drag = position.drag(DragStartDetails(), () => cancelled = true);
    void move() => drag.update(
      DragUpdateDetails(
        globalPosition: Offset.zero,
        delta: const Offset(-100, 0),
        primaryDelta: -100,
      ),
    );
    move();
    await tester.pump();
    final moved = position.pixels;
    expect(moved, greaterThan(0));
    tester.view.physicalSize = const Size(1200, 820);
    await tester.pump();
    expect(cancelled, isFalse);
    move();
    expect(position.pixels, greaterThan(moved));
    drag.end(DragEndDetails(primaryVelocity: 0));
    await tester.pumpAndSettle();
  });

  testWidgets('a wider window cancels a reveal that became unnecessary', (
    tester,
  ) async {
    await _pumpStrip(tester);
    await _shortcut(tester, LogicalKeyboardKey.digit6);
    await tester.pump(const Duration(milliseconds: 20));
    final startedAt = _strip(tester).pixels;
    expect(startedAt, greaterThan(0));
    tester.view.physicalSize = const Size(2050, 820);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(_strip(tester).pixels, startedAt);
    expect(_close('a5').hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(1250, 820);
    await tester.pumpAndSettle();
    expect(_strip(tester).pixels, greaterThan(startedAt));
    expect(_close('a5').hitTestable(), findsOneWidget);
  });

  testWidgets('the wheel takes over a reveal until the next navigation', (
    tester,
  ) async {
    await _pumpStrip(tester);
    await _shortcut(tester, LogicalKeyboardKey.digit9);
    await tester.pump(const Duration(milliseconds: 12));
    final start = _strip(tester).pixels;
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(_list),
        scrollDelta: const Offset(0, 150),
      ),
    );
    await tester.pumpAndSettle();
    expect(_strip(tester).pixels, closeTo(start + 150, 0.01));
    await _shortcut(tester, LogicalKeyboardKey.digit1);
    await tester.pumpAndSettle();
    expect(_close('a0').hitTestable(), findsOneWidget);
  });

  testWidgets('reduced motion reveals either end immediately', (tester) async {
    await _pumpStrip(tester, reduceMotion: true);
    await _shortcut(tester, LogicalKeyboardKey.digit9);
    expect(_strip(tester).pixels, _strip(tester).maxScrollExtent);
    expect(_strip(tester).isScrollingNotifier.value, isFalse);
    expect(_close('a8').hitTestable(), findsOneWidget);
    await _shortcut(tester, LogicalKeyboardKey.digit1);
    expect(_strip(tester).pixels, 0);
    expect(_close('a0').hitTestable(), findsOneWidget);
  });

  for (final cached in [false, true]) {
    testWidgets(
      'finishing a close preserves a new sidebar search (cached: $cached)',
      (tester) async {
        final bloc = await _pumpStrip(tester);
        if (cached) {
          await _shortcut(tester, LogicalKeyboardKey.digit2);
          await tester.showKeyboard(_editor('a1'));
          await _shortcut(tester, LogicalKeyboardKey.digit1);
        }
        await _startClosing(tester);
        final search = find.byKey(_searchKey);
        await tester.enterText(search, 'first');
        expect(_focus(tester, search).hasPrimaryFocus, isTrue);
        await tester.pumpAndSettle();
        expect(bloc.state.activeTab?.tabId, 'a1');
        expect(_focus(tester, search).hasPrimaryFocus, isTrue);
        tester.testTextInput.enterText('first result');
        await tester.pump();
        expect(find.text('first result'), findsOneWidget);
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }

  testWidgets(
    'reduced motion keeps focus in search when the active chip closes',
    (tester) async {
      final bloc = await _pumpStrip(tester, reduceMotion: true);
      final search = find.byKey(_searchKey);
      await tester.showKeyboard(search);
      await tester.tap(_close('a0'), kind: PointerDeviceKind.mouse);
      await tester.pump();
      await tester.pump();
      expect(bloc.state.activeTab?.tabId, 'a1');
      expect(_focus(tester, search).hasPrimaryFocus, isTrue);
    },
  );

  testWidgets('chip and shortcut navigation restore editor focus from search', (
    tester,
  ) async {
    await _pumpStrip(tester);
    final search = find.byKey(_searchKey);
    await tester.showKeyboard(_editor('a0'));
    await tester.tap(_tab('a1'));
    await tester.pumpAndSettle();
    await tester.showKeyboard(_editor('a1'));
    await tester.showKeyboard(search);
    await tester.tap(_tab('a0'));
    await tester.pumpAndSettle();
    expect(_focus(tester, _editor('a0')).hasPrimaryFocus, isTrue);
    await tester.showKeyboard(search);
    await _shortcut(tester, LogicalKeyboardKey.digit2);
    await tester.pumpAndSettle();
    expect(_focus(tester, _editor('a1')).hasPrimaryFocus, isTrue);
  });

  testWidgets('a close from an editor restores the previous focused field', (
    tester,
  ) async {
    await _pumpStrip(tester);
    await _shortcut(tester, LogicalKeyboardKey.digit2);
    await tester.showKeyboard(_editor('a1'));
    await _shortcut(tester, LogicalKeyboardKey.digit1);
    await _startClosing(tester);
    await tester.pumpAndSettle();
    expect(_focus(tester, _editor('a1')).hasPrimaryFocus, isTrue);
  });

  testWidgets('a tab selected during the close keeps its editor and focus', (
    tester,
  ) async {
    final bloc = await _pumpStrip(tester);
    await _startClosing(tester);
    await tester.tap(_tab('a2'));
    await tester.pump();
    await tester.showKeyboard(_editor('a2'));
    final field = _focus(tester, _editor('a2'));
    await tester.pumpAndSettle();
    expect(bloc.state.activeTab?.tabId, 'a2');
    expect(field.hasPrimaryFocus, isTrue);
  });

  testWidgets('opening a fresh editor keeps its request shortcuts reachable', (
    tester,
  ) async {
    await _pumpStrip(tester);
    _expectEditorShortcut();
    await tester.showKeyboard(find.byKey(_searchKey));
    await _shortcut(tester, LogicalKeyboardKey.digit2);
    _expectEditorShortcut();
    await _shortcut(tester, LogicalKeyboardKey.keyW);
    await tester.pumpAndSettle();
    _expectEditorShortcut();
  });

  testWidgets('the open-tabs search overlay keeps the keyboard during close', (
    tester,
  ) async {
    await _pumpStrip(tester);
    await _startClosing(tester);
    await tester.tap(find.byKey(const ValueKey('open_tabs_button')));
    await tester.pump();
    final search = find.byKey(const ValueKey('open_tabs_search_field'));
    await tester.enterText(search, 'new');
    await tester.pumpAndSettle();
    expect(_focus(tester, search).hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(search, findsNothing);
    _expectEditorShortcut();
  });

  for (final fromSearch in [false, true]) {
    testWidgets(
      'closing behind a dialog preserves focus (from search: $fromSearch)',
      (tester) async {
        final bloc = await _pumpStrip(tester);
        await _startClosing(tester);
        if (fromSearch) await tester.showKeyboard(find.byKey(_searchKey));
        final context = tester.element(find.byType(TabStrip));
        unawaited(
          showDialog<void>(
            context: context,
            builder: (_) => const AlertDialog(
              content: TextField(key: _dialogKey, autofocus: true),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 70));
        expect(_focus(tester, find.byKey(_dialogKey)).hasPrimaryFocus, isTrue);
        await tester.pumpAndSettle();
        expect(bloc.state.activeTab?.tabId, 'a1');
        expect(_focus(tester, find.byKey(_dialogKey)).hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(_dialogKey), findsNothing);
        if (fromSearch) {
          expect(
            _focus(tester, find.byKey(_searchKey)).hasPrimaryFocus,
            isTrue,
          );
        } else {
          _expectEditorShortcut();
        }
      },
    );
  }
}
