import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/tab_close_plan.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_switcher_sheet.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class _Collections extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;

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

/// Pumps [TabSwitcherSheet] directly (no modal), inside a standard
/// desktop-width viewport so dialogs render as centered modals.
Future<void> _pumpSheet(
  WidgetTester tester,
  TabsBloc bloc, {
  TabsState? state,
  Future<bool> Function(String tabId)? onRequestClose,
}) async {
  final effectiveState = state ?? _twoPanelState();
  when(() => bloc.state).thenReturn(effectiveState);

  await tester.pumpWidget(
    MaterialApp(
      theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
      home: Scaffold(
        body: BlocProvider<TabsBloc>.value(
          value: bloc,
          child: TabSwitcherSheet(
            onRequestClose: onRequestClose ?? (_) async => true,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Opens the sheet through the real [TabSwitcherSheet.show] modal path, so
/// row taps / footer buttons that pop the route can be asserted against.
Future<void> _pumpModal(
  WidgetTester tester,
  TabsBloc bloc, {
  TabsState? state,
}) async {
  when(() => bloc.state).thenReturn(state ?? _twoPanelState());

  final collections = _Collections();
  when(() => collections.state).thenReturn(CollectionsState());
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<TabsBloc>.value(value: bloc),
        BlocProvider<CollectionsBloc>.value(value: collections),
        RepositoryProvider<TabDirtyChecker>.value(
          value: const TabDirtyChecker(),
        ),
      ],
      child: MaterialApp(
        theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => TabSwitcherSheet.show(
                  context,
                  onRequestClose: (_) async => true,
                ),
                child: const Text('OPEN SHEET'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('OPEN SHEET'));
  await tester.pumpAndSettle();
}

TabsState _twoPanelState() {
  final p1 = _panel('p1', 'Panel 1', ['t1']);
  final p2 = _panel('p2', 'Work', ['t2', 't3']);
  return TabsState(panels: [p1, p2], activePanelId: 'p1', tabs: p1.tabs);
}

TabsState _onePanelState() {
  final p1 = _panel('p1', 'Panel 1', ['t1', 't2']);
  return TabsState(panels: [p1], activePanelId: 'p1', tabs: p1.tabs);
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
  });

  group('panel row — chips', () {
    testWidgets('keyboard reaches the label first and Enter never renames it', (
      tester,
    ) async {
      await _pumpModal(tester, bloc);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
      }
      verify(() => bloc.add(const SetActivePanel('p1'))).called(2);
      expect(find.byKey(const ValueKey('name_prompt_field')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('name_prompt_field'));
      expect(field, findsOneWidget);
      await tester.enterText(field, 'Uncommitted name');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      verifyNever(() => bloc.add(any(that: isA<RenamePanel>())));
      expect(find.byType(TabSwitcherSheet), findsOneWidget);
    });

    testWidgets('closing another panel confirms without activating it', (
      tester,
    ) async {
      await _pumpModal(tester, bloc);
      await tester.tap(find.byKey(const ValueKey('sheet_close_panel_p2')));
      await tester.pumpAndSettle();
      expect(find.text('Close "Work" and its 2 tabs?'), findsOneWidget);
      verifyNever(() => bloc.add(any()));
      await tester.tap(find.text('CLOSE').hitTestable());
      await tester.pump();
      final reviewed = _twoPanelState().panels.byId('p2')!;
      final action =
          verify(() => bloc.add(captureAny(that: isA<RemovePanel>())))
                  .captured
                  .single
              as RemovePanel;
      expect(action.panelId, 'p2');
      expect(action.origin, bloc.state.panelOrigin(reviewed));
      expect(action.approval, TabClosePlan(reviewed));
      verifyNever(() => bloc.add(const SetActivePanel('p2')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('panel_chip_p1')).hitTestable(),
        findsOneWidget,
      );
    });

    testWidgets('last panel stays protected in the switcher', (tester) async {
      await _pumpSheet(tester, bloc, state: _onePanelState());
      expect(find.byTooltip('Close panel'), findsNothing);
      expect(find.byIcon(Icons.edit), findsOneWidget);
    });

    testWidgets('cancel a dirty panel review on a narrow screen', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 680);
      final dirty = _tab('t1').copyWith(
        config: const HttpRequestConfigEntity(
          id: 't1',
          url: 'https://example.org',
        ),
      );
      final panel = _panel('p1', 'Work', ['t1']).copyWith(tabs: [dirty]);
      await _pumpModal(
        tester,
        bloc,
        state: TabsState(
          activePanelId: 'p1',
          panels: [
            panel,
            _panel('p2', 'Other', ['t2']),
          ],
          tabs: panel.tabs,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('sheet_close_panel_p1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('REVIEW & SAVE…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CANCEL REVIEW'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('switcher_t1')).hitTestable(),
        findsOneWidget,
      );
      verifyNever(() => bloc.add(any()));
    });

    testWidgets('320px gives the request title its own row above the actions', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      const url = 'https://example.org/orders';
      final tab = _tab('t1').copyWith(
        config: const HttpRequestConfigEntity(
          id: 't1',
          method: 'OPTIONS',
          url: url,
        ),
      );
      final panel = _panel('p1', 'Main', ['t1']).copyWith(tabs: [tab]);
      await _pumpSheet(
        tester,
        bloc,
        state: TabsState(
          activePanelId: 'p1',
          panels: [
            panel,
            _panel('p2', 'Work', ['t2']),
          ],
          tabs: panel.tabs,
        ),
      );
      final title = find.text(url);
      final move = find.byKey(const ValueKey('tab_move_panel_t1'));
      expect(tester.getSize(title).width, greaterThan(200));
      expect(
        tester.getBottomLeft(title).dy,
        lessThan(tester.getTopLeft(move).dy),
      );
      expect(move.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the selected panel is visible even when the strip scrolls', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      final panels = [
        for (var i = 0; i < 8; i++) _panel('p$i', 'Workspace $i', ['t$i']),
      ];
      await _pumpSheet(
        tester,
        bloc,
        state: TabsState(
          panels: panels,
          activePanelId: 'p7',
          tabs: panels.last.tabs,
        ),
      );
      expect(find.text('Workspace 7').hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('sheet_close_panel_p7')).hitTestable(),
        findsOneWidget,
      );
    });

    testWidgets('a vertical wheel reaches the hidden compact panel chips', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 680));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final panels = [
        for (var i = 0; i < 6; i++) _panel('p$i', 'Workspace $i', ['t$i']),
      ];
      await _pumpSheet(
        tester,
        bloc,
        state: TabsState(
          panels: panels,
          activePanelId: 'p0',
          tabs: panels.first.tabs,
        ),
      );
      final label = find.text('Workspace 0');
      final scroll = Scrollable.of(tester.element(label)).position;
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(label),
          scrollDelta: const Offset(0, 40),
        ),
      );
      await tester.pump();
      expect(scroll.pixels, 40);
    });

    testWidgets('a visible second panel keeps the first label in reach', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 640);
      final state = _twoPanelState();
      await _pumpSheet(
        tester,
        bloc,
        state: state.copyWith(
          activePanelId: 'p2',
          tabs: state.panels.last.tabs,
        ),
      );
      expect(find.text('Panel 1').hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('sheet_close_panel_p2')).hitTestable(),
        findsOneWidget,
      );
    });

    testWidgets('shows a chip for each panel', (tester) async {
      await _pumpSheet(tester, bloc);

      expect(find.byKey(const ValueKey('panel_chip_p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('panel_chip_p2')), findsOneWidget);
    });

    testWidgets('shows + New panel chip', (tester) async {
      await _pumpSheet(tester, bloc);

      expect(find.byKey(const ValueKey('sheet_add_panel')), findsOneWidget);
    });

    testWidgets('tapping a panel chip dispatches SetActivePanel', (
      tester,
    ) async {
      await _pumpSheet(tester, bloc);

      await tester.tap(find.text('Work'));
      await tester.pump();

      verify(() => bloc.add(const SetActivePanel('p2'))).called(1);
    });

    testWidgets('the center selects even a one-character panel name', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 680));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final panel = _panel('short', 'X', ['t1']);
      await _pumpSheet(
        tester,
        bloc,
        state: TabsState(
          panels: [
            panel,
            _panel('other', 'B', ['t2']),
          ],
          activePanelId: 'other',
        ),
      );
      final chip = find.byKey(const ValueKey('panel_chip_short'));
      final middle = tester.getCenter(chip);
      await tester.tapAt(middle);
      await tester.pump();
      verify(() => bloc.add(const SetActivePanel('short'))).called(1);
      expect(find.text('RENAME PANEL'), findsNothing);
      await tester.pump(kDoubleTapTimeout);
      await tester.tap(
        find.descendant(of: chip, matching: find.byIcon(Icons.edit)),
      );
      await tester.pump();
      expect(find.text('RENAME PANEL'), findsOneWidget);
      verifyNever(() => bloc.add(any()));
      await tester.pumpAndSettle();
    });

    testWidgets(
      'double tap across activation opens rename for the same panel',
      (tester) async {
        final events = StreamController<TabsState>.broadcast();
        addTearDown(events.close);
        final state = _twoPanelState();
        whenListen(bloc, events.stream, initialState: state);
        await _pumpSheet(tester, bloc, state: state);
        final point = tester.getCenter(find.text('Work'));
        await tester.tapAt(point);
        await tester.pump();
        verify(() => bloc.add(const SetActivePanel('p2'))).called(1);
        events.add(
          state.copyWith(activePanelId: 'p2', tabs: state.panels.last.tabs),
        );
        await tester.pump();
        await tester.pump(kDoubleTapMinTime);
        expect(tester.getCenter(find.text('Work')), point);
        await tester.tapAt(point);
        await tester.pump();
        expect(find.text('RENAME PANEL'), findsOneWidget);
        verifyNever(() => bloc.add(any()));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('RENAME PANEL'), findsNothing);
        verifyNever(() => bloc.add(any()));
      },
    );

    testWidgets('quick taps on different chips only change selection', (
      tester,
    ) async {
      await _pumpSheet(tester, bloc);
      await tester.tap(find.text('Work'));
      await tester.tap(find.text('Panel 1'));
      await tester.pump();
      verifyInOrder([
        () => bloc.add(const SetActivePanel('p2')),
        () => bloc.add(const SetActivePanel('p1')),
      ]);
      expect(find.text('RENAME PANEL'), findsNothing);
      await tester.pump(kDoubleTapTimeout);
      await tester.tap(find.text('Panel 1'));
      await tester.pump();
      expect(find.text('RENAME PANEL'), findsNothing);
      await tester.pump(kDoubleTapTimeout);
    });

    testWidgets('tapping + New panel chip dispatches AddPanel', (tester) async {
      await _pumpSheet(tester, bloc);

      await tester.tap(find.byKey(const ValueKey('sheet_add_panel')));
      await tester.pumpAndSettle();

      verify(() => bloc.add(const AddPanel())).called(1);
    });

    testWidgets('each panel chip shows a pencil rename icon', (tester) async {
      await _pumpSheet(tester, bloc);

      // There should be one edit icon per panel chip (2 panels → 2 icons).
      expect(find.byIcon(Icons.edit), findsNWidgets(2));
    });

    testWidgets(
      'empty rename submission dispatches RenamePanel with empty string',
      (tester) async {
        await _pumpSheet(tester, bloc);

        // Open the rename dialog for p1 via the edit icon inside the p1 chip.
        final editButton = find.byIcon(Icons.edit).first;
        await tester.ensureVisible(editButton);
        await tester.tap(editButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Verify the dialog is open before proceeding.
        expect(find.text('RENAME PANEL'), findsOneWidget);

        // The dialog is open — clear whatever initial text is pre-filled.
        await tester.enterText(
          find.byKey(const ValueKey('name_prompt_field')),
          '',
        );
        await tester.pumpAndSettle();

        // With allowEmpty: true the SAVE button must be enabled — tap it.
        await tester.tap(find.text('SAVE'));
        await tester.pumpAndSettle();

        // The bloc should have received RenamePanel with an empty name.
        // The bloc itself resets empty names to "Panel N"; at this layer we
        // only verify that the event is dispatched with the empty string.
        final action =
            verify(() => bloc.add(captureAny(that: isA<RenamePanel>())))
                    .captured
                    .single
                as RenamePanel;
        expect(action.panelId, 'p1');
        expect(action.name, '');
        expect(action.origin, bloc.state.panelOrigin(bloc.state.activePanel!));
      },
    );
  });

  group('move to panel affordance', () {
    testWidgets('shows move-to-panel button when 2+ panels exist', (
      tester,
    ) async {
      await _pumpSheet(tester, bloc);

      expect(find.byKey(const ValueKey('tab_move_panel_t1')), findsOneWidget);
    });

    testWidgets('does NOT show move-to-panel button when only 1 panel', (
      tester,
    ) async {
      await _pumpSheet(tester, bloc, state: _onePanelState());

      expect(find.byKey(const ValueKey('tab_move_panel_t1')), findsNothing);
    });

    testWidgets(
      'tapping a panel item in the move popup dispatches MoveTabToPanel',
      (tester) async {
        await _pumpSheet(tester, bloc);

        // Open the move popup for tab t1
        await tester.tap(find.byKey(const ValueKey('tab_move_panel_t1')));
        await tester.pumpAndSettle();

        // Tap the 'Work' (p2) panel option
        await tester.tap(find.byKey(const ValueKey('tab_move_to_panel_p2')));
        await tester.pumpAndSettle();

        final origin = bloc.state.actionOrigin(bloc.state.tabs.single);
        verify(() => bloc.add(MoveTabToPanel('t1', 'p2', origin: origin)))
            .called(1);
      },
    );

    testWidgets(
      'tapping New panel item in the move popup dispatches MoveTabToNewPanel',
      (tester) async {
        await _pumpSheet(tester, bloc);

        // Open the move popup for tab t1
        await tester.tap(find.byKey(const ValueKey('tab_move_panel_t1')));
        await tester.pumpAndSettle();

        // Tap the 'NEW PANEL' option
        await tester.tap(
          find.byKey(const ValueKey('tab_move_to_new_panel_t1')),
        );
        await tester.pumpAndSettle();

        final origin = bloc.state.actionOrigin(bloc.state.tabs.single);
        verify(() => bloc.add(MoveTabToNewPanel('t1', origin: origin)))
            .called(1);
      },
    );

    testWidgets(
      'move popup excludes the owning panel; other panels + New panel present',
      (tester) async {
        // Two-panel state: p1 is active and owns t1; p2 owns t2/t3.
        await _pumpSheet(tester, bloc);

        // Open the move popup for t1 (owned by p1).
        await tester.tap(find.byKey(const ValueKey('tab_move_panel_t1')));
        await tester.pumpAndSettle();

        // The owning panel (p1 / 'Panel 1') must NOT appear as a destination.
        expect(
          find.byKey(const ValueKey('tab_move_to_panel_p1')),
          findsNothing,
        );
        // The other panel (p2 / 'Work') MUST appear.
        expect(
          find.byKey(const ValueKey('tab_move_to_panel_p2')),
          findsOneWidget,
        );
        // The 'New panel' entry must still be present.
        expect(
          find.byKey(const ValueKey('tab_move_to_new_panel_t1')),
          findsOneWidget,
        );
      },
    );
  });

  group('tab list', () {
    for (final repaint in [false, true]) {
      for (final action in ['activate', 'pin', 'close']) {
        testWidgets('held sheet press expires on reload, action=$action, '
            'repaint=$repaint', (tester) async {
          final changes = StreamController<TabsState>.broadcast();
          addTearDown(changes.close);
          when(() => bloc.stream).thenAnswer((_) => changes.stream);
          tester.view.physicalSize = const Size(380, 760);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final start = _twoPanelState();
          final before = start.withPanels(start.panels, start.activePanelId);
          await _pumpModal(tester, bloc, state: before);
          final row = find.byKey(const ValueKey('switcher_t1'));
          final target = action == 'activate'
              ? find.descendant(of: row, matching: find.text('NEW REQUEST'))
              : find.descendant(
                  of: row,
                  matching: find.byIcon(
                    action == 'pin' ? Icons.push_pin_outlined : Icons.close,
                  ),
                );
          final press = await tester.startGesture(tester.getCenter(target));
          final after = before.withPanels(
            before.panels,
            before.activePanelId,
            reload: true,
          );
          when(() => bloc.state).thenReturn(after);
          changes.add(after);
          if (repaint) await tester.pumpAndSettle();
          await press.up();
          await tester.pumpAndSettle();
          verifyNever(() => bloc.add(any()));
          expect(find.byType(TabSwitcherSheet), findsOneWidget);
          await tester.tap(target);
          await tester.pumpAndSettle();
          final event = verify(() => bloc.add(captureAny())).captured.single;
          if (action == 'activate') {
            expect(event, ActivateTab('t1', opening: after.openings['t1']));
            expect(find.byType(TabSwitcherSheet), findsNothing);
          } else {
            expect(
              event,
              action == 'pin' ? isA<ToggleTabPin>() : isA<RemoveTab>(),
            );
          }
        });
      }
    }

    testWidgets('held sheet move menu cannot target a reloaded tab', (
      tester,
    ) async {
      final start = _twoPanelState();
      final before = start.withPanels(start.panels, start.activePanelId);
      await _pumpSheet(tester, bloc, state: before);
      await tester.tap(find.byKey(const ValueKey('tab_move_panel_t1')));
      await tester.pumpAndSettle();
      final after = before.withPanels(
        before.panels,
        before.activePanelId,
        reload: true,
      );
      when(() => bloc.state).thenReturn(after);
      await tester.tap(find.byKey(const ValueKey('tab_move_to_panel_p2')));
      await tester.pumpAndSettle();
      verifyNever(() => bloc.add(any()));
    });

    testWidgets('shows tabs from the active panel', (tester) async {
      await _pumpSheet(tester, bloc);

      expect(find.byKey(const ValueKey('switcher_t1')), findsOneWidget);
    });

    testWidgets('shows No open tabs when tab list is empty', (tester) async {
      final p1 = _panel('p1', 'Panel 1', ['t1']);
      // Override tabs to empty (bloc serves a state with no active-panel tabs)
      final emptyState = TabsState(panels: [p1], activePanelId: 'p1');
      await _pumpSheet(tester, bloc, state: emptyState);

      expect(find.text('No open tabs'), findsOneWidget);
    });

    testWidgets(
      'row close button dispatches RemoveTab when the close is confirmed',
      (tester) async {
        await _pumpSheet(tester, bloc);

        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('switcher_t1')),
            matching: find.byIcon(Icons.close),
          ),
        );
        await tester.pumpAndSettle();

        final reviewed = bloc.openRevision(_tab('t1'));
        verify(
          () => bloc.add(
            RemoveTab(
              't1',
              approvedConfig: _tab('t1').config,
              approvedRevision: reviewed,
            ),
          ),
        ).called(1);
      },
    );

    testWidgets('an old approval cannot close a newly loaded row', (
      tester,
    ) async {
      final start = _twoPanelState();
      final before = start.withPanels(start.panels, start.activePanelId);
      final approval = Completer<bool>();
      await _pumpSheet(
        tester,
        bloc,
        state: before,
        onRequestClose: (_) => approval.future,
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('switcher_t1')),
          matching: find.byIcon(Icons.close),
        ),
      );
      final after = before.withPanels(
        before.panels,
        before.activePanelId,
        reload: true,
      );
      when(() => bloc.state).thenReturn(after);
      approval.complete(true);
      await tester.pumpAndSettle();
      verifyNever(() => bloc.add(any(that: isA<RemoveTab>())));
    });

    testWidgets('row close button is a no-op when onRequestClose declines', (
      tester,
    ) async {
      await _pumpSheet(tester, bloc, onRequestClose: (_) async => false);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('switcher_t1')),
          matching: find.byIcon(Icons.close),
        ),
      );
      await tester.pumpAndSettle();

      verifyNever(() => bloc.add(any(that: isA<RemoveTab>())));
    });

    testWidgets('dragging the row handle dispatches ReorderTabs', (
      tester,
    ) async {
      await _pumpSheet(tester, bloc, state: _onePanelState());

      final handle = find.descendant(
        of: find.byKey(const ValueKey('switcher_t1')),
        matching: find.byIcon(Icons.drag_handle),
      );
      // Drag row t1 well below row t2, with settled frames between moves so
      // the ReorderableListView registers the displacement.
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.moveBy(const Offset(0, 60));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.moveBy(const Offset(0, 60));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();

      final captured = verify(() => bloc.add(captureAny())).captured;
      expect(
        captured.whereType<ReorderTabs>().single.panelId,
        'p1',
        reason: 'the drag handle must dispatch a ReorderTabs event',
      );
    });
  });

  group('modal show() path', () {
    testWidgets(
      'tapping a tab row dispatches ActivateTab and dismisses the sheet',
      (tester) async {
        await _pumpModal(tester, bloc);
        expect(find.byType(TabSwitcherSheet), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('switcher_t1')));
        await tester.pumpAndSettle();

        verify(() => bloc.add(const ActivateTab('t1'))).called(1);
        expect(find.byType(TabSwitcherSheet), findsNothing);
      },
    );

    testWidgets('NEW TAB footer dispatches AddTab and dismisses the sheet', (
      tester,
    ) async {
      await _pumpModal(tester, bloc);

      await tester.tap(find.text('NEW TAB'));
      await tester.pumpAndSettle();

      verify(() => bloc.add(const AddTab())).called(1);
      expect(find.byType(TabSwitcherSheet), findsNothing);
    });

    testWidgets(
      'CLOSE footer dismisses the sheet without dispatching anything',
      (tester) async {
        await _pumpModal(tester, bloc);

        await tester.tap(find.text('CLOSE'));
        await tester.pumpAndSettle();

        expect(find.byType(TabSwitcherSheet), findsNothing);
        verifyNever(() => bloc.add(any()));
      },
    );
  });
}
