// Widget tests for the D1 desktop open-tabs dropdown: opens grouped by
// panel, search filters by name/method/url, clicking a row activates
// panel + tab, Esc closes, dirty tabs show the star.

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
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/open_tabs_dropdown.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc;

class MockCollectionsBloc extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;

class _FakeTabsEvent extends Fake implements TabsEvent;

HttpRequestTabEntity _tab(
  String id, {
  String method = 'GET',
  String url = '',
}) => HttpRequestTabEntity(
  tabId: id,
  config: HttpRequestConfigEntity(id: id, method: method, url: url),
);

TabsState _twoPanelState() {
  final p1 = PanelEntity(
    id: 'p1',
    name: 'Main',
    tabs: [_tab('t1', url: 'https://a.dev/users')],
    activeTabId: 't1',
  );
  final p2 = PanelEntity(
    id: 'p2',
    name: 'Work',
    tabs: [
      _tab('t2', method: 'POST', url: 'https://b.dev/orders'),
      _tab('t3'),
    ],
    activeTabId: 't2',
  );
  return TabsState(panels: [p1, p2], activePanelId: 'p1', tabs: p1.tabs);
}

TabsState _manyTabs() {
  final panels = [
    for (final id in ['a', 'b'])
      PanelEntity(
        id: id,
        name: id == 'a' ? 'Principal' : 'Café',
        activeTabId: '${id}0',
        tabs: [
          for (var i = 0; i < 60; i++)
            _tab(
              '$id$i',
              method: id == 'a' ? 'GET' : 'POST',
              url: 'https://example.invalid/$i',
            ),
        ],
      ),
  ];
  return const TabsState().withPanels(panels, 'a');
}

Widget _host(
  TabsBloc tabs,
  CollectionsBloc collections, {
  Locale? locale,
  double scale = 1,
}) {
  return MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) => MediaQuery.withClampedTextScaling(
      minScaleFactor: scale,
      maxScaleFactor: scale,
      child: child!,
    ),
    theme: resolveTheme('brutalist')(Brightness.light, isCompact: false),
    home: Scaffold(
      body: RepositoryProvider<TabDirtyChecker>.value(
        value: const TabDirtyChecker(),
        child: MultiBlocProvider(
          providers: [
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<CollectionsBloc>.value(value: collections),
          ],
          child: const Align(
            alignment: Alignment.topRight,
            child: OpenTabsDropdown(),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeTabsEvent());
  });

  late MockTabsBloc tabs;
  late MockCollectionsBloc collections;

  setUp(() {
    tabs = MockTabsBloc();
    collections = MockCollectionsBloc();
    when(() => tabs.state).thenReturn(_twoPanelState());
    when(() => collections.state).thenReturn(CollectionsState());
  });

  Future<void> open(
    WidgetTester tester, {
    Locale? locale,
    double scale = 1,
  }) async {
    await tester.pumpWidget(
      _host(tabs, collections, locale: locale, scale: scale),
    );
    await tester.tap(find.byKey(const ValueKey('open_tabs_button')));
    await tester.pumpAndSettle();
  }

  group('search intent', () {
    final search = find.byKey(const ValueKey('open_tabs_search_field'));
    Finder row(String id) => find.byKey(ValueKey('open_tabs_row_$id'));

    void expectChoice(String id) {
      final opening = tabs.state.openings[id]!;
      verify(() => tabs.add(ActivateTab(id, opening: opening))).called(1);
    }

    Future<void> wheel(WidgetTester tester, double delta) async {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(find.byType(ListView)),
          scrollDelta: Offset(0, delta),
        ),
      );
      await tester.pump();
    }

    for (final (language, scale) in [('pt', 1.5), ('es', 2.0)]) {
      testWidgets(
        'filtering reveals the Enter target in $language at $scale×',
        (tester) async {
          addTearDown(tester.view.reset);
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(620, 340);
          when(() => tabs.state).thenReturn(_manyTabs());
          final locale = Locale(language);
          await open(tester, locale: locale, scale: scale);
          expect(
            find.bySemanticsLabel(lookupAppLocalizations(locale).searchTabs),
            findsOneWidget,
          );
          await wheel(tester, 950);
          expect(row('a0').hitTestable(), findsNothing);

          await tester.enterText(search, 'post');
          await tester.pump();
          expect(row('b0').hitTestable(), findsOneWidget);
          expect(find.text('CAFÉ').hitTestable(), findsOneWidget);
          final viewport = tester.getRect(find.byType(ListView));
          final first = tester.getRect(row('b0'));
          expect(first.top, greaterThanOrEqualTo(viewport.top));
          expect(first.bottom, lessThanOrEqualTo(viewport.bottom));
          await tester.testTextInput.receiveAction(TextInputAction.search);
          await tester.pump();
          expectChoice('b0');
          expect(search, findsNothing);
        },
      );
    }
    testWidgets(
      'caret moves keep position, Enter reveals a hidden first result',
      (tester) async {
        when(() => tabs.state).thenReturn(_manyTabs());
        await open(tester);
        await tester.enterText(search, 'post');
        await tester.pump();
        final scroll = Scrollable.of(tester.element(row('b0'))).position;
        await wheel(tester, 900);
        final offset = scroll.pixels;
        expect(offset, greaterThan(0));
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: 'post',
            selection: TextSelection.collapsed(offset: 1),
          ),
        );
        await tester.pump();
        expect(scroll.pixels, offset);
        expect(row('b0').hitTestable(), findsNothing);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        verifyNever(() => tabs.add(any()));
        expect(row('b0').hitTestable(), findsOneWidget);
        final input = tester.widget<EditableText>(find.byType(EditableText));
        expect(input.focusNode.hasPrimaryFocus, isTrue);
        expect(
          input.controller.selection,
          const TextSelection.collapsed(offset: 1),
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        expectChoice('b0');
        expect(search, findsNothing);
      },
    );
    testWidgets(
      'one press only reveals, repeats and IME confirmation do not open a tab',
      (tester) async {
        when(() => tabs.state).thenReturn(_manyTabs());
        await open(tester);
        await tester.enterText(search, 'post');
        await tester.pump();
        await wheel(tester, 1100);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(row('b0').hitTestable(), findsOneWidget);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        verifyNever(() => tabs.add(any()));
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: 'post',
            selection: TextSelection.collapsed(offset: 4),
            composing: TextRange(start: 0, end: 4),
          ),
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        verifyNever(() => tabs.add(any()));
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: 'post',
            selection: TextSelection.collapsed(offset: 4),
          ),
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
        await tester.pump();
        expectChoice('b0');
      },
    );

    testWidgets('the edge of a row alone does not reveal its title', (
      tester,
    ) async {
      when(() => tabs.state).thenReturn(_manyTabs());
      await open(tester);
      final first = row('a0');
      final title = find.descendant(
        of: first,
        matching: find.text('https://example.invalid/0'),
      );
      final viewport = tester.getRect(find.byType(ListView));
      await wheel(tester, tester.getRect(first).bottom - viewport.top - 1);
      expect(tester.getRect(first).overlaps(viewport), isTrue);
      expect(tester.getRect(title).overlaps(viewport), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      verifyNever(() => tabs.add(any()));
      expect(title.hitTestable(), findsOneWidget);
    });

    testWidgets('a visible first match opens even with its heading clipped', (
      tester,
    ) async {
      when(() => tabs.state).thenReturn(_manyTabs());
      await open(tester);
      await wheel(tester, 12);
      expect(row('a0').hitTestable(), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expectChoice('a0');
    });
    testWidgets(
      'typing and submitting before the next frame uses the fresh query',
      (tester) async {
        when(() => tabs.state).thenReturn(_manyTabs());
        await open(tester);
        await wheel(tester, 900);
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(text: 'post'),
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        expectChoice('b0');
      },
    );

    for (final repaint in [false, true]) {
      testWidgets(
        'a held press cannot follow a reopened ID, repaint=$repaint',
        (tester) async {
          final changes = StreamController<TabsState>.broadcast(sync: true);
          addTearDown(changes.close);
          final before = _manyTabs();
          whenListen(tabs, changes.stream, initialState: before);
          await open(tester);
          final press = await tester.startGesture(tester.getCenter(row('a0')));
          changes.add(before.withPanels(before.panels, 'a', reload: true));
          if (repaint) await tester.pump();
          await press.up();
          await tester.pump();
          verifyNever(() => tabs.add(any()));
          expect(row('a0').hitTestable(), findsOneWidget);
          await tester.tap(row('a0'));
          await tester.pump();
          expectChoice('a0');
        },
      );

      testWidgets(
        'a held press cannot follow a filter change, repaint=$repaint',
        (tester) async {
          when(() => tabs.state).thenReturn(_manyTabs());
          await open(tester);
          final press = await tester.startGesture(tester.getCenter(row('a0')));
          // Web dismisses the text input client on a press outside the field.
          await tester.showKeyboard(search);
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(text: 'post'),
          );
          final field = tester.widget<EditableText>(find.byType(EditableText));
          expect(field.controller.text, 'post');
          if (repaint) await tester.pump();
          await press.up();
          await tester.pump();
          verifyNever(() => tabs.add(any()));
          expect(row('b0').hitTestable(), findsOneWidget);
        },
      );
    }
    testWidgets('Escape cancels a held tab press before the next frame', (
      tester,
    ) async {
      when(() => tabs.state).thenReturn(_manyTabs());
      await open(tester);
      final press = await tester.startGesture(tester.getCenter(row('a0')));
      await tester.showKeyboard(search);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await press.up();
      await tester.pump();
      expect(search, findsNothing);
      verifyNever(() => tabs.add(any()));
    });
    testWidgets('a short menu still accepts a partly visible row at 200%', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(620, 170);
      when(() => tabs.state).thenReturn(_manyTabs());
      await open(tester, locale: const Locale('es'), scale: 2);
      await tester.enterText(search, 'post');
      await tester.pump();
      final viewport = tester.getRect(find.byType(ListView));
      expect(tester.getRect(row('b0')).bottom, greaterThan(viewport.bottom));
      await wheel(tester, 500);
      expect(row('b0').hitTestable(), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      verifyNever(() => tabs.add(any()));
      expect(tester.getRect(row('b0')).overlaps(viewport), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expectChoice('b0');
    });

    testWidgets(
      'a visible row remains clickable after scrolling and equivalent input',
      (tester) async {
        when(() => tabs.state).thenReturn(_manyTabs());
        await open(tester);
        await tester.enterText(search, 'post');
        await tester.pump();
        final height = tester.getSize(row('b0')).height;
        await wheel(tester, height * 25);
        expect(row('b0').hitTestable(), findsNothing);
        await tester.enterText(search, ' POST ');
        await tester.pump();
        expect(row('b25').hitTestable(), findsOneWidget);
        await tester.tap(row('b25'));
        await tester.pump();
        expectChoice('b25');
      },
    );

    testWidgets(
      'a new first result has to be shown before search can open it',
      (tester) async {
        final changes = StreamController<TabsState>.broadcast(sync: true);
        addTearDown(changes.close);
        final before = _manyTabs();
        whenListen(tabs, changes.stream, initialState: before);
        await open(tester);
        expect(row('a0').hitTestable(), findsOneWidget);
        changes.add(before.withPanels([before.panels.last], 'b'));
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        verifyNever(() => tabs.add(any()));
        expect(row('b0').hitTestable(), findsOneWidget);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        expectChoice('b0');
      },
    );
  });

  testWidgets('button opens a dropdown of all open tabs grouped by panel', (
    tester,
  ) async {
    await open(tester);

    expect(find.text('MAIN'), findsOneWidget);
    expect(find.text('WORK'), findsOneWidget);
    expect(find.byKey(const ValueKey('open_tabs_row_t1')), findsOneWidget);
    expect(find.byKey(const ValueKey('open_tabs_row_t2')), findsOneWidget);
    expect(find.byKey(const ValueKey('open_tabs_row_t3')), findsOneWidget);
  });

  testWidgets('an empty workspace is distinct from a search miss', (
    tester,
  ) async {
    when(() => tabs.state).thenReturn(
      const TabsState(
        panels: [
          PanelEntity(id: 'p1', name: 'Main', tabs: [], activeTabId: ''),
        ],
        activePanelId: 'p1',
      ),
    );
    await open(tester);
    expect(find.text('No open tabs').hitTestable(), findsOneWidget);
    expect(find.text('NO MATCHING TABS'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('open_tabs_search_field')),
      'missing',
    );
    await tester.pump();
    expect(find.text('No open tabs').hitTestable(), findsOneWidget);
    verifyNever(() => tabs.add(any()));
  });

  testWidgets('search filters rows by method and drops empty panel groups', (
    tester,
  ) async {
    await open(tester);

    await tester.enterText(
      find.byKey(const ValueKey('open_tabs_search_field')),
      'post',
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('open_tabs_row_t2')), findsOneWidget);
    expect(find.byKey(const ValueKey('open_tabs_row_t1')), findsNothing);
    expect(find.byKey(const ValueKey('open_tabs_row_t3')), findsNothing);
    expect(find.text('MAIN'), findsNothing);
  });

  testWidgets('clicking a row activates the tab by id across panels', (
    tester,
  ) async {
    await open(tester);

    await tester.tap(find.byKey(const ValueKey('open_tabs_row_t3')));
    await tester.pumpAndSettle();

    verify(() => tabs.add(const ActivateTab('t3'))).called(1);
    // Menu closed after activation.
    expect(find.byKey(const ValueKey('open_tabs_search_field')), findsNothing);
  });

  testWidgets('Enter opens the first matching tab and ignores empty results', (
    tester,
  ) async {
    await open(tester);
    final search = find.byKey(const ValueKey('open_tabs_search_field'));
    await tester.enterText(search, 'missing');
    await tester.pump();
    expect(find.text('NO MATCHING TABS').hitTestable(), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(search.hitTestable(), findsOneWidget);
    verifyNever(() => tabs.add(any()));
    await tester.enterText(search, 'orders');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    verify(() => tabs.add(const ActivateTab('t2'))).called(1);
    expect(search, findsNothing);
  });

  testWidgets(
    'resizing the window keeps the typed query and its results reachable',
    (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1260, 800);
      await open(tester);
      final search = find.byKey(const ValueKey('open_tabs_search_field'));
      await tester.enterText(search, 'orders');
      await tester.pump();
      tester.view.physicalSize = const Size(620, 300);
      await tester.pump();
      expect(search.hitTestable(), findsOneWidget);
      expect(find.text('orders'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('open_tabs_row_t2')).hitTestable(),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('open_tabs_row_t1')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('Esc closes the dropdown', (tester) async {
    await open(tester);
    expect(
      find.byKey(const ValueKey('open_tabs_search_field')),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('open_tabs_search_field')), findsNothing);
  });

  testWidgets('dirty tabs show the star, pristine tabs do not', (tester) async {
    await open(tester);

    // t2 is unlinked with a non-default config (URL set) -> dirty per
    // TabDirtyChecker; t3 is unlinked and pristine -> clean.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('open_tabs_row_t2')),
        matching: find.text('*'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('open_tabs_row_t3')),
        matching: find.text('*'),
      ),
      findsNothing,
    );
  });
}
