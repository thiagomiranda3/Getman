import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/home/presentation/widgets/tab_chip.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_switcher_sheet.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class _FakeTabsEvent extends Fake implements TabsEvent;

HttpRequestTabEntity _tab(String id) => HttpRequestTabEntity(
  tabId: id,
  config: HttpRequestConfigEntity(id: id),
);

PanelEntity _panel(String id, String name, List<String> tabIds) => PanelEntity(
  id: id,
  name: name,
  tabs: [for (final t in tabIds) _tab(t)],
  activeTabId: tabIds.first,
);

Widget _host(TabsBloc bloc) {
  return MaterialApp(
    theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
    home: Scaffold(
      body: BlocProvider<TabsBloc>.value(
        value: bloc,
        child: TabChip(onRequestClose: (context, tabId) async => true),
      ),
    ),
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeTabsEvent());
  });

  late MockTabsBloc bloc;

  setUp(() {
    bloc = MockTabsBloc();
    when(() => bloc.isClosed).thenReturn(false);
  });

  testWidgets('shows panel name and counter in badge — Panel 1 · 1/1 ▾', (
    tester,
  ) async {
    final panel = _panel('p1', 'Panel 1', ['t1']);
    final state = TabsState(
      panels: [panel],
      activePanelId: 'p1',
      tabs: panel.tabs,
    );
    when(() => bloc.state).thenReturn(state);

    await tester.pumpWidget(_host(bloc));

    // The badge shows "Panel 1 · 1/1 ▾"
    expect(find.text('Panel 1 · 1/1 ▾'), findsOneWidget);
  });

  testWidgets('shows panel name with correct counter for second tab', (
    tester,
  ) async {
    final panel = _panel('p1', 'Panel 1', ['t1', 't2', 't3', 't4', 't5']);
    final state = TabsState(
      panels: [panel],
      activePanelId: 'p1',
      tabs: panel.tabs,
      activeIndex: 1, // second tab (2/5)
    );
    when(() => bloc.state).thenReturn(state);

    await tester.pumpWidget(_host(bloc));

    // The badge shows "Panel 1 · 2/5 ▾"
    expect(find.text('Panel 1 · 2/5 ▾'), findsOneWidget);
  });

  testWidgets('shows "0" when there are no tabs', (tester) async {
    const state = TabsState();
    when(() => bloc.state).thenReturn(state);

    await tester.pumpWidget(_host(bloc));

    expect(find.text('0'), findsOneWidget);
  });

  testWidgets('shows active tab title next to the badge', (tester) async {
    final panel = _panel('p1', 'Panel 1', ['t1']);
    final state = TabsState(
      panels: [panel],
      activePanelId: 'p1',
      tabs: panel.tabs,
    );
    when(() => bloc.state).thenReturn(state);

    await tester.pumpWidget(_host(bloc));

    // The active tab's displayTitle should appear as separate text
    expect(find.text(panel.tabs.first.displayTitle), findsOneWidget);
  });

  testWidgets('uses the active panel name from state.activePanel', (
    tester,
  ) async {
    final panel1 = _panel('p1', 'Personal', ['t1']);
    final panel2 = _panel('p2', 'Work', ['t2']);
    final state = TabsState(
      panels: [panel1, panel2],
      activePanelId: 'p2', // Work panel is active
      tabs: panel2.tabs,
    );
    when(() => bloc.state).thenReturn(state);

    await tester.pumpWidget(_host(bloc));

    expect(find.text('Work · 1/1 ▾'), findsOneWidget);
  });

  testWidgets('shows NO TABS as the title when there are no tabs', (
    tester,
  ) async {
    when(() => bloc.state).thenReturn(const TabsState());

    await tester.pumpWidget(_host(bloc));

    expect(find.text('NO TABS'), findsOneWidget);
    // Before LoadTabs there are no panels to switch to (tabs-and-panels.md).
    await tester.tap(find.byType(TabChip));
    await tester.pumpAndSettle();
    expect(find.byType(TabSwitcherSheet), findsNothing);
  });

  testWidgets('empty panels can still switch back to another panel', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 720);
    final empty = _panel('p2', 'Sandbox', [
      't2',
    ]).copyWith(tabs: const [], activeTabId: '');
    when(() => bloc.state).thenReturn(
      TabsState(
        panels: [
          _panel('p1', 'Work', ['t1']),
          empty,
        ],
        activePanelId: 'p2',
      ),
    );
    await tester.pumpWidget(_host(bloc));
    await tester.tap(find.byType(TabChip));
    await tester.pumpAndSettle();
    expect(find.byType(TabSwitcherSheet), findsOneWidget);
    await tester.tap(find.text('Work'));
    await tester.pump(const Duration(milliseconds: 500));
    verify(() => bloc.add(const SetActivePanel('p1'))).called(1);
  });

  testWidgets('tapping the chip opens the tab switcher sheet', (tester) async {
    final panel = _panel('p1', 'Panel 1', ['t1']);
    final state = TabsState(
      panels: [panel],
      activePanelId: 'p1',
      tabs: panel.tabs,
    );
    when(() => bloc.state).thenReturn(state);

    await tester.pumpWidget(_host(bloc));

    await tester.tap(find.text('Panel 1 · 1/1 ▾'));
    await tester.pumpAndSettle();

    expect(find.byType(TabSwitcherSheet), findsOneWidget);
    expect(find.text('OPEN TABS · 1'), findsOneWidget);

    // Closing a row from the sheet routes through the chip's onRequestClose
    // bridge and dispatches RemoveTab once confirmed.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('switcher_t1')),
        matching: find.byIcon(Icons.close),
      ),
    );
    await tester.pumpAndSettle();
    final reviewed = bloc.openRevision(panel.tabs.single);
    verify(
      () => bloc.add(
        RemoveTab(
          't1',
          approvedConfig: panel.tabs.single.config,
          approvedRevision: reviewed,
        ),
      ),
    ).called(1);
  });

  testWidgets('chip title tracks tab-title emissions while the user types', (
    tester,
  ) async {
    final panel = _panel('p1', 'Panel 1', ['t1']);
    final before = TabsState(
      panels: [panel],
      activePanelId: 'p1',
      tabs: panel.tabs,
    );
    // Same tab, now with a URL → displayTitle changes → buildWhen must fire.
    const typedTab = HttpRequestTabEntity(
      tabId: 't1',
      config: HttpRequestConfigEntity(id: 't1', url: 'https://typed.dev/x'),
    );
    const typedPanel = PanelEntity(
      id: 'p1',
      name: 'Panel 1',
      tabs: [typedTab],
      activeTabId: 't1',
    );
    final after = TabsState(
      panels: const [typedPanel],
      activePanelId: 'p1',
      tabs: typedPanel.tabs,
    );
    whenListen(bloc, Stream.fromIterable([after]), initialState: before);

    await tester.pumpWidget(_host(bloc));
    expect(find.text('NEW REQUEST'), findsOneWidget);

    await tester.pump(); // deliver the emission
    expect(find.text('https://typed.dev/x'), findsOneWidget);
    expect(find.text('NEW REQUEST'), findsNothing);
  });
}
