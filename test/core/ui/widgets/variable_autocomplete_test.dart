// test/core/ui/widgets/variable_autocomplete_test.dart
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/variable_autocomplete.dart';
import 'package:getman/core/utils/url_suggestion_source.dart';
import 'package:getman/core/utils/variable_resolution_helper.dart';
import 'package:getman/core/utils/variable_suggestions.dart';

ResolvedVariable _classify(String name) => ResolvedVariable(
  name: name,
  kind: VariableValueKind.resolved,
  value: 'v-$name',
  environmentName: 'Dev',
);

List<VariableSuggestion> _suggest(String q) => buildVariableSuggestions(
  query: q,
  userVariableNames: const ['baseUrl', 'token', 'userId'],
  classify: _classify,
  includeDynamics: false,
);

void main() {
  late TextEditingController controller;
  late FocusNode focusNode;

  setUp(() {
    controller = TextEditingController();
    focusNode = FocusNode();
  });
  tearDown(() {
    controller.dispose();
    focusNode.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    List<String> Function(String text)? urlSuggestionsFor,
    VariableSuggestionsProvider suggestionsFor = _suggest,
    ValueChanged<String>? onAccepted,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: VariableAutocomplete(
            controller: controller,
            focusNode: focusNode,
            suggestionsFor: suggestionsFor,
            onAccepted: onAccepted,
            urlSuggestionsFor: urlSuggestionsFor,
            child: TextField(controller: controller, focusNode: focusNode),
          ),
        ),
      ),
    );
  }

  group('visibility before accepting a suggestion', () {
    List<VariableSuggestion> many(String query) => buildVariableSuggestions(
      query: query,
      userVariableNames: [
        for (var i = 0; i < 25; i++) 'v${i.toString().padLeft(2, '0')}',
      ],
      classify: _classify,
      includeDynamics: false,
    );

    void visible(WidgetTester tester, String name, {bool selected = true}) {
      final label = find.text(name);
      expect(label.hitTestable(), findsOneWidget);
      final labels = tester.widgetList<Semantics>(
        find.ancestor(of: label, matching: find.byType(Semantics)),
      );
      expect(labels.any((s) => s.properties.selected == true), selected);
      final row = tester.getRect(
        find.ancestor(of: label, matching: find.byType(InkWell)).first,
      );
      final list = tester.getRect(
        find.ancestor(of: label, matching: find.byType(ListView)).first,
      );
      expect(row.top, greaterThanOrEqualTo(list.top - 0.01));
      expect(row.bottom, lessThanOrEqualTo(list.bottom + 0.01));
      expect(focusNode.hasPrimaryFocus, isTrue);
    }

    for (final accept in [LogicalKeyboardKey.enter, LogicalKeyboardKey.tab]) {
      testWidgets('wrap both ways, then accept with ${accept.debugName}', (
        tester,
      ) async {
        final accepted = <String>[];
        await pump(tester, suggestionsFor: many, onAccepted: accepted.add);
        await tester.enterText(find.byType(TextField), '{{');
        await tester.pump();
        visible(tester, 'v00');
        for (final (arrow, name) in [
          (LogicalKeyboardKey.arrowUp, 'v24'),
          (LogicalKeyboardKey.arrowDown, 'v00'),
          (LogicalKeyboardKey.arrowUp, 'v24'),
          (LogicalKeyboardKey.arrowUp, 'v23'),
        ]) {
          await tester.sendKeyEvent(arrow);
          await tester.pump();
          visible(tester, name);
        }
        expect(await tester.sendKeyEvent(accept), isTrue);
        await tester.pump();
        expect(controller.text, '{{v23}}');
        expect(accepted, ['{{v23}}']);
        expect(focusNode.hasPrimaryFocus, isTrue);
      });
    }

    Future<void> browseToEnd(WidgetTester tester) async {
      await tester.enterText(find.byType(TextField), '{{');
      await tester.pump();
      final scroll = Scrollable.of(tester.element(find.text('v00'))).position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pump();
      expect(find.text('v00').hitTestable(), findsNothing);
      visible(tester, 'v24', selected: false);
    }

    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
      LogicalKeyboardKey.tab,
    ]) {
      testWidgets(
        'scrolling needs a fresh ${key.debugName} to accept a hidden choice',
        (tester) async {
          final accepted = <String>[];
          await pump(tester, suggestionsFor: many, onAccepted: accepted.add);
          await browseToEnd(tester);
          await tester.sendKeyDownEvent(key);
          try {
            await tester.pump();
            expect(controller.text, '{{');
            visible(tester, 'v00');
            expect(await tester.sendKeyRepeatEvent(key), isTrue);
            await tester.pump();
            expect(accepted, isEmpty);
            visible(tester, 'v00');
          } finally {
            await tester.sendKeyUpEvent(key);
          }
          expect(await tester.sendKeyEvent(key), isTrue);
          await tester.pump();
          expect(accepted, ['{{v00}}']);
          expect(focusNode.hasPrimaryFocus, isTrue);
        },
      );
    }

    testWidgets('manual scroll does not prevent a deliberate click', (
      tester,
    ) async {
      await pump(tester, suggestionsFor: many);
      await browseToEnd(tester);
      await tester.tap(find.text('v24'));
      await tester.pump();
      expect(controller.text, '{{v24}}');
      expect(focusNode.hasPrimaryFocus, isTrue);
    });

    testWidgets('a held click never lands on a replacement row', (
      tester,
    ) async {
      await pump(tester, suggestionsFor: many);
      await tester.enterText(find.byType(TextField), '{{');
      await tester.pump();
      final press = await tester.startGesture(
        tester.getCenter(find.text('v00')),
      );
      await tester.enterText(find.byType(TextField), '{{v2');
      await tester.pump();
      visible(tester, 'v20');
      await press.up();
      await tester.pump();
      expect(controller.text, '{{v2');
      expect(focusNode.hasPrimaryFocus, isTrue);
    });

    testWidgets('a menu follows a row out of and back into a clipped pane', (
      tester,
    ) async {
      final parent = ScrollController();
      addTearDown(parent.dispose);
      Widget surface({bool away = false}) => MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              height: 145,
              child: Offstage(
                offstage: away,
                child: TickerMode(
                  enabled: !away,
                  child: SingleChildScrollView(
                    controller: parent,
                    child: Column(
                      children: [
                        const SizedBox(height: 50),
                        VariableAutocomplete(
                          controller: controller,
                          focusNode: focusNode,
                          suggestionsFor: many,
                          child: TextField(
                            controller: controller,
                            focusNode: focusNode,
                          ),
                        ),
                        const SizedBox(height: 500),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(surface());
      await tester.enterText(find.byType(TextField), '{{');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      visible(tester, 'v24');
      parent.jumpTo(188);
      await tester.pump();
      expect(find.text('v24').hitTestable(), findsNothing);
      expect(find.text('v00').hitTestable(), findsNothing);
      parent.jumpTo(0);
      await tester.pump();
      visible(tester, 'v24');
      await tester.pumpWidget(surface(away: true));
      expect(find.text('v24', skipOffstage: false).hitTestable(), findsNothing);
      await tester.pumpWidget(surface());
      visible(tester, 'v24');
    });

    testWidgets('a narrow field leaves room for the highlighted name at 2x', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: SizedBox(
                width: 104,
                child: VariableAutocomplete(
                  controller: controller,
                  focusNode: focusNode,
                  suggestionsFor: many,
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), '{{');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      visible(tester, 'v24');
      final label = tester.renderObject<RenderParagraph>(find.text('v24'));
      expect(label.didExceedMaxLines, isFalse);
      final edge = tester.getRect(find.byType(Scaffold)).right;
      expect(
        tester.getRect(find.byType(ListView)).right,
        lessThanOrEqualTo(edge),
      );
    });

    testWidgets('a keyboard inset keeps the final choice above the keyboard', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(700, 450);
      tester.view.viewInsets = const FakeViewPadding(bottom: 335);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await pump(tester, suggestionsFor: many);
      await tester.enterText(find.byType(TextField), '{{');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      visible(tester, 'v24');
      expect(tester.getRect(find.text('v24')).bottom, lessThanOrEqualTo(115));
    });

    testWidgets('an inset change updates only the open suggestion menu', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(700, 450);
      addTearDown(tester.view.reset);
      var queries = 0;
      await pump(
        tester,
        suggestionsFor: (text) {
          queries++;
          return many(text);
        },
      );
      // A fresh portal widget indicates the whole autocomplete rebuilt.
      final portal = find.descendant(
        of: find.byType(VariableAutocomplete),
        matching: find.byType(OverlayPortal),
      );
      final original = tester.widget<OverlayPortal>(portal);
      tester.view.viewInsets = const FakeViewPadding(bottom: 100);
      await tester.pump();
      expect(tester.widget<OverlayPortal>(portal), same(original));
      expect(queries, 0);
      await tester.enterText(find.byType(TextField), '{{');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      visible(tester, 'v24');
      final opened = queries;
      tester.view.viewInsets = const FakeViewPadding(bottom: 335);
      await tester.pump();
      visible(tester, 'v24');
      expect(tester.getRect(find.text('v24')).bottom, lessThanOrEqualTo(115));
      expect(queries, opened);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      final closed = tester.widget<OverlayPortal>(portal);
      tester.view.resetViewInsets();
      await tester.pump();
      expect(tester.widget<OverlayPortal>(portal), same(closed));
      expect(queries, opened);
      expect(find.text('v24'), findsNothing);
    });

    testWidgets(
      'filter and resize while scrolled preserve a usable selection',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pump(tester, suggestionsFor: many);
        await tester.enterText(find.byType(TextField), '{{');
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        visible(tester, 'v24');
        tester.view.physicalSize = const Size(510, 245);
        tester.platformDispatcher.textScaleFactorTestValue = 1.8;
        await tester.pump();
        visible(tester, 'v24');
        await tester.enterText(find.byType(TextField), '{{v2');
        await tester.pump();
        visible(tester, 'v24');
        await tester.enterText(find.byType(TextField), '{{v21');
        await tester.pump();
        visible(tester, 'v21');
        await tester.tap(find.text('v21'));
        await tester.pump();
        expect(controller.text, '{{v21}}');
        expect(focusNode.hasPrimaryFocus, isTrue);
      },
    );
  });

  testWidgets('typing "{{" opens the menu with all suggestions', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '{{');
    await tester.pumpAndSettle();
    expect(find.text('baseUrl'), findsOneWidget);
    expect(find.text('token'), findsOneWidget);
    expect(find.text('userId'), findsOneWidget);
  });

  testWidgets('typing filters the menu', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '{{to');
    await tester.pumpAndSettle();
    expect(find.text('token'), findsOneWidget);
    expect(find.text('baseUrl'), findsNothing);
  });

  testWidgets('Enter inserts the selected suggestion with closing braces', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '{{');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.text, '{{baseUrl}}');
    expect(controller.selection.baseOffset, '{{baseUrl}}'.length);
  });

  testWidgets('ArrowDown then Enter inserts the second suggestion', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '{{');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.text, '{{token}}');
  });

  for (final (original, tail) in [
    ('{{baOld}}/items?key={{token}}#x', '/items?key={{token}}#x'),
    ('{{baUrl}}{{userId}}&b=2', '{{userId}}&b=2'),
    ('{{ba/users?key={{token}}', '/users?key={{token}}'),
  ]) {
    testWidgets('completion preserves nearby URL text in $original', (
      tester,
    ) async {
      final accepted = <String>[];
      await pump(tester, onAccepted: accepted.add);
      const prefix = 'https://';
      await tester.enterText(find.byType(TextField), '$prefix$original');
      controller.selection = const TextSelection.collapsed(
        offset: '$prefix{{ba'.length,
      );
      await tester.pump();
      expect(find.text('baseUrl').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      const token = '$prefix{{baseUrl}}';
      expect(controller.text, '$token$tail');
      expect(
        controller.selection,
        const TextSelection.collapsed(offset: token.length),
      );
      expect(accepted, ['$token$tail']);
      expect(focusNode.hasFocus, isTrue);
    });
  }

  for (final (segment, base, extent) in [
    ('old', 0, 3),
    ('{{old}}', 7, 0),
    ('{{old}}', 2, 5),
    ('{{old', 5, 2),
  ]) {
    testWidgets(
      'explicit completion respects selection $base to $extent in $segment',
      (tester) async {
        final accepted = <String>[];
        await pump(tester, onAccepted: accepted.add);
        const prefix = '/users/';
        const suffix = '?key={{token}}';
        await tester.enterText(
          find.byType(TextField),
          '$prefix$segment$suffix',
        );
        controller.selection = TextSelection(
          baseOffset: prefix.length + base,
          extentOffset: prefix.length + extent,
        );
        await tester.pump();
        final modifier = defaultTargetPlatform == TargetPlatform.macOS
            ? LogicalKeyboardKey.altLeft
            : LogicalKeyboardKey.controlLeft;
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.sendKeyUpEvent(modifier);
        await tester.pump();
        expect(controller.text, '$prefix{{}}$suffix');
        expect(find.text('baseUrl').hitTestable(), findsOneWidget);
        await tester.tap(find.text('baseUrl'));
        await tester.pump();
        expect(controller.text, '$prefix{{baseUrl}}$suffix');
        expect(accepted, ['$prefix{{}}$suffix', '$prefix{{baseUrl}}$suffix']);
        expect(controller.selection.extentOffset, '$prefix{{baseUrl}}'.length);
      },
      variant: TargetPlatformVariant.desktop(),
    );
  }

  testWidgets('Escape closes the menu and does not reopen on the same text', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '{{');
    await tester.pumpAndSettle();
    expect(find.text('baseUrl'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('baseUrl'), findsNothing);
  });

  testWidgets('tapping a row inserts it', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '{{');
    await tester.pumpAndSettle();
    await tester.tap(find.text('userId'));
    await tester.pumpAndSettle();
    expect(controller.text, '{{userId}}');
  });

  testWidgets(
    'Option+Space on macOS and Ctrl+Space elsewhere opens completion',
    (tester) async {
      await pump(tester);
      focusNode.requestFocus();
      await tester.pump();
      final modifier = defaultTargetPlatform == TargetPlatform.macOS
          ? LogicalKeyboardKey.altLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
      expect(find.text('baseUrl').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(controller.text, '{{baseUrl}}');
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('Ctrl+Space notifies onAccepted with the inserted {{}} token — '
      'regression guard (A3): the programmatic insert must reach the owner', (
    tester,
  ) async {
    String? accepted;
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: VariableAutocomplete(
            controller: controller,
            focusNode: focusNode,
            suggestionsFor: _suggest,
            onAccepted: (value) => accepted = value,
            child: TextField(controller: controller, focusNode: focusNode),
          ),
        ),
      ),
    );
    focusNode.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(
      accepted,
      '{{}}',
      reason:
          'onAccepted must fire with the controller text after the '
          'shortcut inserts the {{}} token, or the visible text never '
          'reaches the bloc',
    );
  });

  testWidgets('Tab accepts the first suggestion, same as Enter', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '{{');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(controller.text, '{{baseUrl}}');
  });

  testWidgets('secret variable value is masked with bullets', (tester) async {
    final secretController = TextEditingController();
    final secretFocusNode = FocusNode();
    addTearDown(() {
      secretController.dispose();
      secretFocusNode.dispose();
    });

    final secretSuggestion = [
      const VariableSuggestion(
        name: 'apiKey',
        classification: ResolvedVariable(
          name: 'apiKey',
          kind: VariableValueKind.secret,
          value: 'shh',
          environmentName: 'Dev',
        ),
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: VariableAutocomplete(
            controller: secretController,
            focusNode: secretFocusNode,
            suggestionsFor: (_) => secretSuggestion,
            child: TextField(
              controller: secretController,
              focusNode: secretFocusNode,
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '{{');
    await tester.pumpAndSettle();
    expect(find.text('••••'), findsOneWidget);
    expect(find.text('shh'), findsNothing);
  });

  testWidgets(
    'onAccepted fires with full text after Enter; not when menu merely opens',
    (tester) async {
      String? accepted;
      var acceptedCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: brutalistTheme(Brightness.light),
          home: Scaffold(
            body: VariableAutocomplete(
              controller: controller,
              focusNode: focusNode,
              suggestionsFor: _suggest,
              onAccepted: (value) {
                accepted = value;
                acceptedCount++;
              },
              child: TextField(controller: controller, focusNode: focusNode),
            ),
          ),
        ),
      );

      await tester.enterText(find.byType(TextField), '{{');
      await tester.pumpAndSettle();

      // Menu is open — onAccepted must NOT have been called yet.
      expect(
        acceptedCount,
        0,
        reason: 'opening the menu must not fire onAccepted',
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(controller.text, '{{baseUrl}}');
      expect(
        acceptedCount,
        1,
        reason: 'Enter must fire onAccepted exactly once',
      );
      expect(accepted, '{{baseUrl}}');
    },
  );

  testWidgets('Esc latch: stays closed on caret move, reopens on text change', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '{{');
    await tester.pumpAndSettle();
    expect(find.text('baseUrl'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('baseUrl'), findsNothing);

    // Half A: caret move with no text change — latch holds, menu stays closed.
    controller.selection = const TextSelection.collapsed(offset: 1);
    await tester.pump();
    expect(find.text('baseUrl'), findsNothing);

    // Half B: text change clears the latch — menu reopens and filters on 'b'.
    await tester.enterText(find.byType(TextField), '{{b');
    await tester.pumpAndSettle();
    expect(find.text('baseUrl'), findsOneWidget);
  });

  testWidgets('the open menu is wrapped in a TextFieldTapRegion so a tap '
      'inside it is not treated as a tap-outside', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '{{');
    await tester.pumpAndSettle();
    expect(find.text('baseUrl'), findsOneWidget);

    // The overlay must be grouped with the field's tap region; otherwise a
    // pointer-down anywhere on the dropdown unfocuses the field (desktop
    // tap-outside behavior) and closes the menu before a row tap can land.
    expect(
      find.ancestor(
        of: find.text('baseUrl'),
        matching: find.byType(TextFieldTapRegion),
      ),
      findsOneWidget,
    );
  });

  group('controller/focusNode swap (didUpdateWidget)', () {
    // Regression: the parent can rebuild this un-keyed element with a
    // DIFFERENT controller/focusNode instance (AUTH tab type switch
    // bearer→basic; FormDataEditor external resets). Without didUpdateWidget
    // the listeners stay on the old instances and autocomplete goes dead.
    Widget harness(TextEditingController c, FocusNode f) => MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(
        body: VariableAutocomplete(
          controller: c,
          focusNode: f,
          suggestionsFor: _suggest,
          child: TextField(controller: c, focusNode: f),
        ),
      ),
    );

    testWidgets(
      'rebuilding with a different controller keeps autocomplete alive — '
      'typing {{ into the field bound to controller B opens the menu',
      (tester) async {
        final controllerB = TextEditingController();
        final focusNodeB = FocusNode();
        addTearDown(() {
          controllerB.dispose();
          focusNodeB.dispose();
        });

        await tester.pumpWidget(harness(controller, focusNode));
        // Same element, new controller/focusNode instances (no keys change).
        await tester.pumpWidget(harness(controllerB, focusNodeB));

        await tester.enterText(find.byType(TextField), '{{');
        await tester.pumpAndSettle();

        expect(
          find.text('baseUrl'),
          findsOneWidget,
          reason:
              'the state must re-subscribe to controller B in '
              'didUpdateWidget — with listeners still on controller A the '
              'menu never opens',
        );
      },
    );

    testWidgets(
      'a swap after the old controller was disposed does not throw and '
      'autocomplete works on the new controller (FormDataEditor reset flow)',
      (tester) async {
        final controllerA = TextEditingController();
        final focusNodeA = FocusNode();
        final controllerB = TextEditingController();
        final focusNodeB = FocusNode();
        addTearDown(() {
          controllerB.dispose();
          focusNodeB.dispose();
        });

        await tester.pumpWidget(harness(controllerA, focusNodeA));
        // FormDataEditor disposes the old row controllers inside setState,
        // BEFORE the rebuild that hands this element the new instances.
        controllerA.dispose();
        focusNodeA.dispose();
        await tester.pumpWidget(harness(controllerB, focusNodeB));

        await tester.enterText(find.byType(TextField), '{{to');
        await tester.pumpAndSettle();

        expect(find.text('token'), findsOneWidget);
      },
    );

    testWidgets('an open menu closes when the controller is swapped', (
      tester,
    ) async {
      final controllerB = TextEditingController();
      final focusNodeB = FocusNode();
      addTearDown(() {
        controllerB.dispose();
        focusNodeB.dispose();
      });

      await tester.pumpWidget(harness(controller, focusNode));
      await tester.enterText(find.byType(TextField), '{{');
      await tester.pumpAndSettle();
      expect(find.text('baseUrl'), findsOneWidget);

      await tester.pumpWidget(harness(controllerB, focusNodeB));
      await tester.pump();

      expect(
        find.text('baseUrl'),
        findsNothing,
        reason:
            'the open menu belongs to the old field state — a controller '
            'swap must close it',
      );
    });

    testWidgets(
      'after a swap, the re-subscribed focusNode still closes the menu on '
      'focus loss',
      (tester) async {
        final controllerB = TextEditingController();
        final focusNodeB = FocusNode();
        addTearDown(() {
          controllerB.dispose();
          focusNodeB.dispose();
        });

        await tester.pumpWidget(harness(controller, focusNode));
        await tester.pumpWidget(harness(controllerB, focusNodeB));

        await tester.enterText(find.byType(TextField), '{{');
        await tester.pumpAndSettle();
        expect(find.text('baseUrl'), findsOneWidget);

        focusNodeB.unfocus();
        await tester.pumpAndSettle();

        expect(find.text('baseUrl'), findsNothing);
      },
    );
  });

  group('URL suggestion mode (B4)', () {
    List<String> urlSuggest(String text) => buildUrlSuggestions(
      query: text,
      historyUrls: const [
        'https://api.dev/users',
        'https://api.dev/orders',
        'https://api.dev/users/all',
      ],
      collectionUrls: const ['https://saved.dev/items'],
    );

    testWidgets('3+ typed chars with no {{ token open URL suggestions', (
      tester,
    ) async {
      await pump(tester, urlSuggestionsFor: urlSuggest);
      await tester.enterText(find.byType(TextField), 'api');
      await tester.pumpAndSettle();
      expect(find.text('https://api.dev/users'), findsOneWidget);
      expect(find.text('https://api.dev/orders'), findsOneWidget);
    });

    testWidgets('fewer than 3 chars keep the menu closed', (tester) async {
      await pump(tester, urlSuggestionsFor: urlSuggest);
      await tester.enterText(find.byType(TextField), 'ap');
      await tester.pumpAndSettle();
      expect(find.text('https://api.dev/users'), findsNothing);
    });

    testWidgets('variable mode wins while the caret is inside a {{ token', (
      tester,
    ) async {
      await pump(
        tester,
        urlSuggestionsFor: (_) => const ['https://api.dev/users'],
      );
      await tester.enterText(find.byType(TextField), '{{ba');
      await tester.pumpAndSettle();
      expect(find.text('baseUrl'), findsOneWidget);
      expect(find.text('https://api.dev/users'), findsNothing);
    });

    testWidgets(
      // FIX I4: plain Enter (no arrow-navigation) in URL mode must NOT
      // accept a suggestion — the _EnterAcceptIntent action must report
      // itself disabled so Flutter's Actions/Shortcuts leaves the key
      // event unconsumed (per _GatedAction's contract, exercised
      // identically by every other gated intent in this widget; the
      // engine-level "does it then reach onSubmitted" hop is untestable
      // via sendKeyEvent — see EditableText.onSubmitted's own testing
      // note — so this asserts the proxy the widget actually controls:
      // no accept happened, the menu is still open). Regression guard for
      // the reviewer's exact trap: typing a URL that happens to prefix
      // another history entry must not have it silently rewritten.
      'Enter with no arrow-navigation does not accept — text and menu '
      'unchanged',
      (tester) async {
        await pump(tester, urlSuggestionsFor: urlSuggest);
        await tester.enterText(find.byType(TextField), 'api');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(
          controller.text,
          'api',
          reason: 'an unnavigated Enter must not rewrite the field',
        );
        expect(
          find.text('https://api.dev/users'),
          findsOneWidget,
          reason: 'the menu must still be open — Enter was not consumed',
        );
      },
    );

    testWidgets(
      'ArrowDown then Enter picks the second URL and onAccepted fires — '
      'FIX I4 (navigated Enter still accepts)',
      (tester) async {
        String? accepted;
        await tester.pumpWidget(
          MaterialApp(
            theme: brutalistTheme(Brightness.light),
            home: Scaffold(
              body: VariableAutocomplete(
                controller: controller,
                focusNode: focusNode,
                suggestionsFor: _suggest,
                urlSuggestionsFor: urlSuggest,
                onAccepted: (value) => accepted = value,
                child: TextField(controller: controller, focusNode: focusNode),
              ),
            ),
          ),
        );
        await tester.enterText(find.byType(TextField), 'api');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(controller.text, 'https://api.dev/orders');
        expect(accepted, 'https://api.dev/orders');
      },
    );

    testWidgets(
      'Tab still accepts a URL suggestion with no navigation required — '
      'only Enter is gated (FIX I4)',
      (tester) async {
        await pump(tester, urlSuggestionsFor: urlSuggest);
        await tester.enterText(find.byType(TextField), 'api');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();

        expect(controller.text, 'https://api.dev/users');
      },
    );

    testWidgets('tapping a URL row accepts it', (tester) async {
      await pump(tester, urlSuggestionsFor: urlSuggest);
      await tester.enterText(find.byType(TextField), 'saved');
      await tester.pumpAndSettle();
      await tester.tap(find.text('https://saved.dev/items'));
      await tester.pumpAndSettle();
      expect(controller.text, 'https://saved.dev/items');
    });

    testWidgets(
      'Escape closes URL mode and stays closed until the text changes',
      (tester) async {
        await pump(tester, urlSuggestionsFor: urlSuggest);
        await tester.enterText(find.byType(TextField), 'api');
        await tester.pumpAndSettle();
        expect(find.text('https://api.dev/users'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('https://api.dev/users'), findsNothing);

        await tester.enterText(find.byType(TextField), 'api.');
        await tester.pumpAndSettle();
        expect(find.text('https://api.dev/users'), findsOneWidget);
      },
    );

    testWidgets(
      'dual mode: accepting a {{variable}} whose result matches a URL '
      'candidate does not reopen URL mode; a real text change re-enables '
      'it (regression)',
      (tester) async {
        // Realistic dual-mode config (the URL bar wires both callbacks):
        // one history URL is itself a {{var}} template, so the text left
        // behind by accepting the variable suggestion is a substring of it.
        List<String> dualModeUrlSuggest(String text) => buildUrlSuggestions(
          query: text,
          historyUrls: const ['{{baseUrl}}/users'],
          collectionUrls: const [],
        );

        await pump(tester, urlSuggestionsFor: dualModeUrlSuggest);
        await tester.enterText(find.byType(TextField), '{{');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(controller.text, '{{baseUrl}}');
        expect(
          find.text('{{baseUrl}}/users'),
          findsNothing,
          reason:
              'accepting a variable suggestion must not instantly reopen '
              'URL mode even though the resulting text matches a history '
              'URL — the latch must be pre-synced the same way as '
              '_acceptUrlAt',
        );

        // A genuine subsequent text change clears the latch — URL mode can
        // reopen normally.
        await tester.enterText(find.byType(TextField), '{{baseUrl}}/');
        await tester.pumpAndSettle();
        expect(find.text('{{baseUrl}}/users'), findsOneWidget);
      },
    );
  });
}
