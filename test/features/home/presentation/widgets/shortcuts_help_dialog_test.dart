// Widget tests for ShortcutsHelpDialog: Cmd+/ opens it (via a verbatim copy
// of MainScreen's ShowShortcutsIntent action — same convention as
// main_screen_actions_test.dart), it renders the shared table under the
// KEYBOARD SHORTCUTS title, Esc closes it, and Cmd+/ pressed again closes
// it (the root Shortcuts map reaches into the dialog; its local Actions
// pops — the toggle needs no shared state).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/shortcut_reference_table.dart';
import 'package:getman/features/home/presentation/widgets/shortcuts_help_dialog.dart';
import 'package:getman/main.dart';

Future<void> _pumpShell(WidgetTester tester) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
  await tester.pumpWidget(
    Shortcuts(
      shortcuts: buildAppShortcuts(useMeta: true),
      child: MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Builder(
          builder: (context) => Actions(
            actions: <Type, Action<Intent>>{
              // Verbatim copy of MainScreen's OPEN action.
              ShowShortcutsIntent: CallbackAction<ShowShortcutsIntent>(
                onInvoke: (_) {
                  unawaited(ShortcutsHelpDialog.show(context));
                  return null;
                },
              ),
            },
            child: const Focus(autofocus: true, child: SizedBox.expand()),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _pressCmdSlash(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.slash);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  for (final resize in [false, true]) {
    testWidgets('Escape returns from fullscreen help after resize=$resize', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _pumpShell(tester);
      final original = FocusManager.instance.primaryFocus;
      await _pressCmdSlash(tester);
      debugDefaultTargetPlatformOverride = null;
      expect(find.byType(ShortcutsHelpDialog), findsOneWidget);
      if (resize) {
        tester.view.physicalSize = const Size(1024, 740);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ShortcutsHelpDialog), findsNothing);
      expect(FocusManager.instance.primaryFocus, same(original));
    });
  }

  testWidgets('a second dismissal leaves the underlying route alone', (
    tester,
  ) async {
    await _pumpShell(tester);
    await _pressCmdSlash(tester);
    debugDefaultTargetPlatformOverride = null;
    final close = tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'CLOSE'))
        .onPressed!;
    close();
    close();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(ShortcutsHelpDialog), findsNothing);
    expect(find.byType(Navigator), findsOneWidget);
    await _pressCmdSlash(tester);
    expect(find.byType(ShortcutsHelpDialog), findsOneWidget);
  });

  testWidgets('Cmd+/ opens the dialog rendering the shared table', (
    tester,
  ) async {
    await _pumpShell(tester);
    await _pressCmdSlash(tester);

    expect(find.text('KEYBOARD SHORTCUTS'), findsOneWidget);
    expect(find.byType(ShortcutReferenceTable), findsOneWidget);

    // Reset within the body: the testWidgets invariant check runs before
    // tearDown, and it forbids a leaked foundation debug override.
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Esc closes the dialog', (tester) async {
    await _pumpShell(tester);
    await _pressCmdSlash(tester);
    expect(find.text('KEYBOARD SHORTCUTS'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('KEYBOARD SHORTCUTS'), findsNothing);

    // Reset within the body: the testWidgets invariant check runs before
    // tearDown, and it forbids a leaked foundation debug override.
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Cmd+/ pressed again closes the dialog (toggle)', (tester) async {
    await _pumpShell(tester);
    await _pressCmdSlash(tester);
    expect(find.text('KEYBOARD SHORTCUTS'), findsOneWidget);

    await _pressCmdSlash(tester);
    expect(find.text('KEYBOARD SHORTCUTS'), findsNothing);

    // And a third press re-opens: focus returned to the shell.
    await _pressCmdSlash(tester);
    expect(find.text('KEYBOARD SHORTCUTS'), findsOneWidget);

    // Reset within the body: the testWidgets invariant check runs before
    // tearDown, and it forbids a leaked foundation debug override.
    debugDefaultTargetPlatformOverride = null;
  });
}
