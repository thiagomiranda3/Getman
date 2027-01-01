import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/theme/themes/glass/glass_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/home/presentation/widgets/request_tab_chip.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_drag_data.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_groups.dart';
import 'package:mocktail/mocktail.dart';

class MockTabsRepository extends Mock implements TabsRepository;

class MockSendRequestUseCase extends Mock implements SendRequestUseCase;

class MockCollectionsRepository extends Mock implements CollectionsRepository;

class _FakeConfig extends Fake implements HttpRequestConfigEntity;

class _FakePanel extends Fake implements PanelEntity;

/// Stub the panel reads so [LoadTabs] surfaces [tab] in the active panel.
void _stubLoad(MockTabsRepository repo, HttpRequestTabEntity tab) {
  when(() => repo.getPanels()).thenAnswer(
    (_) async => [
      PanelEntity(
        id: 'p1',
        name: 'Panel 1',
        tabs: [tab],
        activeTabId: tab.tabId,
      ),
    ],
  );
  when(() => repo.getActivePanelId()).thenAnswer((_) async => 'p1');
}

HttpRequestTabEntity _linkedTab() => const HttpRequestTabEntity(
  tabId: 'tab1',
  config: HttpRequestConfigEntity(id: 'node1', url: 'https://api/users'),
  collectionName: 'GetUsers',
  collectionNodeId: 'node1',
);

HttpRequestTabEntity _emptyTab() => const HttpRequestTabEntity(
  tabId: 'tab2',
  config: HttpRequestConfigEntity(id: 'node2'),
);

void main() {
  late MockTabsRepository tabsRepo;
  late MockSendRequestUseCase sendUseCase;
  late MockCollectionsRepository collectionsRepo;

  setUpAll(() {
    registerFallbackValue(_FakeConfig());
    registerFallbackValue(_FakePanel());
    registerFallbackValue(<CollectionNodeEntity>[]);
    registerFallbackValue(
      const HttpRequestTabEntity(
        tabId: 'fallback',
        config: HttpRequestConfigEntity(id: 'fallback'),
      ),
    );
  });

  setUp(() {
    tabsRepo = MockTabsRepository();
    sendUseCase = MockSendRequestUseCase();
    collectionsRepo = MockCollectionsRepository();
    when(() => tabsRepo.saveTabs(any())).thenAnswer((_) async {});
    when(() => tabsRepo.putTab(any())).thenAnswer((_) async {});
    when(() => tabsRepo.deleteTabs(any())).thenAnswer((_) async {});
    when(() => tabsRepo.saveTabOrder(any())).thenAnswer((_) async {});
    when(() => tabsRepo.putPanel(any())).thenAnswer((_) async {});
    when(() => tabsRepo.putPanels(any())).thenAnswer((_) async {});
    when(() => tabsRepo.deletePanels(any())).thenAnswer((_) async {});
    when(() => tabsRepo.savePanelMeta(any(), any())).thenAnswer((_) async {});
    when(() => collectionsRepo.getCollections())
        .thenAnswer((_) async => const []);
    when(() => collectionsRepo.saveCollections(any())).thenAnswer((_) async {});
  });

  Future<TabsBloc> pumpTab(
    WidgetTester tester,
    HttpRequestTabEntity tab, {
    bool isActive = true,
    bool settle = true,
    VoidCallback? onTap,
    Future<bool> Function()? onClose,
    Widget Function(Widget chip)? frame,
  }) async {
    _stubLoad(tabsRepo, tab);
    final tabsBloc = TabsBloc(
      repository: tabsRepo,
      sendRequestUseCase: sendUseCase,
    )..add(const LoadTabs());
    await tabsBloc.stream.firstWhere((s) => !s.isLoading && s.tabs.isNotEmpty);

    final collectionsBloc = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(collectionsRepo),
      saveCollectionsUseCase: SaveCollectionsUseCase(collectionsRepo),
      saveDebounce: const Duration(milliseconds: 5),
    )..add(const ReplaceCollections([]));
    await collectionsBloc.stream.first;

    addTearDown(tabsBloc.close);
    addTearDown(collectionsBloc.close);

    final chip = RequestTabChip(
      tabId: tab.tabId,
      index: 0,
      isActive: isActive,
      onTap: onTap ?? () {},
      onClose: onClose ?? () async => true,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: tabsBloc),
              BlocProvider.value(value: collectionsBloc),
            ],
            child: RepositoryProvider<TabDirtyChecker>.value(
              value: const TabDirtyChecker(),
              // Centered so the screen's top-left corner (Offset.zero) is
              // OUTSIDE the tab — lets the pointer move on/off it to fire
              // MouseRegion onEnter/onExit.
              child: frame?.call(chip) ?? Center(child: chip),
            ),
          ),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
    return tabsBloc;
  }

  testWidgets('restored tab occupies its width on the first frame', (
    tester,
  ) async {
    await pumpTab(tester, _emptyTab(), settle: false);
    final chip = find.byType(RequestTabChip);
    final width = tester.getSize(chip).width;
    expect(width, greaterThan(0));
    expect(find.text('NEW REQUEST').hitTestable(), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.getSize(chip).width, width);
  });

  // The screen's top-left corner, outside the centered tab — moving on/off it
  // fires MouseRegion onEnter/onExit.
  const outside = Offset.zero;

  Future<TestGesture> hoverTab(WidgetTester tester) async {
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: outside);
    addTearDown(gesture.removePointer);
    await tester.pump();
    // The tab content is aligned to the top-left of its (tall) layout box, over
    // the title — not the geometric center. Aim just inside the top-left.
    final rect = tester.getRect(find.byType(RequestTabChip));
    await gesture.moveTo(rect.topLeft + const Offset(12, 12));
    await tester.pumpAndSettle();
    return gesture;
  }

  testWidgets(
    'repeated body edits only rebuild the chip when dirtiness changes',
    (tester) async {
      final tab = _emptyTab();
      final bloc = await pumpTab(tester, tab);
      final title = find.text('NEW REQUEST');
      final clean = tester.widget<Text>(title);
      Future<void> edit(String value) async {
        bloc.add(
          UpdateTab(tab.copyWith(config: tab.config.copyWith(body: value))),
        );
        await tester.pump();
        await tester.pump();
      }

      await edit('one');
      final dirty = tester.widget<Text>(title);
      expect(dirty, isNot(same(clean)));
      expect(find.text('*'), findsOneWidget);
      await edit('two');
      expect(tester.widget<Text>(title), same(dirty));
      await edit('');
      expect(find.text('*'), findsNothing);
      await tester.pump(const Duration(seconds: 11));
    },
  );
  testWidgets('context menu key targets the focused inactive tab', (
    tester,
  ) async {
    var activated = false;
    final tabs = await pumpTab(
      tester,
      _linkedTab(),
      isActive: false,
      onTap: () => activated = true,
    );
    tabs.add(const AddTab());
    await tester.pump();
    final other = tabs.state.activeTab!.tabId;
    expect(other, isNot('tab1'));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('Pin tab'), findsOneWidget);
    await tester.tap(find.text('Pin tab'));
    await tester.pumpAndSettle();
    expect(tabs.state.tabs.byId('tab1')!.isPinned, isTrue);
    expect(tabs.state.activeTab!.tabId, other);
    expect(activated, isFalse);
  });

  testWidgets('reduced motion closes immediately without a hover tween', (
    tester,
  ) async {
    final platform = tester.binding.platformDispatcher;
    addTearDown(platform.clearAccessibilityFeaturesTestValue);
    platform.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    final tabs = await pumpTab(tester, _linkedTab());
    final animated = find.ancestor(
      of: find.text('GetUsers'),
      matching: find.byType(AnimatedContainer),
    );
    expect(
      tester.widget<AnimatedContainer>(animated.first).duration,
      Duration.zero,
    );
    await tester.tap(find.byKey(const ValueKey('tab_close_tab1')));
    await tester.pump();
    expect(tabs.state.tabs, isEmpty);
  });

  testWidgets('a confirmed close survives its chip scrolling offscreen', (
    tester,
  ) async {
    final tabs = await pumpTab(tester, _linkedTab());
    await tester.tap(find.byKey(const ValueKey('tab_close_tab1')));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tabs.state.tabs, isEmpty);
    expect(tabs.canReopenClosedTab, isTrue);
  });

  for (final repaint in [false, true]) {
    for (final close in [false, true]) {
      testWidgets('held chip press expires on reload, close=$close, '
          'repaint=$repaint', (tester) async {
        var actions = 0;
        final tabs = await pumpTab(
          tester,
          _linkedTab(),
          onTap: () => actions++,
          onClose: () async {
            actions++;
            return false;
          },
        );
        final target = close
            ? find.byKey(const ValueKey('tab_close_tab1'))
            : find.text('GetUsers');
        final press = await tester.startGesture(tester.getCenter(target));
        final opening = tabs.state.openings['tab1'];
        tabs.add(const LoadTabs());
        await tabs.stream.firstWhere((s) => !s.isLoading);
        expect(tabs.state.openings['tab1'], isNot(same(opening)));
        if (repaint) await tester.pump();
        await press.up();
        await tester.pumpAndSettle();
        expect(actions, 0);
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(actions, 1);
      });
    }

    for (final pinned in [true, false]) {
      testWidgets('held chip action cannot become another button, '
          'pinned=$pinned, repaint=$repaint', (tester) async {
        final tabs = await pumpTab(
          tester,
          _linkedTab().copyWith(isPinned: pinned),
          onTap: () => fail('a retired button must not activate the chip'),
        );
        final target = find.byKey(const ValueKey('tab_close_tab1'));
        final press = await tester.startGesture(tester.getCenter(target));
        tabs.add(const ToggleTabPin('tab1'));
        await tabs.stream.first;
        if (repaint) await tester.pump();
        await press.up();
        await tester.pumpAndSettle();
        expect(tabs.state.activeTab?.isPinned, !pinned);
        expect(tabs.canReopenClosedTab, isFalse);
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(tabs.state.activeTab?.isPinned, pinned ? isNull : isFalse);
      });
    }
  }

  testWidgets('panel drop data captures the opening before the drag', (
    tester,
  ) async {
    final tabs = await pumpTab(tester, _linkedTab());
    TabDragData payload() => tester
        .widget<LongPressDraggable<TabDragData>>(
          find.byType(LongPressDraggable<TabDragData>),
        )
        .data!;
    final original = payload();
    expect(original.origin, tabs.state.actionOrigin(tabs.state.activeTab!));
    tabs.add(const LoadTabs());
    await tester.pumpAndSettle();
    expect(payload().origin, isNot(original.origin));
  });

  testWidgets('held chip press survives an incoming response', (tester) async {
    var actions = 0;
    final tab = _linkedTab();
    final tabs = await pumpTab(tester, tab, onTap: () => actions++);
    final press = await tester.startGesture(
      tester.getCenter(find.text('GetUsers')),
    );
    const reply = HttpResponseEntity(
      statusCode: 200,
      body: 'ok',
      headers: {},
      durationMs: 3,
    );
    tabs.add(UpdateTab(tab.copyWith(response: reply)));
    await tester.pump();
    expect(tabs.state.activeTab!.response, reply);
    await press.up();
    await tester.pumpAndSettle();
    expect(actions, 1);
  });

  for (final reload in [false, true]) {
    testWidgets('close belongs to its opening and edit, reload=$reload', (
      tester,
    ) async {
      final tab = _linkedTab();
      final tabs = await pumpTab(tester, tab);
      final before = tabs.openRevision(tabs.state.activeTab!);
      final close = find.byKey(const ValueKey('tab_close_tab1'));
      await tester.tap(close);
      await tester.pump();
      if (reload) {
        tabs.add(const LoadTabs());
      } else {
        tabs
          ..add(EditTabText(tab.tabId, TabTextField.body, 'another draft'))
          ..add(EditTabText(tab.tabId, TabTextField.body, tab.config.body));
      }
      await tester.pump();
      expect(tabs.state.activeTab!.config, tab.config);
      final latest = tabs.openRevision(tabs.state.activeTab!);
      expect(latest, isNot(before));
      await tester.pumpAndSettle();
      expect(tabs.state.activeTab, isNotNull);
      expect(tabs.openRevision(tabs.state.activeTab!), latest);
      expect(close.hitTestable(), findsOneWidget);
      expect(tabs.canReopenClosedTab, isFalse);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(tabs.state.activeTab, isNull);
      expect(tabs.canReopenClosedTab, isTrue);
    });
  }

  testWidgets('editing while a tab closes keeps the new changes open', (
    tester,
  ) async {
    final tab = _emptyTab();
    final tabs = await pumpTab(tester, tab);
    await tester.tap(find.byKey(const ValueKey('tab_close_tab2')));
    await tester.pump();
    tabs.add(UpdateTab(tab.copyWith(config: tab.config.copyWith(body: 'new'))));
    await tester.pumpAndSettle();
    expect(tabs.state.activeTab?.config.body, 'new');
    expect(
      find.byKey(const ValueKey('tab_close_tab2')).hitTestable(),
      findsOneWidget,
    );
    expect(tabs.canReopenClosedTab, isFalse);
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('Escape and wheel dismiss a hover card without selecting', (
    tester,
  ) async {
    var taps = 0;
    await pumpTab(tester, _linkedTab(), onTap: () => taps++);
    final tooltip = find.byKey(const ValueKey('tab_tooltip_tab1'));
    final mouse = await hoverTab(tester);
    await tester.pump(const Duration(milliseconds: 550));
    expect(tooltip, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(tooltip, findsNothing);
    await mouse.moveTo(outside);
    await tester.pump();
    final title = tester.getCenter(find.text('GetUsers'));
    await mouse.moveTo(title);
    await tester.pump(const Duration(milliseconds: 550));
    expect(tooltip, findsOneWidget);
    await tester.sendEventToBinding(
      PointerScrollEvent(position: title, scrollDelta: const Offset(10, 0)),
    );
    await tester.pump();
    expect(tooltip, findsNothing);
    await mouse.moveTo(outside);
    await tester.pump();
    await mouse.moveTo(title);
    await tester.pump(const Duration(milliseconds: 550));
    expect(tooltip, findsOneWidget);
    final trackpad = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    await trackpad.panZoomStart(title);
    await tester.pump();
    expect(tooltip, findsNothing);
    await trackpad.panZoomEnd();
    expect(taps, 0);
  });

  _hoverCardTests(pumpTab, hoverTab);

  testWidgets('a menu on the right half opens back toward the pointer', (
    tester,
  ) async {
    await pumpTab(tester, _linkedTab());
    final point = tester.getCenter(
      find.byKey(const ValueKey('tab_close_tab1')),
    );
    await tester.tapAt(point, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    final item = find.ancestor(
      of: find.text('CLOSE OTHERS'),
      matching: find.byType(PopupMenuItem<VoidCallback>),
    );
    expect(tester.getRect(item).right, closeTo(point.dx, 1));
  });

  testWidgets('a held or canceled secondary press never opens a tab menu', (
    tester,
  ) async {
    await pumpTab(tester, _linkedTab());
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('GetUsers')),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(find.text('CLOSE OTHERS'), findsNothing);
  });

  testWidgets(
    'keyboard traversal activates the tab body before its close action',
    (tester) async {
      var selected = 0;
      var closed = 0;
      await pumpTab(
        tester,
        _linkedTab(),
        onTap: () => selected++,
        onClose: () async {
          closed++;
          return false;
        },
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(selected, 1);
      expect(closed, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(selected, 1);
      expect(closed, 1);
    },
  );

  testWidgets('shows name + URL in a tooltip after the hover delay', (
    tester,
  ) async {
    await pumpTab(tester, _linkedTab());
    final tooltip = find.byKey(const ValueKey('tab_tooltip_tab1'));

    await hoverTab(tester);
    // Before the delay elapses, nothing is shown.
    await tester.pump(const Duration(milliseconds: 200));
    expect(tooltip, findsNothing);

    // After the delay, the tooltip appears with both lines.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(tooltip, findsOneWidget);
    expect(
      find.descendant(of: tooltip, matching: find.text('GetUsers')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tooltip, matching: find.text('https://api/users')),
      findsOneWidget,
    );
  });

  testWidgets(
    'switching between a flat and a rounded theme does not crash the tab '
    'chrome (no borderRadius-on-non-uniform-border lerp)',
    (tester) async {
      final tab = _linkedTab();
      _stubLoad(tabsRepo, tab);
      final tabsBloc = TabsBloc(
        repository: tabsRepo,
        sendRequestUseCase: sendUseCase,
      )..add(const LoadTabs());
      await tabsBloc.stream.firstWhere(
        (s) => !s.isLoading && s.tabs.isNotEmpty,
      );
      final collectionsBloc = CollectionsBloc(
        getCollectionsUseCase: GetCollectionsUseCase(collectionsRepo),
        saveCollectionsUseCase: SaveCollectionsUseCase(collectionsRepo),
        saveDebounce: const Duration(milliseconds: 5),
      )..add(const ReplaceCollections([]));
      await collectionsBloc.stream.first;
      addTearDown(tabsBloc.close);
      addTearDown(collectionsBloc.close);

      Widget appWith(ThemeData theme) => MaterialApp(
        theme: theme,
        // Snap the theme so the tabShape flips immediately; this isolates the
        // AnimatedContainer's own decoration tween (the crash source) from
        // MaterialApp's implicit AnimatedTheme transition.
        themeAnimationDuration: Duration.zero,
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: tabsBloc),
              BlocProvider.value(value: collectionsBloc),
            ],
            child: RepositoryProvider<TabDirtyChecker>.value(
              value: const TabDirtyChecker(),
              child: Center(
                child: RequestTabChip(
                  tabId: tab.tabId,
                  index: 0,
                  isActive: true,
                  onTap: () {},
                  onClose: () async => true,
                ),
              ),
            ),
          ),
        ),
      );

      // Brutalist: an asymmetric (non-uniform) tab border and no radius.
      await tester.pumpWidget(appWith(brutalistTheme(Brightness.light)));
      await tester.pumpAndSettle();

      // Glass: a uniform border WITH a top radius. The AnimatedContainer must
      // not tween between the two shape families — a mid-tween frame would
      // carry a non-uniform border AND a borderRadius, which Border.paint
      // rejects ("A borderRadius can only be given on borders with uniform
      // colors").
      await tester.pumpWidget(appWith(glassTheme(Brightness.light)));
      await tester.pump(const Duration(milliseconds: 100)); // mid-tween frame

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('omits the URL line when the tab has no URL', (tester) async {
    await pumpTab(tester, _emptyTab());
    final tooltip = find.byKey(const ValueKey('tab_tooltip_tab2'));

    await hoverTab(tester);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();

    expect(tooltip, findsOneWidget);
    expect(
      find.descendant(of: tooltip, matching: find.text('NEW REQUEST')),
      findsOneWidget,
    );
    // Only the name line — no muted URL row.
    expect(
      find.descendant(of: tooltip, matching: find.byType(Text)),
      findsOneWidget,
    );
  });

  testWidgets('does not show the tooltip if the pointer leaves before delay', (
    tester,
  ) async {
    await pumpTab(tester, _linkedTab());
    final tooltip = find.byKey(const ValueKey('tab_tooltip_tab1'));

    final gesture = await hoverTab(tester);
    await tester.pump(const Duration(milliseconds: 200)); // < 500ms delay
    await gesture.moveTo(outside); // leave the tab
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(tooltip, findsNothing);
  });

  testWidgets(
    'a URL edit while the tooltip is visible refreshes it to the live URL',
    (tester) async {
      final tabsBloc = await pumpTab(tester, _linkedTab());
      final tooltip = find.byKey(const ValueKey('tab_tooltip_tab1'));

      await hoverTab(tester);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(tooltip, findsOneWidget);
      expect(
        find.descendant(of: tooltip, matching: find.text('https://api/users')),
        findsOneWidget,
      );

      // Edit the URL while the pointer rests on the chip. The overlay entry
      // captured a pre-edit snapshot; the card must read the LIVE tab.
      tabsBloc.add(
        UpdateTab(
          _linkedTab().copyWith(
            config: const HttpRequestConfigEntity(
              id: 'node1',
              url: 'https://api/users/v2',
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(
        find.descendant(
          of: tooltip,
          matching: find.text('https://api/users/v2'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tooltip, matching: find.text('https://api/users')),
        findsNothing,
      );

      // UpdateTab schedules TabsBloc's 10s save debounce; flush it so no
      // Timer is left pending when the test ends.
      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'a URL edit during the 500ms hover delay shows the post-edit URL',
    (tester) async {
      final tabsBloc = await pumpTab(tester, _linkedTab());
      final tooltip = find.byKey(const ValueKey('tab_tooltip_tab1'));

      await hoverTab(tester);
      // Edit before the delay elapses — the pending Timer captured the
      // pre-edit snapshot at onEnter time.
      await tester.pump(const Duration(milliseconds: 200));
      tabsBloc.add(
        UpdateTab(
          _linkedTab().copyWith(
            config: const HttpRequestConfigEntity(
              id: 'node1',
              url: 'https://api/users/v2',
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(tooltip, findsOneWidget);
      expect(
        find.descendant(
          of: tooltip,
          matching: find.text('https://api/users/v2'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tooltip, matching: find.text('https://api/users')),
        findsNothing,
      );

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets('context menu shows MOVE TO PANEL when multiple panels exist', (
    tester,
  ) async {
    final tab1 = _linkedTab();
    final tab2 = _emptyTab();
    // Set up two panels so the MOVE TO PANEL item appears.
    when(() => tabsRepo.getPanels()).thenAnswer(
      (_) async => [
        PanelEntity(
          id: 'p1',
          name: 'Panel 1',
          tabs: [tab1],
          activeTabId: tab1.tabId,
        ),
        PanelEntity(
          id: 'p2',
          name: 'Panel 2',
          tabs: [tab2],
          activeTabId: tab2.tabId,
        ),
      ],
    );
    when(() => tabsRepo.getActivePanelId()).thenAnswer((_) async => 'p1');

    final tabsBloc = TabsBloc(
      repository: tabsRepo,
      sendRequestUseCase: sendUseCase,
    )..add(const LoadTabs());
    await tabsBloc.stream.firstWhere((s) => !s.isLoading && s.tabs.isNotEmpty);

    final collectionsBloc = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(collectionsRepo),
      saveCollectionsUseCase: SaveCollectionsUseCase(collectionsRepo),
      saveDebounce: const Duration(milliseconds: 5),
    )..add(const ReplaceCollections([]));
    await collectionsBloc.stream.first;

    addTearDown(tabsBloc.close);
    addTearDown(collectionsBloc.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: tabsBloc),
              BlocProvider.value(value: collectionsBloc),
            ],
            child: RepositoryProvider<TabDirtyChecker>.value(
              value: const TabDirtyChecker(),
              child: Center(
                child: RequestTabChip(
                  tabId: tab1.tabId,
                  index: 0,
                  isActive: true,
                  onTap: () {},
                  onClose: () async => true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The tab title text is inside the GestureDetector — tap there with the
    // secondary mouse button to trigger onSecondaryTapDown → context menu.
    final titlePos = tester.getCenter(find.text('GetUsers'));
    await tester.tapAt(titlePos, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('tab_context_move_to_panel')),
      findsOneWidget,
    );
  });

  testWidgets(
    'MOVE TO PANEL submenu dispatches MoveTabToPanel on target panel tap',
    (tester) async {
      final tab1 = _linkedTab();
      final tab2 = _emptyTab();
      when(() => tabsRepo.getPanels()).thenAnswer(
        (_) async => [
          PanelEntity(
            id: 'p1',
            name: 'Panel 1',
            tabs: [tab1],
            activeTabId: tab1.tabId,
          ),
          PanelEntity(
            id: 'p2',
            name: 'Panel 2',
            tabs: [tab2],
            activeTabId: tab2.tabId,
          ),
        ],
      );
      when(() => tabsRepo.getActivePanelId()).thenAnswer((_) async => 'p1');

      final tabsBloc = TabsBloc(
        repository: tabsRepo,
        sendRequestUseCase: sendUseCase,
      )..add(const LoadTabs());
      await tabsBloc.stream.firstWhere(
        (s) => !s.isLoading && s.tabs.isNotEmpty,
      );

      final collectionsBloc = CollectionsBloc(
        getCollectionsUseCase: GetCollectionsUseCase(collectionsRepo),
        saveCollectionsUseCase: SaveCollectionsUseCase(collectionsRepo),
        saveDebounce: const Duration(milliseconds: 5),
      )..add(const ReplaceCollections([]));
      await collectionsBloc.stream.first;

      addTearDown(tabsBloc.close);
      addTearDown(collectionsBloc.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: Scaffold(
            body: MultiBlocProvider(
              providers: [
                BlocProvider.value(value: tabsBloc),
                BlocProvider.value(value: collectionsBloc),
              ],
              child: RepositoryProvider<TabDirtyChecker>.value(
                value: const TabDirtyChecker(),
                child: Center(
                  child: RequestTabChip(
                    tabId: tab1.tabId,
                    index: 0,
                    isActive: true,
                    onTap: () {},
                    onClose: () async => true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap the tab title with the secondary button to open the context menu.
      final titlePos2 = tester.getCenter(find.text('GetUsers'));
      await tester.tapAt(titlePos2, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();

      // Tap MOVE TO PANEL — this triggers the post-frame callback that opens
      // the submenu.
      await tester.tap(find.byKey(const ValueKey('tab_context_move_to_panel')));
      // Let the post-frame callback fire and the submenu build.
      await tester.pumpAndSettle();

      // The submenu should show Panel 2 (not Panel 1, which owns this tab).
      expect(
        find.byKey(const ValueKey('tab_move_to_panel_p2')),
        findsOneWidget,
      );
      // Panel 1 should NOT appear (it's the owner).
      expect(find.byKey(const ValueKey('tab_move_to_panel_p1')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('tab_move_to_panel_p2')));
      await tester.pumpAndSettle();

      verify(() => tabsRepo.putPanels(any())).called(1);
      // The bloc should have received MoveTabToPanel for tab1 → p2.
      expect(
        tabsBloc.state.panels
            .firstWhere((p) => p.id == 'p2')
            .tabs
            .any((t) => t.tabId == tab1.tabId),
        isTrue,
      );
    },
  );

  // Context-menu entry/action coverage (the Wave-3 REOPEN CLOSED TAB /
  // CLOSE SAVED TABS / REVERT CHANGES entries + the DUPLICATE / COPY URL /
  // MOVE TO PANEL actions) lives in request_tab_chip_context_menu_test.dart;
  // the D6 bulk-close confirmation flows (CLOSE OTHERS + the directional
  // closes) live in request_tab_chip_bulk_close_test.dart (main() here is
  // at the function_lines_of_code metric gate).

  group('chip interactions', () {
    testWidgets('tapping the chip fires onTap', (tester) async {
      var tapped = false;
      await pumpTab(tester, _linkedTab(), onTap: () => tapped = true);

      await tester.tap(find.text('GetUsers'));
      await tester.pump();

      expect(tapped, isTrue);
    });

    testWidgets('close button animates the chip out and dispatches RemoveTab', (
      tester,
    ) async {
      final tabsBloc = await pumpTab(tester, _linkedTab());

      await tester.tap(find.byKey(const ValueKey('tab_close_tab1')));
      // Confirm callback + the 300ms reverse size animation.
      await tester.pumpAndSettle();

      expect(tabsBloc.state.tabs, isEmpty);
    });

    testWidgets('close is a no-op when onClose declines', (tester) async {
      final tabsBloc = await pumpTab(
        tester,
        _linkedTab(),
        onClose: () async => false,
      );

      await tester.tap(find.byKey(const ValueKey('tab_close_tab1')));
      await tester.pumpAndSettle();

      expect(tabsBloc.state.tabs, hasLength(1));
    });

    testWidgets('inactive dirty chip renders the dirty star', (tester) async {
      // _linkedTab() links to node1 with no saved collections → dirty.
      await pumpTab(tester, _linkedTab(), isActive: false);

      expect(find.text('*'), findsOneWidget);
    });

    testWidgets(
      'long-press drag shows the drag-feedback chip and the dimmed ghost',
      (tester) async {
        await pumpTab(tester, _linkedTab());

        final center = tester.getCenter(find.text('GetUsers'));
        final gesture = await tester.startGesture(center);
        await tester.pump(kLongPressTimeout + kPressTimeout);
        await gesture.moveBy(const Offset(60, 60));
        await tester.pump();

        // The title now paints twice: once in the childWhenDragging ghost,
        // once in the floating _TabDragFeedback chip.
        expect(find.text('GetUsers'), findsNWidgets(2));
        expect(
          tester
              .widgetList<Opacity>(find.byType(Opacity))
              .any((w) => w.opacity == 0.4),
          isTrue,
          reason: 'the ghost dims the in-strip chip while dragging',
        );

        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.text('GetUsers'), findsOneWidget);
      },
    );
  });
}

void _hoverCardTests(
  Future<TabsBloc> Function(
    WidgetTester tester,
    HttpRequestTabEntity tab, {
    VoidCallback? onTap,
    Widget Function(Widget chip)? frame,
  })
  pumpTab,
  Future<TestGesture> Function(WidgetTester tester) hoverTab,
) {
  final card = find.byKey(const ValueKey('tab_tooltip_tab1'));
  const dwell = Duration(milliseconds: 550);

  for (final open in [false, true]) {
    for (final menu in [false, true]) {
      testWidgets(
        'a new ${menu ? 'menu' : 'dialog'} owns its first frame and Escape, '
        'card open=$open',
        (tester) async {
          await pumpTab(
            tester,
            _linkedTab(),
            frame: (chip) => CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.f2): () {
                  final source = tester.element(find.byType(RequestTabChip));
                  if (menu) {
                    unawaited(
                      showMenu<void>(
                        context: source,
                        position: RelativeRect.fill,
                        items: const [PopupMenuItem<void>(child: Text('Menu'))],
                      ),
                    );
                  } else {
                    unawaited(
                      showDialog<void>(
                        context: source,
                        builder: (_) => const Dialog(child: Text('Dialog')),
                      ),
                    );
                  }
                },
              },
              child: Focus(autofocus: true, child: Center(child: chip)),
            ),
          );
          final mouse = await hoverTab(tester);
          if (open) await tester.pump(dwell);
          expect(card, open ? findsOneWidget : findsNothing);
          await tester.sendKeyEvent(LogicalKeyboardKey.f2);
          // Let the timer expire before the new barrier gets a mouse exit.
          await tester.pump(dwell);
          final overlay = find.text(menu ? 'Menu' : 'Dialog');
          expect(overlay, findsOneWidget);
          expect(card, findsNothing);
          await tester.pumpAndSettle();
          expect(overlay.hitTestable(), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(overlay, findsNothing);
          await tester.pump(dwell);
          expect(card, findsNothing);
          await mouse.moveTo(Offset.zero);
          await tester.pump();
          await mouse.moveTo(tester.getCenter(find.text('GetUsers')));
          await tester.pump(dwell);
          expect(card, findsOneWidget);
        },
      );
    }
    testWidgets('Ctrl+Tab owns its first frame and Escape, card open=$open', (
      tester,
    ) async {
      // The quick switcher uses a focus scope and a plain overlay entry,
      // so the main route stays current even on the first preview frame.
      final quick = QuickSwitcher();
      addTearDown(quick.dispose);
      final tabs = await pumpTab(
        tester,
        _linkedTab(),
        frame: (chip) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.tab, control: true): () =>
                quick.step(tester.element(find.byType(RequestTabChip)), 1),
          },
          child: Focus(autofocus: true, child: Center(child: chip)),
        ),
      );
      tabs.add(const AddTab());
      final state = await tabs.stream.firstWhere((s) => s.tabs.length == 2);
      await tester.pump();
      await hoverTab(tester);
      if (open) await tester.pump(dwell);
      expect(card, open ? findsOneWidget : findsNothing);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      try {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump(dwell);
        final preview = find.textContaining('Quick switcher');
        expect(preview, findsOneWidget);
        expect(card, findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(preview, findsNothing);
      } finally {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }
      await tester.pump(dwell);
      expect(card, findsNothing);
      expect(tabs.state.activeTab!.tabId, state.activeTab!.tabId);
    });

    testWidgets(
      'only the source view losing focus clears the hover, card open=$open',
      (tester) async {
        void focus(int id, ui.ViewFocusState state) {
          tester.binding.handleViewFocusChanged(
            ui.ViewFocusEvent(
              viewId: id,
              state: state,
              direction: ui.ViewFocusDirection.undefined,
            ),
          );
        }

        await pumpTab(tester, _linkedTab());
        await hoverTab(tester);
        final id = tester.view.viewId;
        if (open) await tester.pump(dwell);
        focus(id + 1, ui.ViewFocusState.unfocused);
        await tester.pump();
        expect(card, open ? findsOneWidget : findsNothing);
        focus(id, ui.ViewFocusState.unfocused);
        await tester.pump();
        expect(card, findsNothing);
        focus(id, ui.ViewFocusState.focused);
        await tester.pump(dwell);
        expect(card, findsNothing);
      },
    );

    testWidgets('switching applications retires the hover, card open=$open', (
      tester,
    ) async {
      await pumpTab(tester, _linkedTab());
      await hoverTab(tester);
      if (open) await tester.pump(dwell);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(card, findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(dwell);
      expect(card, findsNothing);
    });

    testWidgets(
      'a small resize ends the hover without an exit, card open=$open',
      (tester) async {
        await pumpTab(tester, _linkedTab());
        final mouse = await hoverTab(tester);
        if (open) await tester.pump(dwell);
        addTearDown(tester.view.resetPhysicalSize);
        final size = tester.view.physicalSize;
        tester.view.physicalSize = Size(size.width - 4, size.height - 4);
        await tester.pump();
        expect(card, findsNothing);
        await tester.pump(dwell);
        expect(card, findsNothing);
        await mouse.moveTo(tester.getCenter(find.text('GetUsers')));
        await tester.pump();
        expect(card, findsNothing);
        await tester.pump(dwell);
        expect(card, findsOneWidget);
      },
    );
  }

  testWidgets('keyboard traversal dismisses the hover and still selects', (
    tester,
  ) async {
    var selected = 0;
    await pumpTab(tester, _linkedTab(), onTap: () => selected++);
    await hoverTab(tester);
    await tester.pump(dwell);
    expect(card, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(card, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(selected, 1);
  });

  testWidgets(
    'the card follows the chip when the strip moves under the mouse',
    (tester) async {
      final offset = ValueNotifier<double>(0);
      addTearDown(offset.dispose);
      await pumpTab(
        tester,
        _linkedTab(),
        frame: (chip) => ValueListenableBuilder(
          valueListenable: offset,
          builder: (_, x, child) => Center(
            child: Padding(
              padding: EdgeInsets.only(left: x),
              child: child,
            ),
          ),
          child: chip,
        ),
      );
      await hoverTab(tester);
      await tester.pump(dwell);
      final alignment =
          tester.getTopLeft(card) -
          tester.getTopLeft(find.byType(RequestTabChip));
      offset.value = 12;
      await tester.pump();
      expect(
        tester.getTopLeft(card) -
            tester.getTopLeft(find.byType(RequestTabChip)),
        alignment,
      );
    },
  );

  testWidgets('the card fits above a bottom-right chip with large text', (
    tester,
  ) async {
    final tab = _linkedTab();
    await pumpTab(
      tester,
      tab.copyWith(
        config: tab.config.copyWith(
          url: 'https://example.invalid/${'path/' * 10}',
        ),
      ),
      frame: (chip) => MediaQuery.withClampedTextScaling(
        minScaleFactor: 2,
        maxScaleFactor: 2,
        child: Align(
          alignment: Alignment.bottomRight,
          child: SizedBox(height: 60, child: chip),
        ),
      ),
    );
    await hoverTab(tester);
    await tester.pump(dwell);
    final area = tester.getRect(find.byType(Scaffold));
    final rect = tester.getRect(card);
    expect(area.contains(rect.topLeft), isTrue);
    expect(area.contains(rect.bottomRight), isTrue);
    expect(
      rect.bottom,
      lessThan(tester.getTopLeft(find.byType(RequestTabChip)).dy),
    );
    expect(MediaQuery.textScalerOf(tester.element(card)).scale(10), 20);
    expect(card.hitTestable(), findsNothing);
  });

  testWidgets('a missing then reopened tab needs a new hover', (tester) async {
    final tabs = await pumpTab(tester, _linkedTab());
    await hoverTab(tester);
    await tester.pump(dwell);
    expect(card, findsOneWidget);
    // Close and reopen before the next paint, reusing the same ID.
    tabs.add(const RemoveTab('tab1'));
    await tabs.stream.firstWhere((s) => s.tabs.isEmpty);
    tabs.add(const ReopenClosedTab());
    await tabs.stream.firstWhere((s) => s.tabs.isNotEmpty);
    await tester.pump();
    expect(find.byKey(const ValueKey('tab_close_tab1')), findsOneWidget);
    expect(card, findsNothing);
    await tester.pump(dwell);
    expect(card, findsNothing);
  });

  testWidgets('the complete name stays accessible without room for a card', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(300, 112);
    const name = 'A long request name that is truncated in the tab';
    final tab = _linkedTab().copyWith(collectionName: name);
    await pumpTab(
      tester,
      tab,
      frame: (chip) => MediaQuery.withClampedTextScaling(
        minScaleFactor: 2,
        maxScaleFactor: 2,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(height: 60, child: chip),
        ),
      ),
    );
    await hoverTab(tester);
    await tester.pump(dwell);
    final title = find.textContaining('A long').hitTestable();
    expect(tester.getSemantics(title).label, contains(name));
    expect(card, findsNothing);
    expect(
      find.byKey(const ValueKey('tab_close_tab1')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('moving offstage and back never restarts a pending hover', (
    tester,
  ) async {
    final hidden = ValueNotifier(false);
    addTearDown(hidden.dispose);
    await pumpTab(
      tester,
      _linkedTab(),
      frame: (chip) => ValueListenableBuilder(
        valueListenable: hidden,
        builder: (_, off, child) => TickerMode(
          enabled: !off,
          child: Offstage(
            offstage: off,
            child: Center(child: child),
          ),
        ),
        child: chip,
      ),
    );
    await hoverTab(tester);
    hidden.value = true;
    await tester.pump();
    await tester.pump(dwell);
    expect(card, findsNothing);
    hidden.value = false;
    await tester.pump();
    expect(card, findsNothing);
    await tester.pump(dwell);
    expect(card, findsNothing);
  });

  testWidgets('Escape suppresses a pending hover until the user reenters', (
    tester,
  ) async {
    await pumpTab(tester, _linkedTab());
    final mouse = await hoverTab(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.text('GetUsers')));
    await tester.pump(dwell);
    expect(card, findsNothing);
  });
}
