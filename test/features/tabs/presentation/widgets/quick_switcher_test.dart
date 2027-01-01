// Quick switching owns a frozen MRU order only while the overlay is open.
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_groups.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class _Repository extends Mock implements TabsRepository;

class _Send extends Mock implements SendRequestUseCase;

class _Tabs extends TabsBloc {
  new() : super(repository: _Repository(), sendRequestUseCase: _Send());

  final events = <TabsEvent>[];
  @override
  void add(TabsEvent event) => events.add(event);

  TabsState _current = const TabsState();
  @override
  TabsState get state => _current;

  void reload() {
    _current = _current.withPanels(
      _current.panels,
      _current.activePanelId,
      reload: true,
    );
  }

  void replace(List<HttpRequestTabEntity> tabs) {
    _current = tabs.isEmpty
        ? const TabsState()
        : TabsState(
            panels: [
              PanelEntity(
                id: 'panel',
                name: 'Panel',
                tabs: tabs,
                activeTabId: tabs.first.tabId,
              ),
            ],
            activePanelId: 'panel',
            tabs: tabs,
          );
  }
}

HttpRequestTabEntity _tab(String id) => HttpRequestTabEntity(
  tabId: id,
  collectionName: id,
  config: HttpRequestConfigEntity(id: id, url: 'https://example.invalid/$id'),
);

Future<BuildContext> _mount(
  WidgetTester tester,
  _Tabs bloc, {
  String theme = 'classic',
  String lang = 'en',
  double scale = 1,
  FocusNode? original,
}) async {
  addTearDown(() {
    bloc.replace([]);
    return bloc.close();
  });
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(lang),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      theme: resolveTheme(theme)(Brightness.light, isCompact: false),
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: scale,
        maxScaleFactor: scale,
        child: child!,
      ),
      home: RepositoryProvider<TabsBloc>.value(
        value: bloc,
        child: Scaffold(
          body: original == null
              ? const SizedBox.shrink()
              : Focus.withExternalFocusNode(
                  autofocus: true,
                  focusNode: original,
                  child: const SizedBox.shrink(),
                ),
        ),
      ),
    ),
  );
  return tester.element(find.byType(Scaffold));
}

List<HttpRequestTabEntity> _sameNames() => [
  for (final id in ['A', 'B', 'C', 'D'])
    _tab(id).copyWith(
      collectionName: 'Example',
      response: const HttpResponseEntity(
        statusCode: 200,
        durationMs: 123,
        headers: {},
        body: 'ok',
      ),
    ),
];

Finder _url(String id) => find.text('https://example.invalid/$id');

void main() {
  for (final overlay in [true, false]) {
    testWidgets(
      'fresh activation keeps its original opening, overlay=$overlay',
      (tester) async {
        final bloc = _Tabs()
          ..replace(_sameNames())
          ..reload();
        final context = await _mount(tester, bloc);
        final opening = bloc.state.openings['B']!;
        if (overlay) {
          final switcher = QuickSwitcher();
          addTearDown(switcher.dispose);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          switcher.step(context, 1);
          await tester.pump();
          expect(find.textContaining('123 ms'), findsOneWidget);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        } else {
          final done = showRecentTabs(context);
          await tester.pumpAndSettle();
          await tester.tap(_url('B'));
          await tester.pumpAndSettle();
          await done;
        }
        await tester.pump();
        expect(bloc.events, [ActivateTab('B', opening: opening)]);
        expect(find.byType(ListTile), findsNothing);
      },
    );
  }

  for (final mouse in [false, true]) {
    testWidgets('a reloaded tab cannot inherit the preview, mouse=$mouse', (
      tester,
    ) async {
      final bloc = _Tabs()
        ..replace(_sameNames())
        ..reload();
      final context = await _mount(tester, bloc);
      final switcher = QuickSwitcher();
      addTearDown(switcher.dispose);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      switcher.step(context, 1);
      await tester.pump();
      final press = mouse
          ? await tester.startGesture(tester.getCenter(_url('B')))
          : null;
      bloc.reload();
      await press?.up();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(bloc.events, isEmpty);
      expect(find.byType(ListTile), findsNothing);
      expect(QuickSwitcher.watchEditor(bloc)(), isTrue);
    });
  }

  testWidgets('a closed target does not dispatch before a later reopen', (
    tester,
  ) async {
    final bloc = _Tabs()
      ..replace(_sameNames())
      ..reload();
    final context = await _mount(tester, bloc);
    final switcher = QuickSwitcher();
    addTearDown(switcher.dispose);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    switcher.step(context, 1);
    await tester.pump();
    bloc.replace([_tab('A')]);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(bloc.events, isEmpty);
  });

  testWidgets('a recent tabs press stays with the opening it showed', (
    tester,
  ) async {
    final bloc = _Tabs()
      ..replace(_sameNames())
      ..reload();
    final context = await _mount(tester, bloc);
    final result = showRecentTabs(context);
    await tester.pumpAndSettle();
    final press = await tester.startGesture(tester.getCenter(_url('B')));
    bloc.reload();
    await press.up();
    await tester.pumpAndSettle();
    expect(bloc.events, isEmpty);
    if (find.byType(ListTile).evaluate().isNotEmpty) {
      Navigator.of(context).pop();
      await tester.pumpAndSettle();
    }
    await result;
  });

  for (final frame in [false, true]) {
    testWidgets('a held click cannot follow Ctrl+Tab, frame=$frame', (
      tester,
    ) async {
      final bloc = _Tabs()..replace(_sameNames());
      final context = await _mount(tester, bloc);
      final switcher = QuickSwitcher();
      addTearDown(switcher.dispose);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      switcher.step(context, 1);
      await tester.pump();
      expect(find.text('Example').hitTestable(), findsNWidgets(3));
      final press = await tester.startGesture(
        tester.getCenter(_url('A').hitTestable()),
        kind: PointerDeviceKind.mouse,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      if (frame) await tester.pump();
      await press.up();
      await tester.pump();
      expect(bloc.events, isEmpty);
      expect(find.textContaining('3/4'), findsOneWidget);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(bloc.events, [const ActivateTab('C')]);
    });
  }

  testWidgets('a complete cycle retires a press even with identical tabs', (
    tester,
  ) async {
    final item = _tab('A');
    final bloc = _Tabs()..replace([item, item.copyWith(tabId: 'B')]);
    final context = await _mount(tester, bloc);
    final switcher = QuickSwitcher();
    addTearDown(switcher.dispose);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    switcher.step(context, 1);
    await tester.pump();
    final first = find.byType(ListTile).hitTestable().first;
    final press = await tester.startGesture(
      tester.getCenter(first),
      kind: PointerDeviceKind.mouse,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
    await press.up();
    await tester.pump();
    expect(bloc.events, isEmpty);
    expect(find.textContaining('2/2'), findsOneWidget);
    await tester.tap(first, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(bloc.events, [const ActivateTab('B')]);
  });

  testWidgets('a deliberate click selects the repeated title by ID once', (
    tester,
  ) async {
    final bloc = _Tabs()..replace(_sameNames());
    final context = await _mount(tester, bloc);
    final switcher = QuickSwitcher();
    addTearDown(switcher.dispose);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    switcher.step(context, 1);
    await tester.pump();
    await tester.tap(_url('C').hitTestable(), kind: PointerDeviceKind.mouse);
    expect(bloc.events, [const ActivateTab('C')]);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(bloc.events, [const ActivateTab('C')]);
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('an unnamed tab keeps the URL out of the live status', (
    tester,
  ) async {
    final bloc = _Tabs()
      ..replace([_tab('A'), _tab('B').copyWith(collectionName: null)]);
    final context = await _mount(tester, bloc);
    final switcher = QuickSwitcher();
    addTearDown(switcher.dispose);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    switcher.step(context, 1);
    await tester.pump();
    expect(
      tester.getSemantics(find.bySemanticsLabel('Quick switcher · 2/2 · GET')),
      isSemantics(isLiveRegion: true),
    );
    expect(_url('B').hitTestable(), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(bloc.events, isEmpty);
  });

  testWidgets('the current preview is announced and Escape restores focus', (
    tester,
  ) async {
    final bloc = _Tabs()..replace(_sameNames());
    final received = <LogicalKeyboardKey>[];
    final focus = FocusNode(
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.keyW) {
          received.add(event.logicalKey);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
    );
    addTearDown(focus.dispose);
    final context = await _mount(tester, bloc, original: focus);
    final switcher = QuickSwitcher();
    addTearDown(switcher.dispose);
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    switcher.step(context, 1);
    await tester.pump();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    expect(received, isEmpty);
    expect(
      tester.getSemantics(_url('B')),
      isSemantics(isSelected: true, hasTapAction: true),
    );
    int announcement(String position) {
      final node = tester.getSemantics(
        find.bySemanticsLabel('Quick switcher · $position · GET Example'),
      );
      expect(node, isSemantics(isLiveRegion: true));
      return node.id;
    }

    final first = announcement('2/4');
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(740, 224);
    bloc.replace([_tab('A'), _tab('B'), _tab('C'), _tab('D')]);
    await tester.pump();
    // Resizing and background changes do not post a new announcement.
    expect(announcement('2/4'), first);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(
      tester.getSemantics(_url('A')),
      isSemantics(isSelected: true, hasTapAction: true),
    );
    expect(announcement('1/4'), first);
    expect(
      tester.getSemantics(_url('B')),
      isSemantics(isLiveRegion: false, isSelected: false),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    expect(received, [LogicalKeyboardKey.keyW]);
    expect(bloc.events, isEmpty);
  });

  for (final (lang, scale, theme, size) in [
    ('pt', 1.5, 'classic', const Size(900, 220)),
    ('es', 2.0, 'glass', const Size(360, 196)),
    ('es', 2.0, 'brutalist', const Size(320, 160)),
  ]) {
    testWidgets('a short $theme viewport fits the choice at $scale× ($lang)', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      final bloc = _Tabs()..replace(_sameNames());
      final context = await _mount(
        tester,
        bloc,
        theme: theme,
        lang: lang,
        scale: scale,
      );
      final switcher = QuickSwitcher();
      addTearDown(switcher.dispose);
      void visible(String name) {
        expect(tester.takeException(), isNull);
        final selected = find.ancestor(
          of: _url(name),
          matching: find.byType(ListTile),
        );
        expect(tester.widget<ListTile>(selected).selected, isTrue);
        final row = tester.getRect(selected);
        final card = tester.getRect(find.byType(Card));
        expect(row.top, greaterThanOrEqualTo(card.top));
        expect(row.bottom, lessThanOrEqualTo(card.bottom));
        expect(_url(name).hitTestable(), findsOneWidget);
      }

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      switcher.step(context, 1);
      await tester.pump();
      visible('B');
      expect(
        find.bySemanticsLabel('${context.l10n.workQuick} · 2/4 · GET Example'),
        findsOneWidget,
      );
      // All neighbors and the response status are still reachable.
      await tester.drag(_url('B'), const Offset(0, -520));
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('123 ms').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      visible('C');
      tester.view.physicalSize = const Size(900, 800);
      await tester.pump();
      visible('C');
      expect(find.text('Example').hitTestable(), findsNWidgets(3));
      expect(find.textContaining('123 ms').hitTestable(), findsOneWidget);
      tester.view.physicalSize = size;
      await tester.pump();
      visible('C');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(bloc.events, [const ActivateTab('C')]);
    });
  }

  testWidgets(
    'a skipped quick switch leaves the editor and next snapshot alone',
    (tester) async {
      final bloc = _Tabs();
      final context = await _mount(tester, bloc);
      final switcher = QuickSwitcher();
      addTearDown(switcher.dispose);
      final stillEditing = QuickSwitcher.watchEditor(bloc);
      bloc.replace([_tab('outdated')]);
      switcher.step(context, 1);
      bloc.replace([_tab('replacement')]);
      switcher.step(context, -1);
      await tester.pump();
      expect(find.byType(ListTile), findsNothing);
      expect(stillEditing(), isTrue);
      expect(bloc.events, isEmpty);

      bloc.replace([_tab('A'), _tab('B'), _tab('C')]);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      switcher.step(context, -1);
      await tester.pump();
      expect(find.text('C').hitTestable(), findsOneWidget);
      expect(find.text('outdated'), findsNothing);
      expect(stillEditing(), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(find.byType(ListTile), findsNothing);
      expect(bloc.events, isEmpty);
      expect(QuickSwitcher.watchEditor(bloc)(), isTrue);
    },
  );

  testWidgets('the open preview freezes order until the final Ctrl release', (
    tester,
  ) async {
    final bloc = _Tabs()..replace([_tab('A'), _tab('B'), _tab('C')]);
    final context = await _mount(tester, bloc);
    final switcher = QuickSwitcher();
    addTearDown(switcher.dispose);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlRight);
    switcher.step(context, 1);
    await tester.pump();
    expect(
      tester.widget<ListTile>(find.widgetWithText(ListTile, 'B')).selected,
      isTrue,
    );

    bloc.replace([_tab('A'), _tab('C'), _tab('B')]);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlRight);
    await tester.pump();
    expect(bloc.events, isEmpty);
    expect(
      tester.widget<ListTile>(find.widgetWithText(ListTile, 'C')).selected,
      isTrue,
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(bloc.events, [const ActivateTab('C')]);
    expect(find.byType(ListTile), findsNothing);
  });
}
