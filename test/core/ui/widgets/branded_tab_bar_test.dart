import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/theme/themes/classic/classic_theme.dart';
import 'package:getman/core/theme/themes/glass/glass_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/branded_tab_bar.dart';
import 'package:getman/l10n/l10n.dart';

void main() {
  group('section reach', _sectionReachTests);
  Future<void> pump(WidgetTester tester, Widget child) {
    return tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(body: child),
      ),
    );
  }

  testWidgets('renders all labels inside a DefaultTabController', (
    tester,
  ) async {
    await pump(
      tester,
      const DefaultTabController(
        length: 3,
        child: BrandedTabBar(labels: ['PARAMS', 'HEADERS', 'BODY']),
      ),
    );

    expect(find.text('PARAMS'), findsOneWidget);
    expect(find.text('HEADERS'), findsOneWidget);
    expect(find.text('BODY'), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'Classic keeps the first section flush and marks it in ink ($brightness)',
      (tester) async {
        final theme = classicTheme(brightness);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const Scaffold(
              body: DefaultTabController(
                length: 2,
                child: BrandedTabBar(
                  labels: ['PARAMS', 'BODY'],
                  isScrollable: true,
                ),
              ),
            ),
          ),
        );
        final bar = tester.widget<TabBar>(find.byType(TabBar));
        expect(bar.tabAlignment, TabAlignment.start);
        expect(bar.labelColor, theme.colorScheme.primary);
        final box = bar.indicator! as BoxDecoration;
        expect(box.color!.a, 0);
        expect((box.border! as Border).bottom.color, bar.labelColor);
        expect(find.text('PARAMS').hitTestable(), findsOneWidget);
      },
    );
  }

  testWidgets('fits localized labels before resorting to horizontal scroll', (
    tester,
  ) async {
    const labels = [
      'PARÂMETROS',
      'AUTENTICAÇÃO',
      'CABEÇALHOS',
      'CORPO',
      'SCRIPTS',
    ];
    Future<void> resize(double width) => pump(
      tester,
      SizedBox(
        width: width,
        child: DefaultTabController(
          length: labels.length,
          child: const BrandedTabBar(labels: labels, isScrollable: true),
        ),
      ),
    );

    await resize(800);
    final tabs = find.byType(Tab);
    final normal = tester.widget<TabBar>(find.byType(TabBar)).labelPadding!;
    final width = tester.getTopRight(tabs.last).dx + normal.horizontal / 2;
    await resize(width - normal.horizontal);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scroll.position.maxScrollExtent, closeTo(0, .01));
    expect(find.text('SCRIPTS').hitTestable(), findsOneWidget);
    await tester.tap(find.text('SCRIPTS'));
    await tester.pumpAndSettle();
    expect(scroll.position.maxScrollExtent, closeTo(0, .01));

    await resize(width / 2);
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    await tester.ensureVisible(find.text('SCRIPTS'));
    await tester.pump();
    expect(find.text('SCRIPTS').hitTestable(), findsOneWidget);
  });

  for (final (name, builder) in [
    ('classic', classicTheme),
    ('glass', glassTheme),
  ]) {
    testWidgets(
      '$name keeps large labels and touch targets in compact sections',
      (tester) async {
        Future<double> measure({
          required bool compact,
          double scale = 1,
          double width = 900,
        }) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: builder(Brightness.light, isCompact: compact),
              themeAnimationDuration: Duration.zero,
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 600),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: const DefaultTabController(
                    length: 2,
                    child: BrandedTabBar(
                      labels: ['CABEÇALHOS', 'TESTES'],
                      isScrollable: true,
                    ),
                  ),
                ),
              ),
            ),
          );
          expect(find.text('CABEÇALHOS').hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
          return tester.getSize(find.byType(TabBar)).height;
        }

        final normal = await measure(compact: false);
        final compact = await measure(compact: true);
        expect(compact, lessThan(normal));
        expect(
          await measure(compact: true, width: 340),
          greaterThanOrEqualTo(44),
        );
        expect(await measure(compact: true, scale: 3), greaterThan(normal));
      },
    );
  }

  testWidgets('uses an explicit controller when given one', (tester) async {
    final controller = TabController(length: 2, vsync: tester);
    addTearDown(controller.dispose);

    await pump(
      tester,
      BrandedTabBar(labels: const ['A', 'B'], controller: controller),
    );
    await tester.tap(find.text('B'));
    await tester.pumpAndSettle();

    expect(controller.index, 1);
  });

  testWidgets('styles the indicator from the theme, not hardcoded colors', (
    tester,
  ) async {
    await pump(
      tester,
      const DefaultTabController(
        length: 2,
        child: BrandedTabBar(labels: ['A', 'B']),
      ),
    );

    final tabBar = tester.widget<TabBar>(find.byType(TabBar));
    final theme = brutalistTheme(Brightness.light);
    expect((tabBar.indicator as BoxDecoration?)?.color, theme.primaryColor);
    expect(tabBar.labelColor, theme.colorScheme.onPrimary);
  });
}

enum _Panel { config, unified, response, settings }

List<String> _labels(_Panel panel, String locale) {
  final l = lookupAppLocalizations(Locale(locale));
  return switch (panel) {
    _Panel.config || _Panel.unified => [
      l.params,
      l.auth,
      l.headers,
      l.body,
      l.scripts,
      if (panel == _Panel.unified) l.response,
    ],
    _Panel.response => [l.body, l.headers, l.cookies, l.tests, l.console],
    _Panel.settings => [
      l.general,
      l.appearance,
      l.network,
      l.workspace,
      l.shortcuts,
    ],
  };
}

void _sectionReachTests() {
  late final theme = brutalistTheme(Brightness.light);
  Future<void> show(
    WidgetTester tester, {
    _Panel panel = _Panel.unified,
    double width = 460,
    double scale = 1,
    String locale = 'pt',
    bool initiallyLast = false,
    bool reduceMotion = false,
    TabController? controller,
    ScrollController? outer,
    ValueNotifier<double>? paneWidth,
    Widget? below,
  }) async {
    final labels = _labels(panel, locale);
    Widget bar = SizedBox(
      width: width,
      child: DefaultTabController(
        length: labels.length,
        initialIndex: initiallyLast ? labels.length - 1 : 0,
        child: BrandedTabBar(
          labels: labels,
          controller: controller,
          isScrollable: true,
          tabAlignment: panel == _Panel.settings ? TabAlignment.center : null,
        ),
      ),
    );
    if (paneWidth != null) {
      bar = ValueListenableBuilder(
        valueListenable: paneWidth,
        child: bar,
        builder: (_, width, child) => SizedBox(width: width, child: child),
      );
    }
    if (outer != null) {
      bar = SingleChildScrollView(
        controller: outer,
        child: Column(children: [bar, const SizedBox(height: 1600)]),
      );
    }
    if (below != null) {
      bar = Column(
        children: [
          bar,
          Expanded(child: below),
        ],
      );
    }
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: Locale(locale),
        theme: theme,
        themeAnimationDuration: Duration.zero,
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
              size: const Size(460, 790),
              textScaler: TextScaler.linear(scale),
              disableAnimations: reduceMotion,
            ),
            child: bar,
          ),
        ),
      ),
    );
  }

  ScrollPosition position(WidgetTester tester) =>
      Scrollable.of(tester.element(find.byType(Tab).first)).position;

  void visible(WidgetTester tester, String name) {
    final strip = tester.getRect(find.byType(TabBar));
    final label = tester.getRect(find.text(name));
    expect(label.left, greaterThanOrEqualTo(strip.left - .01), reason: name);
    expect(label.right, lessThanOrEqualTo(strip.right + .01), reason: name);
    expect(find.text(name).hitTestable(), findsOneWidget);
  }

  Future<void> wheel(WidgetTester tester, Offset delta) async {
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(find.byType(TabBar)),
        scrollDelta: delta,
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'Portuguese phone wheel reaches RESPOSTA before scrolling the parent',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(460, 790);
      addTearDown(tester.view.reset);
      final outer = ScrollController();
      addTearDown(outer.dispose);
      await show(tester, outer: outer);
      final horizontal = position(tester);
      expect(horizontal.maxScrollExtent, greaterThan(0));
      expect(tester.getTopRight(find.text('RESPOSTA')).dx, greaterThan(460));
      await wheel(tester, const Offset(0, 12));
      expect(horizontal.pixels, 12);
      expect(outer.offset, 0);
      await wheel(tester, const Offset(0, 2000));
      visible(tester, 'RESPOSTA');
      expect(outer.offset, 0);
      await wheel(tester, const Offset(0, 13));
      expect(outer.offset, 13);
      await wheel(tester, const Offset(0, -2000));
      visible(tester, 'PARÂMETROS');
      expect(outer.offset, 13);
      await wheel(tester, const Offset(0, -13));
      expect(outer.offset, 0);
    },
  );

  testWidgets(
    'horizontal wheel and Shift each move a section strip exactly once',
    (tester) async {
      await show(tester, width: 240);
      final horizontal = position(tester);
      await wheel(tester, const Offset(17, 0));
      expect(horizontal.pixels, 17);
      await wheel(tester, const Offset(7, 22));
      expect(horizontal.pixels, 24);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await wheel(tester, const Offset(0, 31));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(horizontal.pixels, 55);
    },
  );

  testWidgets('trackpad pans go to the horizontal viewport once', (
    tester,
  ) async {
    final outer = ScrollController();
    addTearDown(outer.dispose);
    await show(tester, width: 231, outer: outer);
    final trackpad = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    final center = tester.getCenter(find.byType(TabBar));
    await trackpad.panZoomStart(center);
    await trackpad.panZoomUpdate(center, pan: const Offset(-75, 0));
    await tester.pump();
    final before = position(tester).pixels;
    await trackpad.panZoomUpdate(center, pan: const Offset(-98, 0));
    await tester.pump();
    expect(position(tester).pixels, closeTo(before + 23, .01));
    await trackpad.panZoomEnd();
    await tester.pumpAndSettle();
    expect(outer.offset, 0);
  });

  for (final panel in _Panel.values) {
    testWidgets('$panel keeps the selected label inside a shrinking pane', (
      tester,
    ) async {
      final last = _labels(panel, 'pt').last;
      final width = ValueNotifier<double>(790);
      addTearDown(width.dispose);
      await show(
        tester,
        panel: panel,
        width: 790,
        initiallyLast: true,
        paneWidth: width,
      );
      visible(tester, last);
      width.value = 245;
      await tester.pump();
      visible(tester, last);
      expect(
        position(tester).pixels,
        closeTo(position(tester).maxScrollExtent, .01),
      );
      width.value = 268;
      await show(
        tester,
        panel: panel,
        width: 790,
        initiallyLast: true,
        paneWidth: width,
        scale: 1.6,
      );
      visible(tester, last);
    });
  }

  testWidgets('language and larger text keep an active section on screen', (
    tester,
  ) async {
    await show(tester, locale: 'en', initiallyLast: true);
    visible(tester, 'RESPONSE');
    await show(tester, locale: 'es', initiallyLast: true);
    visible(tester, 'RESPUESTA');
    await show(tester, scale: 2, initiallyLast: true);
    visible(tester, 'RESPOSTA');
  });

  testWidgets('resizing follows keyboard focus without selecting it', (
    tester,
  ) async {
    final tabs = TabController(length: 6, vsync: tester);
    addTearDown(tabs.dispose);
    await show(tester, controller: tabs, width: 790);
    for (final label in _labels(_Panel.unified, 'pt')) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      visible(tester, label);
    }
    expect(tabs.index, 0);
    final focus = FocusManager.instance.primaryFocus;
    await show(tester, controller: tabs, width: 218);
    visible(tester, 'RESPOSTA');
    expect(FocusManager.instance.primaryFocus, same(focus));
    expect(tabs.index, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(tabs.index, 5);
  });

  testWidgets(
    'manual scrolling remains independent until the section changes',
    (tester) async {
      final tabs = TabController(length: 6, vsync: tester, initialIndex: 5);
      addTearDown(tabs.dispose);
      await show(tester, controller: tabs, width: 262);
      visible(tester, 'RESPOSTA');
      await wheel(tester, const Offset(-2000, 0));
      visible(tester, 'PARÂMETROS');
      await show(tester, controller: tabs, width: 262);
      expect(position(tester).pixels, 0);
      await show(tester, controller: tabs, width: 225);
      expect(position(tester).pixels, 0);
      expect(tabs.index, 5);
      tabs.animateTo(3);
      await tester.pumpAndSettle();
      visible(tester, 'CORPO');
    },
  );

  for (final initial in [0, 5]) {
    testWidgets(
      'tapping a partial label shows it in full from section $initial',
      (tester) async {
        final tabs = TabController(
          length: 6,
          vsync: tester,
          initialIndex: initial,
        );
        addTearDown(tabs.dispose);
        await show(tester, controller: tabs, width: 275);
        final strip = position(tester);
        await wheel(
          tester,
          Offset(strip.maxScrollExtent - strip.pixels - 45, 0),
        );
        expect(tester.getTopRight(find.text('RESPOSTA')).dx, greaterThan(275));
        await tester.tapAt(
          tester
              .getRect(find.text('RESPOSTA'))
              .intersect(tester.getRect(find.byType(TabBar)))
              .center,
        );
        await tester.pumpAndSettle();
        visible(tester, 'RESPOSTA');
        expect(tabs.index, 5);
      },
    );
  }

  testWidgets('reduced motion reveals a distant selection on the first frame', (
    tester,
  ) async {
    final tabs = TabController(length: 6, vsync: tester);
    addTearDown(tabs.dispose);
    await show(tester, controller: tabs, width: 235, reduceMotion: true);
    tabs.animateTo(5);
    await tester.pump();
    visible(tester, 'RESPOSTA');
    await tester.pumpAndSettle();
  });

  testWidgets(
    'divider movement during an animated selection still reveals it',
    (tester) async {
      final tabs = TabController(length: 6, vsync: tester);
      final width = ValueNotifier<double>(435);
      addTearDown(tabs.dispose);
      addTearDown(width.dispose);
      await show(tester, controller: tabs, paneWidth: width);
      tabs.animateTo(5);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      width.value = 222;
      await tester.pumpAndSettle();
      visible(tester, 'RESPOSTA');
    },
  );

  testWidgets('a wheel gesture during selection keeps control of the strip', (
    tester,
  ) async {
    final tabs = TabController(length: 6, vsync: tester);
    addTearDown(tabs.dispose);
    await show(tester, controller: tabs, width: 222);
    tabs.animateTo(5);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(position(tester).pixels, greaterThan(0));
    await wheel(tester, const Offset(-2000, 0));
    await tester.pumpAndSettle();
    expect(tabs.index, 5);
    visible(tester, 'PARÂMETROS');
  });

  testWidgets(
    'a touch drag survives resize and a page swipe still selects a section',
    (tester) async {
      final tabs = TabController(length: 6, vsync: tester);
      final width = ValueNotifier<double>(290);
      addTearDown(width.dispose);
      addTearDown(tabs.dispose);
      await show(
        tester,
        controller: tabs,
        paneWidth: width,
        below: TabBarView(
          controller: tabs,
          children: [for (var i = 0; i < tabs.length; i++) Text('page $i')],
        ),
      );
      final drag = await tester.startGesture(
        tester.getCenter(find.byType(TabBar)),
      );
      await drag.moveBy(const Offset(-50, 0));
      await drag.moveBy(const Offset(-70, 0));
      await tester.pump();
      final moved = position(tester).pixels;
      expect(moved, greaterThan(0));
      width.value = 231;
      await tester.pump();
      expect(position(tester).pixels, moved);
      await drag.up();
      await tester.pumpAndSettle();
      expect(tabs.index, 0);
      await tester.drag(find.byType(TabBarView), const Offset(-550, 0));
      await tester.pumpAndSettle();
      expect(tabs.index, 1);
      visible(tester, 'AUTENTICAÇÃO');
      expect(find.text('page 1').hitTestable(), findsOneWidget);
    },
  );

  testWidgets('keyboard traversal stays visible through both ends at 150%', (
    tester,
  ) async {
    final tabs = TabController(length: 6, vsync: tester);
    addTearDown(tabs.dispose);
    await show(tester, controller: tabs, width: 235, scale: 1.5);
    final labels = _labels(_Panel.unified, 'pt');
    for (final label in labels) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      visible(tester, label);
    }
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    for (final label in labels.reversed.skip(1)) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      visible(tester, label);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(tabs.index, 0);
  });

  testWidgets('an automatic reveal keeps editor focus and selection', (
    tester,
  ) async {
    final tabs = TabController(length: 6, vsync: tester);
    final editor = TextEditingController(text: 'draft');
    final focus = FocusNode();
    final width = ValueNotifier<double>(640);
    addTearDown(tabs.dispose);
    addTearDown(editor.dispose);
    addTearDown(focus.dispose);
    addTearDown(width.dispose);
    await show(
      tester,
      controller: tabs,
      paneWidth: width,
      below: TextField(controller: editor, focusNode: focus),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump();
    const selection = TextSelection(baseOffset: 1, extentOffset: 3);
    editor.selection = selection;
    tabs.animateTo(5);
    await tester.pumpAndSettle();
    width.value = 193;
    await tester.pump();
    visible(tester, 'RESPOSTA');
    expect(focus.hasPrimaryFocus, isTrue);
    expect(editor.selection, selection);
    expect(editor.text, 'draft');
  });

  testWidgets(
    'manually reading the first labels survives a text scale change',
    (tester) async {
      final tabs = TabController(length: 6, vsync: tester, initialIndex: 5);
      addTearDown(tabs.dispose);
      await show(tester, controller: tabs, width: 265);
      await wheel(tester, const Offset(-2000, 0));
      visible(tester, 'PARÂMETROS');
      await show(tester, controller: tabs, width: 265, scale: 1.5);
      visible(tester, 'PARÂMETROS');
      expect(tabs.index, 5);
    },
  );

  testWidgets('reduced motion leaves a fully visible label in place', (
    tester,
  ) async {
    final tabs = TabController(length: 6, vsync: tester);
    addTearDown(tabs.dispose);
    // The browser and VM test fonts have different advances. Fit the
    // first three labels with a gutter while keeping the strip scrollable.
    await show(tester, controller: tabs, width: 185, reduceMotion: true);
    final insets = tester.widget<TabBar>(find.byType(TabBar)).labelPadding!;
    final width =
        tester.getTopRight(find.text('CABEÇALHOS')).dx + insets.horizontal;
    await show(tester, controller: tabs, width: width, reduceMotion: true);
    expect(position(tester).maxScrollExtent, greaterThan(0));
    visible(tester, 'CABEÇALHOS');
    tabs.animateTo(2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(position(tester).pixels, 0);
    await tester.pumpAndSettle();
  });
}
