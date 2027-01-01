// Real drag gestures and the BLoC queue share a panel, an order and a pin
// boundary. A response update must not invalidate a drop.
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/home/presentation/widgets/tab_strip.dart';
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
import 'package:getman/features/tabs/presentation/widgets/tab_switcher_sheet.dart';
import 'package:mocktail/mocktail.dart';

class _Settings extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc;
class _Environments extends MockBloc<EnvironmentsEvent, EnvironmentsState>
    implements EnvironmentsBloc;
class _Collections extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;
class _Send extends Fake implements SendRequestUseCase;

class _Repo extends Fake implements TabsRepository {
  final orders = <String>[];
  final panelOrders = <String>[];
  @override
  Future<List<PanelEntity>> getPanels() async => [
    for (final (panel, ids) in [
      ('one', 'abcd'),
      ('two', 'wxyz'),
      ('three', 'ef'),
      ('four', 'gh'),
    ])
      PanelEntity(
        id: panel,
        name: panel,
        activeTabId: ids[0],
        tabs: [
          for (final id in ids.split(''))
            HttpRequestTabEntity(
              tabId: id,
              config: HttpRequestConfigEntity(
                id: id,
                url: 'https://example.invalid/$id',
              ),
            ),
        ],
      ),
  ];
  @override
  Future<String?> getActivePanelId() async => 'one';
  @override
  Future<void> putTab(HttpRequestTabEntity tab) async {}
  @override
  Future<void> deleteTabs(List<String> ids) async {}
  @override
  Future<void> putPanel(PanelEntity panel) async {
    orders.add(_order(panel));
  }

  @override
  Future<void> deletePanels(List<String> ids) async {}
  @override
  Future<void> savePanelMeta(List<String> order, String active) async {
    panelOrders.add(order.join(','));
  }
}

String _order(PanelEntity panel) => panel.tabs.map((t) => t.tabId).join();

VoidCallback _moveToEnd(WidgetTester tester, Finder item) {
  final label = WidgetsLocalizations.of(tester.element(item)).reorderItemToEnd;
  return tester
      .widgetList<Semantics>(
        find.ancestor(of: item, matching: find.byType(Semantics)),
      )
      .map(
        (semantics) =>
            semantics.properties.customSemanticsActions?[CustomSemanticsAction(
              label: label,
            )],
      )
      .whereType<VoidCallback>()
      .single;
}

Future<TestGesture> _drag(
  WidgetTester tester,
  Finder from,
  Finder to, {
  bool returnToStart = false,
}) async {
  final start = tester.getCenter(from);
  final end = tester.getCenter(to);
  final gesture = await tester.startGesture(start);
  await tester.pump();
  final delta = end - start;
  await gesture.moveBy(delta / delta.distance * 24);
  await tester.pump(const Duration(milliseconds: 70));
  await gesture.moveTo(returnToStart ? start : end + delta * 0.6);
  await tester.pump(const Duration(milliseconds: 100));
  return gesture;
}

enum _Host {
  strip,
  sheet;

  Finder handle(String id) => switch (this) {
    strip => find.byKey(ValueKey('tab_$id')),
    sheet => find.descendant(
      of: find.byKey(ValueKey('switcher_$id')),
      matching: find.byIcon(Icons.drag_handle),
    ),
  };

  VoidCallback moveToEnd(WidgetTester tester, String id) =>
      _moveToEnd(tester, handle(id));

  Future<TestGesture> drag(
    WidgetTester tester, {
    String from = 'b',
    String to = 'd',
    bool returnToStart = false,
  }) => _drag(tester, handle(from), handle(to), returnToStart: returnToStart);

  Future<(TabsBloc, _Repo)> mount(
    WidgetTester tester, {
    bool loaded = true,
  }) async {
    addTearDown(tester.view.reset);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = this == strip
          ? const Size(1720, 820)
          : const Size(420, 820);
    final repo = _Repo();
    final tabs = TabsBloc(repository: repo, sendRequestUseCase: _Send());
    addTearDown(tabs.close);
    if (loaded) {
      tabs.add(const LoadTabs());
      await tabs.stream.firstWhere((s) => s.tabs.isNotEmpty);
    }
    final settings = _Settings();
    when(() => settings.state).thenReturn(SettingsState.initial());
    final environments = _Environments();
    when(() => environments.state).thenReturn(const EnvironmentsState());
    final collections = _Collections();
    when(() => collections.state).thenReturn(CollectionsState());
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider.value(value: tabs),
          BlocProvider<CollectionsBloc>.value(value: collections),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<EnvironmentsBloc>.value(value: environments),
          RepositoryProvider.value(value: const TabDirtyChecker()),
        ],
        child: MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: Scaffold(
            body: this == strip
                ? Column(
                    children: [
                      BlocBuilder<TabsBloc, TabsState>(
                        // Response and in-place pin changes skip the strip.
                        buildWhen: (p, n) =>
                            p.activePanelId != n.activePanelId ||
                            p.tabs.length != n.tabs.length ||
                            p.tabs.indexed.any(
                              (pair) => pair.$2.tabId != n.tabs[pair.$1].tabId,
                            ),
                        builder: (_, state) =>
                            TabStrip(state: state, includeMenuButton: false),
                      ),
                      const TextField(autofocus: true),
                    ],
                  )
                : TabSwitcherSheet(onRequestClose: (_) async => true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (tabs, repo);
  }
}

Finder _panelHandle(String id) => find.descendant(
  of: find.byKey(ValueKey('panel_row_$id')),
  matching: find.byIcon(Icons.drag_handle),
);

Future<(TabsBloc, _Repo)> _openPanels(WidgetTester tester) async {
  final result = await _Host.strip.mount(tester);
  await tester.tap(find.byKey(const ValueKey('panel_selector_button')));
  await tester.pumpAndSettle();
  return result;
}

String _panels(TabsBloc tabs) => tabs.state.panels.map((p) => p.id).join(',');

void main() {
  group('panel order', () {
    test('empty panels still distinguish two workspace loads', () {
      const panels = [
        PanelEntity(id: 'a', name: 'A', tabs: [], activeTabId: ''),
        PanelEntity(id: 'b', name: 'B', tabs: [], activeTabId: ''),
      ];
      final state = const TabsState().withPanels(panels, 'a', reload: true);
      final order = PanelOrder.capture(state);
      expect(order.matches(state.withPanels(panels, 'b')), isTrue);
      expect(
        order.matches(state.withPanels(panels, 'a', reload: true)),
        isFalse,
      );
    });

    for (final touch in ['none', 'held', 'dropping']) {
      testWidgets('a competing reorder cancels a drag, second touch=$touch', (
        tester,
      ) async {
        final (tabs, repo) = await _openPanels(tester);
        final drag = await _drag(
          tester,
          _panelHandle('two'),
          _panelHandle('four'),
        );
        if (touch == 'dropping') await drag.up();
        if (touch != 'none') {
          final second = await tester.startGesture(
            tester.getCenter(find.byKey(const ValueKey('panel_row_one'))),
          );
          await second.cancel();
        }
        tabs.add(const ReorderPanels(3, 0));
        await tester.pump();
        expect(_panels(tabs), 'four,one,two,three');
        if (touch != 'dropping') await drag.up();
        await tester.pumpAndSettle();
        expect(_panels(tabs), 'four,one,two,three');
        expect(repo.panelOrders, ['four,one,two,three']);
      });
    }

    testWidgets('a reload with identical panels interrupts a landing drag', (
      tester,
    ) async {
      final (tabs, repo) = await _openPanels(tester);
      final handle = _panelHandle('two');
      final drag = await _drag(tester, handle, _panelHandle('four'));
      final before = tabs.state.openings['w'];
      await drag.up();
      tabs.add(const LoadTabs());
      await tester.pump();
      expect(tabs.state.isLoading, isFalse);
      expect(tabs.state.openings['w'], isNot(same(before)));
      await tester.pumpAndSettle();
      expect(_panels(tabs), 'one,two,three,four');
      expect(repo.panelOrders, isEmpty);
      _moveToEnd(tester, handle)();
      await tester.pumpAndSettle();
      expect(_panels(tabs), 'one,three,four,two');
      expect(repo.panelOrders, ['one,three,four,two']);
    });

    testWidgets('a queued close leaves both indices valid', (tester) async {
      final (tabs, repo) = await _openPanels(tester);
      final reorder = tester
          .widget<ReorderableListView>(
            find.ancestor(
              of: _panelHandle('two'),
              matching: find.byType(ReorderableListView),
            ),
          )
          .onReorderItem!;
      tabs.add(const RemovePanel('one'));
      reorder(1, 2);
      await tester.pumpAndSettle();
      expect(_panels(tabs), 'two,three,four');
      expect(repo.panelOrders, ['two,three,four']);
    });

    testWidgets('an accessible move requires the reviewed order', (
      tester,
    ) async {
      final (tabs, repo) = await _openPanels(tester);
      final move = _moveToEnd(tester, _panelHandle('two'));
      tabs.add(const ReorderPanels(3, 0));
      move();
      await tester.pumpAndSettle();
      expect(_panels(tabs), 'four,one,two,three');
      _moveToEnd(tester, _panelHandle('two'))();
      await tester.pumpAndSettle();
      expect(_panels(tabs), 'four,one,three,two');
      expect(repo.panelOrders, ['four,one,two,three', 'four,one,three,two']);
    });

    testWidgets('a rename and tab activity preserve a drag', (tester) async {
      final (tabs, repo) = await _openPanels(tester);
      final drag = await _drag(
        tester,
        _panelHandle('two'),
        _panelHandle('four'),
      );
      const result = HttpResponseEntity(
        statusCode: 200,
        body: 'ok',
        headers: {},
        durationMs: 1,
      );
      tabs
        ..add(const RenamePanel('two', 'Renamed'))
        ..add(UpdateTab(tabs.state.findTab('x')!.copyWith(response: result)))
        ..add(const RemoveTab('w'))
        ..add(const SetActivePanel('two'));
      await tester.pump();
      tabs.add(const AddTab());
      await tester.pump();
      final newTab = tabs.state.activeTab!.tabId;
      await drag.up();
      await tester.pumpAndSettle();
      expect(_panels(tabs), 'one,three,four,two');
      expect(tabs.state.activePanel?.name, 'Renamed');
      expect(tabs.state.activeTab?.tabId, newTab);
      expect(tabs.state.findTab('x')!.response, result);
      expect(tabs.state.findTab('w'), isNull);
      expect(repo.panelOrders.last, 'one,three,four,two');
    });
  });

  testWidgets('strip keeps its scrollbar attached before tabs load', (
    tester,
  ) async {
    final (tabs, _) = await _Host.strip.mount(tester, loaded: false);
    expect(tester.takeException(), isNull);
    tabs.add(const LoadTabs());
    await tester.pumpAndSettle();
    expect(_Host.strip.handle('a').hitTestable(), findsOneWidget);
  });

  for (final host in _Host.values) {
    group(host.name, () {
      testWidgets('a response preserves the dragged tab and selection', (
        tester,
      ) async {
        final (tabs, repo) = await host.mount(tester);
        final drag = await host.drag(tester);
        const result = HttpResponseEntity(
          statusCode: 200,
          body: 'ok',
          headers: {},
          durationMs: 1,
        );
        tabs.add(
          UpdateTab(tabs.state.findTab('b')!.copyWith(response: result)),
        );
        await tester.pump();
        await drag.up();
        await tester.pumpAndSettle();
        expect(_order(tabs.state.activePanel!), 'acdb');
        expect(tabs.state.findTab('b')!.response, result);
        expect(tabs.state.activeTab?.tabId, 'a');
        expect(repo.orders, ['acdb']);
      });
      testWidgets('pin while dragging cannot move the old index occupant', (
        tester,
      ) async {
        final (tabs, repo) = await host.mount(tester);
        final focus = FocusManager.instance.primaryFocus;
        final drag = await host.drag(tester);
        tabs.add(const ToggleTabPin('d'));
        await tester.pump();
        expect(_order(tabs.state.activePanel!), 'dabc');
        await drag.up();
        await tester.pumpAndSettle();
        expect(_order(tabs.state.activePanel!), 'dabc');
        expect(repo.orders, ['dabc']);
        if (host == _Host.strip) {
          expect(FocusManager.instance.primaryFocus, same(focus));
        }
      });
      testWidgets('a reload with identical IDs cancels a held drag', (
        tester,
      ) async {
        final (tabs, repo) = await host.mount(tester);
        final before = tabs.state.openings['b'];
        final drag = await host.drag(tester);
        tabs.add(const LoadTabs());
        await tester.pump();
        expect(tabs.state.openings['b'], isNot(same(before)));
        await drag.up();
        await tester.pumpAndSettle();
        expect(_order(tabs.state.activePanel!), 'abcd');
        expect(repo.orders, isEmpty);
      });
      testWidgets('a queued removal can leave both old indices in range', (
        tester,
      ) async {
        final (tabs, repo) = await host.mount(tester);
        final reorder = tester
            .widget<ReorderableListView>(find.byType(ReorderableListView))
            .onReorderItem!;
        tabs.add(const RemoveTab('a'));
        reorder(1, 2);
        await tester.pumpAndSettle();
        expect(_order(tabs.state.activePanel!), 'bcd');
        expect(repo.orders, ['bcd']);
      });
      testWidgets('a queued close and reopen leaves the same IDs in place', (
        tester,
      ) async {
        final (tabs, _) = await host.mount(tester);
        final move = host.moveToEnd(tester, 'b');
        final opening = tabs.state.openings['b'];
        tabs
          ..add(const RemoveTab('b'))
          ..add(const ReopenClosedTab());
        move();
        await tester.pumpAndSettle();
        expect(tabs.state.openings['b'], isNot(same(opening)));
        expect(tabs.state.activeTab?.tabId, 'b');
        expect(_order(tabs.state.activePanel!), 'abcd');
      });

      testWidgets('closing a tab in another panel preserves this drag', (
        tester,
      ) async {
        final (tabs, _) = await host.mount(tester);
        final drag = await host.drag(tester);
        tabs.add(const RemoveTab('w'));
        await tester.pump();
        expect(_order(tabs.state.panels.byId('two')!), 'xyz');
        await drag.up();
        await tester.pumpAndSettle();
        expect(_order(tabs.state.activePanel!), 'acdb');
      });

      testWidgets('a pin can change the boundary without moving any tab', (
        tester,
      ) async {
        final (tabs, repo) = await host.mount(tester);
        final start = tester.getCenter(host.handle('b'));
        final end = tester.getCenter(host.handle('d'));
        final drag = await tester.startGesture(start);
        tabs.add(const ToggleTabPin('a'));
        await tester.pump();
        expect(_order(tabs.state.activePanel!), 'abcd');
        expect(tabs.state.tabs.first.isPinned, isTrue);
        await drag.moveBy((end - start) * 0.3);
        await tester.pump();
        await drag.moveTo(end + (end - start) * 0.6);
        await drag.up();
        await tester.pumpAndSettle();
        expect(repo.orders, ['abcd']);
        final next = await host.drag(tester);
        await next.up();
        await tester.pumpAndSettle();
        expect(_order(tabs.state.activePanel!), 'acdb');
      });

      for (final noMove in [false, true]) {
        testWidgets('order changes during the drop animation, no-op=$noMove', (
          tester,
        ) async {
          final (tabs, repo) = await host.mount(tester);
          final drag = await host.drag(tester, returnToStart: noMove);
          await drag.up();
          tabs.add(const ReorderTabs(1, 0, panelId: 'one'));
          await tester.pumpAndSettle();
          expect(_order(tabs.state.activePanel!), 'bacd');
          expect(repo.orders, ['bacd']);
        });
      }

      testWidgets(
        'an accessible move targets the source after a queued panel switch',
        (tester) async {
          final (tabs, repo) = await host.mount(tester);
          final move = host.moveToEnd(tester, 'a');
          tabs.add(const SetActivePanel('two'));
          move();
          await tester.pumpAndSettle();
          expect(tabs.state.activePanelId, 'two');
          expect(_order(tabs.state.activePanel!), 'wxyz');
          expect(_order(tabs.state.panels.first), 'bcda');
          expect(repo.orders, ['bcda']);
        },
      );

      testWidgets(
        'a queued reload rejects the old workspace even with identical IDs',
        (tester) async {
          final (tabs, repo) = await host.mount(tester);
          final move = host.moveToEnd(tester, 'a');
          final token = tabs.state.openings['a'];
          tabs.add(const LoadTabs());
          move();
          await tester.pumpAndSettle();
          expect(tabs.state.openings['a'], isNot(same(token)));
          expect(_order(tabs.state.activePanel!), 'abcd');
          expect(repo.orders, isEmpty);
        },
      );
      testWidgets('Escape cancels only this drag', (tester) async {
        final (tabs, repo) = await host.mount(tester);
        final drag = await host.drag(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await drag.up();
        await tester.pumpAndSettle();
        expect(_order(tabs.state.activePanel!), 'abcd');
        expect(repo.orders, isEmpty);
        final next = await host.drag(tester, from: 'd', to: 'a');
        await next.up();
        await tester.pumpAndSettle();
        expect(_order(tabs.state.activePanel!), 'dabc');
      });
    });
  }
}
