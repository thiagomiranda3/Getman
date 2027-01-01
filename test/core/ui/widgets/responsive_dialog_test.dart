// Responsive dialog routes, keyboard exits and constrained layouts.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:google_fonts/google_fonts.dart';

Future<void> _pumpDialog(
  WidgetTester tester,
  ThemeData theme, {
  List<Widget>? actions,
  Widget content = const Text('body'),
  Widget title = const Text('SETTINGS'),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              onPressed: () => showResponsiveDialog<void>(
                ctx,
                handleEscape: true,
                builder: (_) => ResponsiveDialogScaffold(
                  title: title,
                  content: content,
                  actions: actions,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

// Material replaces the inherited style for dialog text and actions.
// Losing the theme family here silently switches to the platform default.
void _expectDialogFonts(WidgetTester tester) {
  for (final label in ['SETTINGS', 'body', 'SAVE']) {
    final rich = tester.widget<RichText>(
      find.descendant(of: find.text(label), matching: find.byType(RichText)),
    );
    expect(rich.text.style?.fontFamily, isNotEmpty, reason: label);
  }
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets(
    'only the current dialog can return a result or dismiss without one',
    (tester) async {
      await _pumpDialog(
        tester,
        resolveTheme('glass')(Brightness.light, isCompact: false),
      );
      final parent = tester.element(find.text('SETTINGS'));
      final answer = showResponsiveDialog<int>(
        parent,
        builder: (_) => const ResponsiveDialogScaffold(
          title: Text('Preview'),
          content: Text('Selection'),
        ),
      );
      await tester.pumpAndSettle();
      final child = tester.element(find.text('Preview'));
      expect(dismissCurrentDialog(parent), isFalse);
      expect(dismissCurrentDialog(child, 42), isTrue);
      expect(dismissCurrentDialog(child, 43), isFalse);
      await tester.pumpAndSettle();
      expect(await answer, 42);
      expect(dismissCurrentDialog(child), isFalse);
      expect(dismissCurrentDialog(parent), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('open').hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'glass full effects → frosted card with a BackdropFilter, no AlertDialog',
    (tester) async {
      tester.view.physicalSize = const Size(
        1400,
        1000,
      ); // wide → centered (not fullscreen)
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _pumpDialog(
        tester,
        resolveTheme('glass')(Brightness.dark, isCompact: false),
      );
      expect(find.byType(BackdropFilter), findsWidgets);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('SETTINGS'), findsOneWidget);
      expect(find.text('body'), findsOneWidget);
    },
  );

  testWidgets('glass reduced effects → AlertDialog, no BackdropFilter', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _pumpDialog(
      tester,
      resolveTheme('glass')(
        Brightness.dark,
        isCompact: false,
        reduceEffects: true,
      ),
    );
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets(
    'non-glass theme → AlertDialog, no BackdropFilter (regression guard)',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _pumpDialog(
        tester,
        resolveTheme('brutalist')(Brightness.dark, isCompact: false),
      );
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
    },
  );

  testWidgets(
    'glass full effects with actions → actions render in an OverflowBar',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _pumpDialog(
        tester,
        resolveTheme('glass')(Brightness.dark, isCompact: false),
        actions: [
          TextButton(onPressed: () {}, child: const Text('CANCEL')),
          TextButton(onPressed: () {}, child: const Text('SAVE')),
        ],
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(OverflowBar), findsOneWidget);
      expect(find.text('CANCEL'), findsOneWidget);
      expect(find.text('SAVE'), findsOneWidget);
    },
  );

  group('phone keyboard', () {
    for (final (language, scale, theme, platform) in [
      ('pt', 1.5, 'classic', TargetPlatform.android),
      ('es', 2.0, 'glass', TargetPlatform.iOS),
    ]) {
      testWidgets('save the multiline description in $language at $scale×', (
        tester,
      ) async {
        addTearDown(tester.view.reset);
        tester.view.devicePixelRatio = 1;
        const phone = Size(390, 780);
        tester.view.physicalSize = phone;
        final locale = Locale(language);
        final labels = lookupAppLocalizations(locale);
        final saved = <String>[];
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: resolveTheme(theme)(Brightness.light, isCompact: false),
            builder: (context, child) => MediaQuery.withClampedTextScaling(
              minScaleFactor: scale,
              maxScaleFactor: scale,
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => NamePromptDialog.show(
                    context,
                    title: labels.description,
                    initialText: 'Example',
                    hintText: labels.notes(labels.folder),
                    multiline: true,
                    allowEmpty: true,
                    guardDraft: true,
                    onConfirm: saved.add,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final field = find.byKey(const ValueKey('name_prompt_field'));
        final save = find.widgetWithText(TextButton, labels.save);
        final cancel = find.widgetWithText(TextButton, labels.cancel);
        await tester.showKeyboard(field);
        const draft = TextEditingValue(
          text: 'café\nóleo',
          selection: TextSelection(baseOffset: 7, extentOffset: 2),
        );
        tester.testTextInput.updateEditingValue(draft);
        await tester.pump();
        final bottom = tester.getRect(save).bottom;

        Future<void> resize(Size size, double inset) async {
          tester.view.physicalSize = size;
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump();
          expect(tester.takeException(), isNull);
          final input = tester.widget<EditableText>(find.byType(EditableText));
          expect(input.controller.value, draft);
          expect(input.focusNode.hasPrimaryFocus, isTrue);
          expect(find.byType(AppBar), findsOneWidget);
          expect(
            tester.getSize(field).height,
            greaterThanOrEqualTo(tester.element(field).touchTargetMin),
          );
          expect(field.hitTestable(), findsOneWidget);
          for (final action in [save, cancel]) {
            // FakeViewPadding alone does not intercept a tap below the IME.
            final rect = tester.getRect(action);
            expect(rect.bottom, lessThanOrEqualTo(size.height - inset));
            expect(rect.overlaps(tester.getRect(field)), isFalse);
            expect(rect.left, isNonNegative);
            expect(rect.right, lessThanOrEqualTo(size.width));
            expect(rect.top, isNonNegative);
            expect(action.hitTestable(), findsOneWidget);
          }
        }

        await resize(phone, 320);
        await resize(const Size(320, 568), 260);
        await resize(const Size(568, 320), 180);
        await resize(const Size(640, 360), 224);
        await resize(const Size(640, 360), 140);
        await resize(const Size(320, 500), 290);
        await resize(const Size(360, 540), 340);
        await resize(const Size(320, 568), 260);
        tester.view.physicalSize = const Size(890, 850);
        await tester.pumpAndSettle();
        final wide = tester.widget<EditableText>(find.byType(EditableText));
        expect(wide.controller.value, draft);
        expect(wide.focusNode.hasPrimaryFocus, isTrue);
        await resize(phone, 0);
        expect(tester.getRect(save).bottom, bottom);
        await resize(phone, 320);
        if (language == 'es') await resize(const Size(568, 320), 180);
        expect(saved, isEmpty);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(saved, [draft.text]);
        expect(find.text('open').hitTestable(), findsOneWidget);
      }, variant: TargetPlatformVariant.only(platform));
    }

    testWidgets('a long toolbar leaves room for the heading and last action', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(568, 320);
      final chosen = <String>[];
      const labels = [
        'Restore the previous variables',
        'Cancel changes to this folder',
        'Save changes',
      ];
      await _pumpDialog(
        tester,
        resolveTheme('classic')(Brightness.light, isCompact: false),
        title: const DialogHeading(Icons.folder, 'Folder defaults'),
        actions: [
          for (final label in labels)
            TextButton(onPressed: () => chosen.add(label), child: Text(label)),
        ],
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      await tester.pump();
      expect(tester.takeException(), isNull);
      final icon = tester.getRect(find.byIcon(Icons.folder));
      final first = tester.getRect(find.byIcon(Icons.arrow_back));
      expect(icon.left, greaterThanOrEqualTo(first.right));
      expect(icon.width, isPositive);
      expect(
        icon.bottom,
        lessThanOrEqualTo(tester.getRect(find.text('body')).top),
      );
      expect(find.text('body').hitTestable(), findsOneWidget);
      final save = find.text(labels.last);
      expect(save.hitTestable(), findsOneWidget);
      await tester.tap(save);
      await tester.pump();
      expect(chosen, [labels.last]);
      final restore = find.text(labels.first);
      await tester.ensureVisible(restore);
      await tester.pumpAndSettle();
      await tester.tap(restore);
      expect(chosen, [labels.last, labels.first]);
    });

    for (final actions in [false, true]) {
      testWidgets('body subtracts the keyboard once, actions=$actions', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(390, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        const systemBar = FakeViewPadding(bottom: 24);
        tester.view.viewPadding = systemBar;
        tester.view.padding = systemBar;
        const key = ValueKey('dialog-body');
        await _pumpDialog(
          tester,
          resolveTheme('brutalist')(Brightness.light, isCompact: false),
          content: const SizedBox.expand(key: key),
          actions: actions
              ? [TextButton(onPressed: () {}, child: const Text('OK'))]
              : null,
        );
        final body = find.byKey(key);
        final rect = tester.getRect(body);
        for (final inset in [140.0, 320.0, 0.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          tester.view.padding = inset == 0 ? systemBar : FakeViewPadding.zero;
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(tester.getRect(body).top, rect.top);
          final covered = inset == 0 ? 0 : inset - systemBar.bottom;
          expect(tester.getRect(body).bottom, rect.bottom - covered);
        }
      });
    }
  });

  group('Escape in a dismissible sheet', () {
    final theme = resolveTheme('brutalist')(Brightness.light, isCompact: false);

    void resize(WidgetTester tester, double width) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 780);
      addTearDown(tester.view.reset);
    }

    for (final width in [390.0, 930.0]) {
      testWidgets('holding Escape leaves the parent dialog open at $width', (
        tester,
      ) async {
        resize(tester, width);
        await _pumpDialog(tester, theme);
        final parent = tester.element(find.text('SETTINGS'));
        final child = showResponsiveDialog<void>(
          parent,
          handleEscape: true,
          builder: (_) => const ResponsiveDialogScaffold(
            title: Text('More information'),
            content: Text('Details'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('More information'), findsNothing);
        await child;
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('SETTINGS'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('open').hitTestable(), findsOneWidget);
      });
      for (final barrier in [false, true]) {
        testWidgets('respect pop veto and barrier=$barrier at $width', (
          tester,
        ) async {
          resize(tester, width);
          await _pumpDialog(tester, theme);
          final first = tester.element(find.text('SETTINGS'));
          var attempts = 0;
          final second = showResponsiveDialog<int>(
            first,
            barrierDismissible: barrier,
            handleEscape: true,
            builder: (_) => PopScope<int>(
              canPop: false,
              onPopInvokedWithResult: (popped, _) {
                if (!popped) attempts++;
              },
              child: const ResponsiveDialogScaffold(
                title: Text('Pending'),
                content: TextField(autofocus: true),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(attempts, barrier ? 1 : 0);
          final inner = tester.element(find.text('Pending'));
          expect(dismissCurrentDialog(inner, 42), isTrue);
          await tester.pumpAndSettle();
          expect(await second, 42);
          expect(find.text('SETTINGS'), findsOneWidget);
        });
      }
    }

    for (final focus in ['route', 'back', 'button', 'field']) {
      testWidgets('closes a phone sheet with focus on $focus', (tester) async {
        resize(tester, 390);
        await _pumpDialog(
          tester,
          theme,
          content: focus == 'field'
              ? const TextField(autofocus: true)
              : const Text('body'),
          actions: [
            TextButton(
              autofocus: focus == 'button',
              onPressed: () {},
              child: const Text('More'),
            ),
          ],
        );
        if (focus == 'back') {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(
            FocusManager.instance.primaryFocus!.context!
                .findAncestorWidgetOfExactType<IconButton>(),
            isNotNull,
          );
        }
        if (focus == 'field') {
          expect(
            tester
                .widget<EditableText>(find.byType(EditableText))
                .focusNode
                .hasPrimaryFocus,
            isTrue,
          );
        }
        if (focus == 'button') {
          expect(
            FocusManager.instance.primaryFocus!.context!
                .findAncestorWidgetOfExactType<TextButton>(),
            isNotNull,
          );
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('open').hitTestable(), findsOneWidget);
      });
    }

    for (final width in [390.0, 930.0]) {
      testWidgets('a composing field receives Escape first at $width', (
        tester,
      ) async {
        resize(tester, width);
        await _pumpDialog(
          tester,
          theme,
          content: const TextField(autofocus: true),
        );
        final field = tester.widget<EditableText>(find.byType(EditableText));
        expect(field.focusNode.hasPrimaryFocus, isTrue);
        const composing = TextEditingValue(
          text: 'cafe',
          selection: TextSelection.collapsed(offset: 4),
          composing: TextRange(start: 3, end: 4),
        );
        tester.testTextInput.updateEditingValue(composing);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('SETTINGS'), findsOneWidget);
        expect(field.controller.value, composing);
        tester.testTextInput.updateEditingValue(
          composing.copyWith(composing: TextRange.empty),
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('open').hitTestable(), findsOneWidget);
      });

      testWidgets('an inner choice, then a resize, then the route at $width', (
        tester,
      ) async {
        resize(tester, width);
        var choosing = true;
        await _pumpDialog(
          tester,
          theme,
          content: StatefulBuilder(
            builder: (context, update) => Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (!choosing ||
                    event.logicalKey != LogicalKeyboardKey.escape) {
                  return KeyEventResult.ignored;
                }
                update(() => choosing = false);
                return KeyEventResult.handled;
              },
              child: Text(choosing ? 'Choosing' : 'Done'),
            ),
          ),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('Done'), findsOneWidget);
        tester.view.physicalSize = Size(width == 390 ? 930 : 390, 760);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('open').hitTestable(), findsOneWidget);
      });
    }
  });

  group('phone width (fullscreen page)', () {
    for (final id in appThemes.keys) {
      testWidgets('$id covers the editor when a dialog becomes fullscreen', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(960, 760);
        addTearDown(tester.view.reset);
        for (final brightness in Brightness.values) {
          final theme = resolveThemeData(id, brightness, isCompact: false);
          await _pumpDialog(
            tester,
            theme,
            actions: [TextButton(onPressed: () {}, child: const Text('SAVE'))],
          );
          _expectDialogFonts(tester);
          tester.view.physicalSize = const Size(360, 760);
          await tester.pump();
          _expectDialogFonts(tester);
          final page = tester.widget<Scaffold>(
            find.ancestor(
              of: find.text('body'),
              matching: find.byType(Scaffold),
            ),
          );
          expect(page.backgroundColor!.a, 1);
          expect(page.backgroundColor, theme.colorScheme.surface);
          expect(find.text('body').hitTestable(), findsOneWidget);
          await tester.tap(find.byTooltip('BACK'));
          await tester.pumpAndSettle();
          tester.view.physicalSize = const Size(960, 760);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      });
    }

    testWidgets('opens as a full-screen page, not a dialog, and BACK pops it', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(600, 900); // phone tier ≤ 700
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _pumpDialog(
        tester,
        resolveTheme('brutalist')(Brightness.light, isCompact: false),
      );

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.text('SETTINGS'), findsOneWidget);
      expect(find.text('body'), findsOneWidget);

      await tester.tap(find.byTooltip('BACK'));
      await tester.pumpAndSettle();
      expect(find.text('SETTINGS'), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('no actions → no bottom action bar', (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _pumpDialog(
        tester,
        resolveTheme('brutalist')(Brightness.light, isCompact: false),
      );

      final scaffold = tester.widget<Scaffold>(
        find.ancestor(of: find.text('body'), matching: find.byType(Scaffold)),
      );
      expect(scaffold.bottomNavigationBar, isNull);
    });

    testWidgets('actions render in a bottom bar, in order, and stay tappable', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      var saved = false;
      await _pumpDialog(
        tester,
        resolveTheme('brutalist')(Brightness.light, isCompact: false),
        actions: [
          TextButton(onPressed: () {}, child: const Text('CANCEL')),
          TextButton(onPressed: () => saved = true, child: const Text('SAVE')),
        ],
      );

      expect(find.text('CANCEL'), findsOneWidget);
      expect(find.text('SAVE'), findsOneWidget);
      // Actions sit at the bottom, below the content.
      expect(
        tester.getCenter(find.text('SAVE')).dy,
        greaterThan(tester.getCenter(find.text('body')).dy),
      );
      // Right-aligned row keeps caller order: CANCEL left of SAVE.
      expect(
        tester.getCenter(find.text('CANCEL')).dx,
        lessThan(tester.getCenter(find.text('SAVE')).dx),
      );

      await tester.tap(find.text('SAVE'));
      expect(saved, isTrue);
    });
  });
}
