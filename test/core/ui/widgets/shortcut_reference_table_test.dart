// Widget tests for ShortcutReferenceTable: one row per catalog entry for
// both platform conventions, the useMetaShortcuts predicate follows
// defaultTargetPlatform, and the settings SHORTCUTS tab renders through the
// shared widget (single-source mandate for E1/E2).

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/shortcut_reference_table.dart';
import 'package:getman/features/settings/presentation/widgets/settings_shortcuts_tab.dart';
import 'package:getman/l10n/l10n.dart';

Widget _host(Widget child) => MaterialApp(
  theme: brutalistTheme(Brightness.light),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('useMetaShortcuts follows defaultTargetPlatform (single predicate)', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect(useMetaShortcuts, isTrue);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(useMetaShortcuts, isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(useMetaShortcuts, isFalse);
  });

  testWidgets('renders every catalog entry (macOS convention)', (tester) async {
    await tester.pumpWidget(_host(const ShortcutReferenceTable(useMeta: true)));
    for (final entry in shortcutCatalog(useMeta: true)) {
      expect(find.text(entry.title), findsWidgets);
      final alternative = switch (entry.action) {
        AppShortcutAction.newTab => english.browserNewTab,
        AppShortcutAction.closeTab => english.browserCloseTab,
        AppShortcutAction.reopenClosedTab => english.browserReopenTab,
        AppShortcutAction.focusUrl => english.browserFocusUrl,
        AppShortcutAction.newPanel => english.browserNewPanel,
        _ => null,
      };
      expect(
        find.text(
          kIsWeb && alternative != null ? alternative : entry.description,
        ),
        findsWidgets,
        reason: '${entry.action} row missing',
      );
      if (alternative != null) {
        expect(
          find.text(kIsWeb ? entry.description : alternative),
          findsNothing,
        );
      }
    }
    // macOS convention renders symbol caps, never the spelled-out modifier.
    expect(find.text('⌘'), findsWidgets);
    expect(find.text('Ctrl'), findsNothing);
  });

  testWidgets('renders the Ctrl convention when useMeta is false', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(const ShortcutReferenceTable(useMeta: false)),
    );
    expect(find.text('Ctrl'), findsWidgets);
    expect(find.text('⌘'), findsNothing);
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('browser-safe shortcuts in ${locale.languageCode}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const Scaffold(body: SettingsShortcutsTab()),
        ),
      );
      await tester.pumpAndSettle();
      final strings = lookupAppLocalizations(locale);
      expect(tester.takeException(), isNull);
      expect(
        find.text(strings.browserShortcuts),
        kIsWeb ? findsOneWidget : findsNothing,
      );
      expect(
        find.text(strings.browserCloseTab),
        kIsWeb ? findsOneWidget : findsNothing,
      );
      final combos = tester
          .widgetList<ShortcutKeyCombo>(find.byType(ShortcutKeyCombo))
          .map((combo) => combo.keys.last);
      expect(combos, contains('Enter'));
      for (final letter in ['N', 'W', 'T', 'L']) {
        expect(combos, kIsWeb ? isNot(contains(letter)) : contains(letter));
      }
    });
  }

  testWidgets('settings SHORTCUTS tab renders through the shared table', (
    tester,
  ) async {
    await tester.pumpWidget(_host(const SettingsShortcutsTab()));
    expect(find.byType(ShortcutReferenceTable), findsOneWidget);
  });
}
