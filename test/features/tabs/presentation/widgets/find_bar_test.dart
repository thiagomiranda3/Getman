// Hit testing and accessible counts on a real narrow pane. Keep the outer
// window wide so this catches a regression to whole-screen breakpoints.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/theme/themes/glass/glass_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/find_bar.dart';
import 'package:getman/l10n/l10n.dart';

void main() {
  for (final language in ['en', 'pt', 'es']) {
    for (final tall in [true, false]) {
      testWidgets(
        'accessible navigation with a full counter in $language tall=$tall',
        (tester) async {
          final query = TextEditingController(text: 'query');
          addTearDown(query.dispose);
          final focus = FocusNode();
          addTearDown(focus.dispose);
          final actions = <String>[];
          const total = 16000000;
          const scaler = TextScaler.linear(2);
          final locale = Locale(language);
          final s = lookupAppLocalizations(locale);
          final busy = ValueNotifier(false);
          addTearDown(busy.dispose);
          late FindBarMetrics metrics;
          await tester.pumpWidget(
            MaterialApp(
              locale: locale,
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              theme: language == 'pt'
                  ? glassTheme(Brightness.dark)
                  : brutalistTheme(Brightness.light),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: scaler),
                child: child!,
              ),
              home: Scaffold(
                body: SizedBox(
                  height: tall ? 400 : 118,
                  width: 320,
                  child: LayoutBuilder(
                    builder: (context, pane) {
                      metrics = context.appLayout.findBarMetrics(pane, scaler);
                      return Align(
                        alignment: Alignment.topCenter,
                        child: ValueListenableBuilder<bool>(
                          valueListenable: busy,
                          builder: (_, scanning, _) => FindBar(
                            metrics: metrics,
                            query: query,
                            focus: focus,
                            autofocus: true,
                            onKey: (_, _) => KeyEventResult.ignored,
                            busy: scanning,
                            current: total - 1,
                            total: total,
                            previous: () => actions.add('prev'),
                            next: () => actions.add('next'),
                            close: () => actions.add('close'),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(metrics.stacked, tall);
          expect(tester.takeException(), isNull);
          expect(find.text('$total/$total'), findsOneWidget);
          expect(
            find.bySemanticsLabel(s.findPosition(total, total)),
            findsOneWidget,
          );
          final editable = find.byType(EditableText);
          expect(tester.getSize(editable).width, greaterThan(tall ? 140 : 48));
          expect(editable.hitTestable(), findsOneWidget);
          final field = tester.getRect(editable);
          final bar = tester.getRect(find.byType(FindBar));
          expect(bar.height, metrics.height);
          for (final label in [s.findPrevious, s.findNext, s.findClose]) {
            final button = find.byTooltip(label);
            expect(button.hitTestable(), findsOneWidget);
            final bounds = tester.getRect(button);
            expect(field.overlaps(bounds), isFalse);
            expect(bar.contains(bounds.center), isTrue);
            await tester.tap(button);
            await tester.pump();
          }
          expect(actions, ['prev', 'next', 'close']);
          busy.value = true;
          await tester.pump();
          expect(find.text('$total/$total'), findsNothing);
          expect(find.bySemanticsLabel(s.findSearching), findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(query.text, 'query');
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
