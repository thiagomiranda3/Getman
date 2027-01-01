import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/main.dart';

void main() {
  // SingleActivator has no value equality (Shortcuts indexes by trigger +
  // accepts, not map-key ==), so scan the entries by trigger/modifiers rather
  // than looking up with a freshly-constructed activator.
  bool hasBinding<T extends Intent>(
    Map<ShortcutActivator, Intent> map,
    LogicalKeyboardKey key, {
    bool control = false,
    bool meta = false,
    bool shift = false,
    bool alt = false,
  }) => map.entries.any(
    (e) =>
        e.key is SingleActivator &&
        (e.key as SingleActivator).trigger == key &&
        (e.key as SingleActivator).control == control &&
        (e.key as SingleActivator).meta == meta &&
        (e.key as SingleActivator).shift == shift &&
        (e.key as SingleActivator).alt == alt &&
        e.value is T,
  );

  int? jumpIndexFor(
    Map<ShortcutActivator, Intent> map,
    LogicalKeyboardKey key, {
    bool meta = false,
    bool control = false,
    bool shift = false,
  }) {
    for (final entry in map.entries) {
      final a = entry.key;
      if (a is SingleActivator &&
          a.trigger == key &&
          a.meta == meta &&
          a.control == control &&
          a.shift == shift) {
        final intent = entry.value;
        if (intent is JumpToTabIntent) return intent.index;
        if (intent is JumpToPanelIntent) return intent.panelIndex;
      }
    }
    return null;
  }

  const digitKeys = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9,
  ];

  // The primary-modifier shortcuts: (trigger, intent type, shift?). Each must
  // be bound to exactly the platform's primary modifier and NOT the other one.
  void runPrimaryModifierTests(Map<ShortcutActivator, Intent> map) {
    void single<T extends Intent>(
      LogicalKeyboardKey key, {
      bool shift = false,
    }) {
      expect(
        hasBinding<T>(map, key, meta: true, shift: shift),
        true,
        reason: '$T should bind ⌘${shift ? '+Shift' : ''}',
      );
      expect(
        hasBinding<T>(map, key, control: true, shift: shift),
        false,
        reason: '$T must NOT bind Ctrl on macOS',
      );
    }

    single<NewTabIntent>(LogicalKeyboardKey.keyN);
    single<CloseTabIntent>(LogicalKeyboardKey.keyW);
    single<SaveRequestIntent>(LogicalKeyboardKey.keyS);
    single<SendRequestIntent>(LogicalKeyboardKey.enter);
    // K5: numpad Enter is a distinct LogicalKeyboardKey — it must send too.
    single<SendRequestIntent>(LogicalKeyboardKey.numpadEnter);
    single<BeautifyJsonIntent>(LogicalKeyboardKey.keyB);
    single<CommandPaletteIntent>(LogicalKeyboardKey.keyK);
    single<SwitchEnvironmentIntent>(LogicalKeyboardKey.keyE);
    single<FocusUrlIntent>(LogicalKeyboardKey.keyL);
    single<NewPanelIntent>(LogicalKeyboardKey.keyN, shift: true);
    single<NextPanelIntent>(LogicalKeyboardKey.bracketRight, shift: true);
    single<PrevPanelIntent>(LogicalKeyboardKey.bracketLeft, shift: true);
    single<ShowShortcutsIntent>(LogicalKeyboardKey.slash);
  }

  for (final meta in [false, true]) {
    test('only tab and panel cycling responds to OS repeat (meta: $meta)', () {
      for (final entry in buildAppShortcuts(useMeta: meta).entries) {
        final shortcut = entry.key as SingleActivator;
        final cycle = switch (entry.value) {
          NextTabIntent() ||
          PrevTabIntent() ||
          NextPanelIntent() ||
          PrevPanelIntent() => true,
          _ => false,
        };
        expect(shortcut.includeRepeats, cycle, reason: '${entry.value}');
      }
    });

    testWidgets(
      'held keys cannot close two tabs or repeat Send (meta: $meta)',
      (tester) async {
        var closes = 0;
        var sends = 0;
        await tester.pumpWidget(
          MaterialApp(
            shortcuts: buildAppShortcuts(useMeta: meta),
            home: Actions(
              actions: {
                CloseTabIntent: CallbackAction<CloseTabIntent>(
                  onInvoke: (_) => closes++,
                ),
                SendRequestIntent: CallbackAction<SendRequestIntent>(
                  onInvoke: (_) => sends++,
                ),
              },
              child: const Focus(autofocus: true, child: SizedBox.shrink()),
            ),
          ),
        );
        await tester.pump();
        final modifier = meta
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await tester.sendKeyDownEvent(modifier);
        for (final key in [
          LogicalKeyboardKey.keyW,
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter,
        ]) {
          await tester.sendKeyDownEvent(key);
          await tester.pump();
          await tester.sendKeyRepeatEvent(key);
          await tester.sendKeyUpEvent(key);
          await tester.sendKeyEvent(key);
        }
        await tester.sendKeyUpEvent(modifier);
        expect(sends, 4);
        expect(closes, 2);
      },
    );
  }

  group('appShortcuts (macOS / useMeta: true)', () {
    final map = buildAppShortcuts(useMeta: true);

    test('all primary shortcuts use ⌘ only, never Ctrl', () {
      runPrimaryModifierTests(map);
    });

    test('Ctrl+S does NOT save on macOS (the reported bug)', () {
      expect(
        hasBinding<SaveRequestIntent>(map, LogicalKeyboardKey.keyS),
        false,
        reason: 'plain Ctrl+S must not be bound',
      );
      expect(
        hasBinding<SaveRequestIntent>(
          map,
          LogicalKeyboardKey.keyS,
          control: true,
        ),
        false,
        reason: 'Ctrl+S must not save on macOS',
      );
      expect(
        hasBinding<SaveRequestIntent>(map, LogicalKeyboardKey.keyS, meta: true),
        true,
        reason: '⌘+S must save on macOS',
      );
    });

    test('Ctrl+Tab / Ctrl+Shift+Tab stay cross-platform (Ctrl, not ⌘)', () {
      expect(
        hasBinding<NextTabIntent>(map, LogicalKeyboardKey.tab, control: true),
        true,
      );
      expect(
        hasBinding<PrevTabIntent>(
          map,
          LogicalKeyboardKey.tab,
          control: true,
          shift: true,
        ),
        true,
      );
      expect(
        hasBinding<NextTabIntent>(map, LogicalKeyboardKey.tab, meta: true),
        false,
        reason: '⌘+Tab is the macOS app switcher — must not be bound',
      );
    });

    test('⌘+1..9 jump to tab; ⌘+Shift+1..9 jump to panel', () {
      for (var i = 0; i < 9; i++) {
        expect(jumpIndexFor(map, digitKeys[i], meta: true), i);
        expect(jumpIndexFor(map, digitKeys[i], meta: true, shift: true), i);
        expect(
          jumpIndexFor(map, digitKeys[i], control: true),
          isNull,
          reason: 'Ctrl+${i + 1} must not jump on macOS',
        );
      }
    });

    test('⌘⇧T reopens closed tab; ⌘⌥S saves all (Wave 3)', () {
      expect(
        hasBinding<ReopenClosedTabIntent>(
          map,
          LogicalKeyboardKey.keyT,
          meta: true,
          shift: true,
        ),
        true,
      );
      expect(
        hasBinding<SaveAllTabsIntent>(
          map,
          LogicalKeyboardKey.keyS,
          meta: true,
          alt: true,
        ),
        true,
      );
      // ⌘S (no alt) must still be plain save — not save-all.
      expect(
        hasBinding<SaveRequestIntent>(map, LogicalKeyboardKey.keyS, meta: true),
        true,
      );
      expect(
        hasBinding<SaveAllTabsIntent>(map, LogicalKeyboardKey.keyS, meta: true),
        false,
      );
      // No Ctrl variants on macOS.
      expect(
        hasBinding<ReopenClosedTabIntent>(
          map,
          LogicalKeyboardKey.keyT,
          control: true,
          shift: true,
        ),
        false,
      );
    });
  });

  group('appShortcuts (Windows/Linux / useMeta: false)', () {
    final map = buildAppShortcuts(useMeta: false);

    test('all primary shortcuts use Ctrl only, never ⌘', () {
      void single<T extends Intent>(
        LogicalKeyboardKey key, {
        bool shift = false,
      }) {
        expect(hasBinding<T>(map, key, control: true, shift: shift), true);
        expect(
          hasBinding<T>(map, key, meta: true, shift: shift),
          false,
          reason: '$T must NOT bind ⌘ off macOS',
        );
      }

      single<NewTabIntent>(LogicalKeyboardKey.keyN);
      single<CloseTabIntent>(LogicalKeyboardKey.keyW);
      single<SaveRequestIntent>(LogicalKeyboardKey.keyS);
      single<SendRequestIntent>(LogicalKeyboardKey.enter);
      // K5: numpad Enter must send off macOS too.
      single<SendRequestIntent>(LogicalKeyboardKey.numpadEnter);
      single<BeautifyJsonIntent>(LogicalKeyboardKey.keyB);
      single<CommandPaletteIntent>(LogicalKeyboardKey.keyK);
      single<SwitchEnvironmentIntent>(LogicalKeyboardKey.keyE);
      single<FocusUrlIntent>(LogicalKeyboardKey.keyL);
      single<NewPanelIntent>(LogicalKeyboardKey.keyN, shift: true);
      single<NextPanelIntent>(LogicalKeyboardKey.bracketRight, shift: true);
      single<PrevPanelIntent>(LogicalKeyboardKey.bracketLeft, shift: true);
      single<ShowShortcutsIntent>(LogicalKeyboardKey.slash);
    });

    test('Ctrl+S saves off macOS', () {
      expect(
        hasBinding<SaveRequestIntent>(
          map,
          LogicalKeyboardKey.keyS,
          control: true,
        ),
        true,
      );
    });

    test('Ctrl+1..9 jump to tab; Ctrl+Shift+1..9 jump to panel', () {
      for (var i = 0; i < 9; i++) {
        expect(jumpIndexFor(map, digitKeys[i], control: true), i);
        expect(jumpIndexFor(map, digitKeys[i], control: true, shift: true), i);
      }
    });

    test('Ctrl+Shift+T reopens closed tab; Ctrl+Alt+S saves all (Wave 3)', () {
      expect(
        hasBinding<ReopenClosedTabIntent>(
          map,
          LogicalKeyboardKey.keyT,
          control: true,
          shift: true,
        ),
        true,
      );
      expect(
        hasBinding<SaveAllTabsIntent>(
          map,
          LogicalKeyboardKey.keyS,
          control: true,
          alt: true,
        ),
        true,
      );
      expect(
        hasBinding<SaveAllTabsIntent>(
          map,
          LogicalKeyboardKey.keyS,
          meta: true,
          alt: true,
        ),
        false,
        reason: 'must NOT bind ⌘ off macOS',
      );
    });
  });

  test('each platform map has exactly 35 single-modifier bindings', () {
    // 9 primary (N,W,S,Enter,NumpadEnter,B,K,E,L) + reopen-tab (Shift+T) +
    // save-all (Alt+S) + shortcuts-help (/) + 2 tab-switch (Ctrl+Tab,
    // Ctrl+Shift+Tab) + 9 jump-to-tab + 3 panel (Shift+N, Shift+], Shift+[)
    // + 9 jump-to-panel.
    expect(buildAppShortcuts(useMeta: true).length, 35);
    expect(buildAppShortcuts(useMeta: false).length, 35);
  });

  test('runtime appShortcuts is non-empty (built for the host platform)', () {
    expect(appShortcuts, isNotEmpty);
    expect(appShortcuts.length, 35);
  });

  group(
    'D8: an Actions handler above the Navigator leaks into every dialog; one '
    'below it does not',
    () {
      // This is the architectural bug NewTabIntent used to hit: a root
      // Actions mounted ABOVE MaterialApp/the Navigator (as main.dart's used
      // to be) is an ANCESTOR of a dialog's focused field (showDialog pushes
      // onto that same root Navigator), so Actions.invoke from inside the
      // dialog finds it — Cmd/Ctrl+N fired from inside any modal. MainScreen's
      // Actions sits BELOW the router instead, a sibling of the dialog's
      // route rather than an ancestor of it, so it is correctly unreachable.
      // These two widget tests pin that general Flutter behavior directly
      // (no DI needed) — the rationale documented on both main.dart and
      // main_screen.dart.
      testWidgets(
        'an Actions ABOVE the Navigator IS reachable from a dialog pushed on '
        'it (the bug NewTabIntent used to hit)',
        (tester) async {
          var invoked = 0;
          await tester.pumpWidget(
            Actions(
              actions: <Type, Action<Intent>>{
                NewTabIntent: CallbackAction<NewTabIntent>(
                  onInvoke: (_) {
                    invoked++;
                    return null;
                  },
                ),
              },
              child: MaterialApp(
                home: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const AlertDialog(
                        content: Focus(
                          autofocus: true,
                          child: TextField(key: ValueKey('dialog_field')),
                        ),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();

          Actions.invoke(
            tester.element(find.byKey(const ValueKey('dialog_field'))),
            const NewTabIntent(),
          );

          expect(invoked, 1, reason: 'a root Actions leaks into every dialog');
        },
      );

      testWidgets('an Actions on the routed page (below the Navigator, like '
          'MainScreen) is NOT reachable from a dialog pushed on it', (
        tester,
      ) async {
        var invoked = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Actions(
              actions: <Type, Action<Intent>>{
                NewTabIntent: CallbackAction<NewTabIntent>(
                  onInvoke: (_) {
                    invoked++;
                    return null;
                  },
                ),
              },
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const AlertDialog(
                      content: Focus(
                        autofocus: true,
                        child: TextField(key: ValueKey('dialog_field')),
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        final result = Actions.maybeInvoke(
          tester.element(find.byKey(const ValueKey('dialog_field'))),
          const NewTabIntent(),
        );

        expect(invoked, 0);
        expect(result, isNull);
      });
    },
  );
}
