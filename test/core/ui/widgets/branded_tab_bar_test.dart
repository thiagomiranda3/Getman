import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/theme/themes/classic/classic_theme.dart';
import 'package:getman/core/theme/themes/glass/glass_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/branded_tab_bar.dart';

void main() {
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
