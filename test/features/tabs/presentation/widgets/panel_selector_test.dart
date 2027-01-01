import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/collections/presentation/widgets/node_drag_data.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/tab_close_plan.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/panel_selector.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_drag_data.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class MockCollectionsBloc extends Mock implements CollectionsBloc;

class _FakeTabsEvent extends Fake implements TabsEvent;

const String _workPanelId = 'p2';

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

TabsState _twoPanelState() {
  final p1 = _panel('p1', 'Panel 1', ['t1']);
  final work = _panel(_workPanelId, 'Work', ['t2', 't3']);
  return TabsState(panels: [p1, work], activePanelId: 'p1', tabs: p1.tabs);
}

Widget _host(TabsBloc bloc) {
  return MaterialApp(
    theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
    home: Scaffold(
      body: BlocProvider<TabsBloc>.value(
        value: bloc,
        child: const Align(child: PanelSelector()),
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
    when(() => bloc.add(any())).thenAnswer((call) {
      final event = call.positionalArguments.single;
      if (event is RenamePanel) event.accepted!.complete(true);
      if (event is RemovePanel) event.accepted!.complete(true);
    });
    when(() => bloc.isClosed).thenReturn(false);
    when(() => bloc.state).thenReturn(_twoPanelState());
  });

  void expectRename(String id, String name) {
    final action =
        verify(() => bloc.add(captureAny(that: isA<RenamePanel>())))
                .captured
                .single
            as RenamePanel;
    expect(action.panelId, id);
    expect(action.origin, bloc.state.panelOrigin(bloc.state.panels.byId(id)!));
    expect(action.name, name);
  }

  testWidgets('shows the active panel name', (tester) async {
    await tester.pumpWidget(_host(bloc));
    expect(find.text('Panel 1'), findsOneWidget);
  });

  testWidgets('shows active panel name and switches on selection', (
    tester,
  ) async {
    await tester.pumpWidget(_host(bloc));
    expect(find.text('Panel 1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('panel_selector_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('panel_row_$_workPanelId')));
    await tester.pumpAndSettle();

    verify(() => bloc.add(const SetActivePanel(_workPanelId))).called(1);
  });

  testWidgets('new panel footer dispatches AddPanel', (tester) async {
    await tester.pumpWidget(_host(bloc));
    await tester.tap(find.byKey(const ValueKey('panel_selector_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('panel_add_button')));
    await tester.pumpAndSettle();
    verify(() => bloc.add(const AddPanel())).called(1);
  });

  testWidgets(
    'short windows keep the add action visible and Escape releases the barrier',
    (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(700, 320);
      await tester.pumpWidget(_host(bloc));
      final button = find.byKey(const ValueKey('panel_selector_button'));
      await tester.tap(button);
      await tester.pumpAndSettle();
      final add = find.byKey(const ValueKey('panel_add_button'));
      expect(tester.getBottomRight(add).dy, lessThanOrEqualTo(320));
      expect(add.hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(add, findsNothing);
      expect(button.hitTestable(), findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(add.hitTestable(), findsOneWidget);
    },
  );

  testWidgets('Tab and Enter open the panel list without pointer input', (
    tester,
  ) async {
    await tester.pumpWidget(_host(bloc));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('panel_row_p1')).hitTestable(),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byKey(const ValueKey('panel_row_p1')), findsNothing);
  });

  testWidgets('a second click after the double tap interval only dismisses', (
    tester,
  ) async {
    await tester.pumpWidget(_host(bloc));
    final center = tester.getCenter(
      find.byKey(const ValueKey('panel_selector_button')),
    );
    await tester.tapAt(center);
    await tester.pump();
    await tester.pump(kDoubleTapTimeout);
    await tester.tapAt(center);
    await tester.pump();
    expect(find.text('RENAME PANEL'), findsNothing);
    expect(find.byKey(const ValueKey('panel_row_p1')), findsNothing);
  });

  testWidgets('Escape cancels panel drag before dismissing the menu', (
    tester,
  ) async {
    await tester.pumpWidget(_host(bloc));
    await tester.tap(find.byKey(const ValueKey('panel_selector_button')));
    await tester.pumpAndSettle();
    final handle = find.descendant(
      of: find.byKey(const ValueKey('panel_row_p1')),
      matching: find.byIcon(Icons.drag_handle),
    );
    final drag = await tester.startGesture(tester.getCenter(handle));
    await drag.moveBy(const Offset(0, 45));
    await tester.pump();
    await drag.moveBy(const Offset(0, 40));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    verifyNever(() => bloc.add(any()));
    expect(
      find.byKey(const ValueKey('panel_row_p1')).hitTestable(),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byKey(const ValueKey('panel_row_p1')), findsNothing);
  });

  testWidgets('double-tap the name opens rename', (tester) async {
    await tester.pumpWidget(_host(bloc));
    final gesture = find.byKey(const ValueKey('panel_selector_button'));
    await tester.tap(gesture);
    // A frame MUST be pumped between the two taps: the first tap opens an
    // overlay whose full-screen barrier sits on top of the button, so a real
    // double-tap's second tap physically hits the barrier, not the button.
    // Without this pump the overlay never gets a layout pass, so the second
    // tap still (incorrectly) reaches the button's own GestureDetector — that
    // false positive is what let the D1 bug ship undetected.
    await tester.pump();
    // The second tap physically lands on the menu's dismiss barrier (which
    // now covers the button) rather than the button's own GestureDetector —
    // that's the whole point of the fix, so the "missed" hit-test warning is
    // expected here.
    await tester.tap(gesture, warnIfMissed: false); // double
    await tester.pumpAndSettle();
    expect(find.text('RENAME PANEL'), findsOneWidget);
  });

  testWidgets('rename dialog dispatches RenamePanel for the active panel', (
    tester,
  ) async {
    await tester.pumpWidget(_host(bloc));
    final gesture = find.byKey(const ValueKey('panel_selector_button'));
    await tester.tap(gesture);
    await tester.pump(); // see comment above — a real double-tap hits the
    // barrier on its second tap, which requires the overlay to be laid out.
    // The second tap physically lands on the menu's dismiss barrier (which
    // now covers the button) rather than the button's own GestureDetector —
    // that's the whole point of the fix, so the "missed" hit-test warning is
    // expected here.
    await tester.tap(gesture, warnIfMissed: false); // double
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('name_prompt_field')),
      'Renamed',
    );
    await tester.tap(find.text('SAVE'));
    await tester.pumpAndSettle();

    expectRename('p1', 'Renamed');
  });

  testWidgets(
    'dropping a tab onto selector opens menu; tapping a panel row dispatches '
    'MoveTabToPanel',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
          home: Scaffold(
            body: BlocProvider<TabsBloc>.value(
              value: bloc,
              child: const Row(
                children: [
                  LongPressDraggable<TabDragData>(
                    key: ValueKey('drag_source'),
                    data: TabDragData('t1'),
                    feedback: Material(child: Text('t1')),
                    child: SizedBox(
                      width: 100,
                      height: 50,
                      child: ColoredBox(
                        color: Colors.blue,
                        child: Text('drag me'),
                      ),
                    ),
                  ),
                  PanelSelector(),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Long-press to start drag, move to selector, release.
      final sourceCenter = tester.getCenter(
        find.byKey(const ValueKey('drag_source')),
      );
      final targetCenter = tester.getCenter(
        find.byKey(const ValueKey('panel_selector_button')),
      );
      final gesture = await tester.startGesture(sourceCenter);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(targetCenter);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      // Panel menu should now be open in "move" mode.
      // Tap the 'Work' panel row (id: _workPanelId = 'p2').
      await tester.tap(find.byKey(const ValueKey('panel_row_$_workPanelId')));
      await tester.pumpAndSettle();

      verify(() => bloc.add(const MoveTabToPanel('t1', _workPanelId)))
          .called(1);
    },
  );

  testWidgets('dropping a tab onto selector and tapping add-footer dispatches '
      'MoveTabToNewPanel', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
        home: Scaffold(
          body: BlocProvider<TabsBloc>.value(
            value: bloc,
            child: const Row(
              children: [
                LongPressDraggable<TabDragData>(
                  key: ValueKey('drag_source2'),
                  data: TabDragData('t1'),
                  feedback: Material(child: Text('t1')),
                  child: SizedBox(
                    width: 100,
                    height: 50,
                    child: ColoredBox(
                      color: Colors.green,
                      child: Text('drag me'),
                    ),
                  ),
                ),
                PanelSelector(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final sourceCenter = tester.getCenter(
      find.byKey(const ValueKey('drag_source2')),
    );
    final targetCenter = tester.getCenter(
      find.byKey(const ValueKey('panel_selector_button')),
    );
    final gesture = await tester.startGesture(sourceCenter);
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(targetCenter);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    // Tap the "New panel" footer — should dispatch MoveTabToNewPanel.
    await tester.tap(find.byKey(const ValueKey('panel_add_button')));
    await tester.pumpAndSettle();

    verify(() => bloc.add(const MoveTabToNewPanel('t1'))).called(1);
  });

  testWidgets(
    'move mode excludes the panel that owns the dropped tab (the bloc '
    'rejects same-panel moves, so its row was a silently-eaten no-op) and '
    'hides the reorder handles (filtered indices no longer map to the bloc '
    'panel list)',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
          home: Scaffold(
            body: BlocProvider<TabsBloc>.value(
              value: bloc,
              child: const Row(
                children: [
                  // Drags t2, owned by the NON-active 'Work' panel (p2) — the
                  // exclusion must key off ownership, not the active panel.
                  LongPressDraggable<TabDragData>(
                    key: ValueKey('drag_source3'),
                    data: TabDragData('t2'),
                    feedback: Material(child: Text('t2')),
                    child: SizedBox(
                      width: 100,
                      height: 50,
                      child: ColoredBox(
                        color: Colors.red,
                        child: Text('drag me'),
                      ),
                    ),
                  ),
                  PanelSelector(),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final sourceCenter = tester.getCenter(
        find.byKey(const ValueKey('drag_source3')),
      );
      final targetCenter = tester.getCenter(
        find.byKey(const ValueKey('panel_selector_button')),
      );
      final gesture = await tester.startGesture(sourceCenter);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(targetCenter);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      // The owner panel's row is absent; every other panel is offered.
      expect(
        find.byKey(const ValueKey('panel_row_$_workPanelId')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('panel_row_p1')), findsOneWidget);
      // Move mode is a target picker: no reorder handles.
      expect(find.byIcon(Icons.drag_handle), findsNothing);

      // The remaining row still dispatches the move.
      await tester.tap(find.byKey(const ValueKey('panel_row_p1')));
      await tester.pumpAndSettle();
      verify(() => bloc.add(const MoveTabToPanel('t2', 'p1'))).called(1);
    },
  );

  testWidgets(
    'D4: a collection-node drag (NodeDragData) is rejected by the panel '
    'selector — no menu opens, no bloc event dispatched',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
          home: Scaffold(
            body: BlocProvider<TabsBloc>.value(
              value: bloc,
              child: const Row(
                children: [
                  LongPressDraggable<NodeDragData>(
                    key: ValueKey('node_drag_source'),
                    data: NodeDragData('node-1'),
                    feedback: Material(child: Text('node-1')),
                    child: SizedBox(
                      width: 100,
                      height: 50,
                      child: ColoredBox(
                        color: Colors.orange,
                        child: Text('drag me'),
                      ),
                    ),
                  ),
                  PanelSelector(),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final sourceCenter = tester.getCenter(
        find.byKey(const ValueKey('node_drag_source')),
      );
      final targetCenter = tester.getCenter(
        find.byKey(const ValueKey('panel_selector_button')),
      );
      final gesture = await tester.startGesture(sourceCenter);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(targetCenter);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      // A foreign (node) payload must not be accepted by the tab-drop target:
      // no menu opens and no move event fires.
      expect(
        find.byKey(const ValueKey('panel_row_$_workPanelId')),
        findsNothing,
      );
      verifyNever(() => bloc.add(any(that: isA<MoveTabToPanel>())));
      verifyNever(() => bloc.add(any(that: isA<MoveTabToNewPanel>())));
    },
  );

  testWidgets(
    'D2: two accepted drops in a row do not leave the first menu overlay '
    'orphaned (which would permanently soft-lock input behind its '
    'full-screen barrier)',
    (tester) async {
      // Once a menu is open, its full-screen barrier covers the selector
      // button itself, so a *second* real drag-and-drop gesture can never
      // physically reach the DragTarget again — realistic user input can't
      // exercise the reentrancy this guards against. Instead, invoke the
      // DragTarget's accept callback directly twice in a row (the same
      // technique collection_node_row_test.dart uses), which calls
      // `_openMenu` exactly as `onTabDropped` would.
      await tester.pumpWidget(_host(bloc));
      await tester.pumpAndSettle();

      final dragTarget = tester.widget<DragTarget<TabDragData>>(
        find.byType(DragTarget<TabDragData>),
      );

      dragTarget.onAcceptWithDetails!(
        DragTargetDetails<TabDragData>(
          data: const TabDragData('t1'),
          offset: Offset.zero,
        ),
      );
      await tester.pump();
      dragTarget.onAcceptWithDetails!(
        DragTargetDetails<TabDragData>(
          data: const TabDragData('t1'),
          offset: Offset.zero,
        ),
      );
      await tester.pump();

      // Exactly one copy of the menu is mounted — the first drop's overlay
      // must have been removed (not orphaned) before the second was opened.
      expect(
        find.byKey(const ValueKey('panel_row_$_workPanelId')),
        findsOneWidget,
      );
    },
  );

  group('panel drop', () {
    final work = find.byKey(const ValueKey('panel_row_$_workPanelId'));
    final add = find.byKey(const ValueKey('panel_add_button'));
    late TabsState before;
    late TabActionOrigin origin;

    setUp(() {
      final state = _twoPanelState();
      before = state.withPanels(state.panels, state.activePanelId);
      when(() => bloc.state).thenReturn(before);
      origin = before.actionOrigin(before.tabs.single);
    });

    void reload() {
      when(() => bloc.state).thenReturn(
        before.withPanels(before.panels, before.activePanelId, reload: true),
      );
    }

    void drop(WidgetTester tester) {
      final target = tester.widget<DragTarget<TabDragData>>(
        find.byType(DragTarget<TabDragData>),
      );
      target.onAcceptWithDetails!(
        DragTargetDetails(
          data: TabDragData('t1', origin: origin),
          offset: Offset.zero,
        ),
      );
    }

    testWidgets('an expired drag cannot open a target picker', (tester) async {
      await tester.pumpWidget(_host(bloc));
      reload();
      drop(tester);
      await tester.pumpAndSettle();
      expect(work, findsNothing);
      expect(add, findsNothing);
    });

    for (final footer in [true, false]) {
      for (final cause in ['reload', 'escape', 'replacement', 'response']) {
        testWidgets('held destination, cause=$cause, newPanel=$footer', (
          tester,
        ) async {
          await tester.pumpWidget(_host(bloc));
          drop(tester);
          await tester.pumpAndSettle();
          final press = await tester.startGesture(
            tester.getCenter(footer ? add : work),
          );
          switch (cause) {
            case 'reload':
              reload();
            case 'escape':
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            case 'replacement':
              drop(tester);
            case 'response':
              final tab = before.tabs.single.copyWith(
                response: const HttpResponseEntity(
                  statusCode: 204,
                  headers: {},
                  body: '',
                  durationMs: 5,
                ),
              );
              when(() => bloc.state).thenReturn(before.withTab(tab));
          }
          await press.up();
          await tester.pumpAndSettle();
          if (cause == 'response') {
            final event = footer
                ? MoveTabToNewPanel('t1', origin: origin)
                : MoveTabToPanel('t1', _workPanelId, origin: origin);
            verify(() => bloc.add(event)).called(1);
          } else {
            verifyNever(() => bloc.add(any()));
          }
          // Escape on a list row first cancels the held gesture. The
          // footer is outside EscapeDragRegion and dismisses immediately.
          if (cause == 'replacement' || cause == 'escape' && !footer) {
            expect(work, findsOneWidget);
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();
          }
          expect(work, findsNothing);
          await tester.tap(find.byKey(const ValueKey('panel_selector_button')));
          await tester.pumpAndSettle();
          expect(work, findsOneWidget);
        });
      }
    }
  });

  testWidgets('new-panel hint respects the browser and device', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;

    await tester.pumpWidget(_host(bloc));
    await tester.tap(find.byKey(const ValueKey('panel_selector_button')));
    await tester.pumpAndSettle();
    // Reset within the body: the testWidgets invariant check runs before
    // addTearDown, and it forbids a leaked foundation debug override.
    debugDefaultTargetPlatformOverride = null;

    expect(
      find.byTooltip(
        kIsWeb
            ? 'New panel'
            : 'New Panel — '
                  '${shortcutHint(AppShortcutAction.newPanel, useMeta: true)}',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'row rename pencil opens the prompt and dispatches RenamePanel for THAT '
    'row (not the active panel)',
    (tester) async {
      await tester.pumpWidget(_host(bloc));
      await tester.tap(find.byKey(const ValueKey('panel_selector_button')));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('panel_rename_$_workPanelId')),
      );
      await tester.pumpAndSettle();

      expect(find.text('RENAME PANEL'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('name_prompt_field')),
        'Ops',
      );
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();

      expectRename(_workPanelId, 'Ops');
    },
  );

  testWidgets(
    'tapping the barrier outside the button dismisses the menu without '
    'opening rename',
    (tester) async {
      await tester.pumpWidget(_host(bloc));
      await tester.tap(find.byKey(const ValueKey('panel_selector_button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('panel_row_$_workPanelId')),
        findsOneWidget,
      );

      // Let the double-tap window lapse so this cannot read as a double-tap.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('panel_row_$_workPanelId')),
        findsNothing,
      );
      expect(find.text('RENAME PANEL'), findsNothing);
    },
  );

  testWidgets('dragging a panel row handle dispatches ReorderPanels', (
    tester,
  ) async {
    when(() => bloc.isClosed).thenReturn(false);
    await tester.pumpWidget(_host(bloc));
    await tester.tap(find.byKey(const ValueKey('panel_selector_button')));
    await tester.pumpAndSettle();

    final handle = find.descendant(
      of: find.byKey(const ValueKey('panel_row_p1')),
      matching: find.byIcon(Icons.drag_handle),
    );
    // Stepped manual gesture with settled frames between moves so the
    // ReorderableListView registers the displacement.
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pumpAndSettle();

    final captured = verify(() => bloc.add(captureAny())).captured;
    expect(
      captured.whereType<ReorderPanels>(),
      isNotEmpty,
      reason: 'the row drag handle must dispatch a ReorderPanels event',
    );
  });

  testWidgets('row close (X) confirms CLOSE PANEL and dispatches RemovePanel', (
    tester,
  ) async {
    // closePanelWithSavePrompt runs against the ROOT navigator's context, so
    // the blocs + TabDirtyChecker must be provided ABOVE MaterialApp (as the
    // real app shell does).
    final collectionsBloc = MockCollectionsBloc();
    when(() => collectionsBloc.state).thenReturn(CollectionsState());
    when(() => collectionsBloc.stream).thenAnswer((_) => const Stream.empty());

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: bloc),
          BlocProvider<CollectionsBloc>.value(value: collectionsBloc),
        ],
        child: RepositoryProvider<TabDirtyChecker>.value(
          value: const TabDirtyChecker(),
          child: MaterialApp(
            theme: resolveTheme('brutalist')(
              Brightness.light,
              isCompact: false,
            ),
            home: const Scaffold(body: Align(child: PanelSelector())),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('panel_selector_button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('panel_close_$_workPanelId')));
    await tester.pumpAndSettle();

    // Both tabs in 'Work' are pristine/unlinked → clean → simple confirm.
    expect(find.text('CLOSE PANEL?'), findsOneWidget);
    expect(find.text('Close "Work" and its 2 tabs?'), findsOneWidget);

    await tester.tap(find.text('CLOSE'));
    await tester.pumpAndSettle();

    final reviewed = _twoPanelState().panels.byId(_workPanelId)!;
    final action =
        verify(() => bloc.add(captureAny(that: isA<RemovePanel>())))
                .captured
                .single
            as RemovePanel;
    expect(action.panelId, _workPanelId);
    expect(action.origin, bloc.state.panelOrigin(reviewed));
    expect(action.approval, TabClosePlan(reviewed));
  });
}
