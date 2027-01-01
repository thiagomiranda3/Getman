import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/key_value_list_editor.dart';
import 'package:getman/core/utils/layered_variable_context.dart';

const _mapEquality = MapEquality<String, String>();
const _stringListEquality = ListEquality<String>();

/// Order-SIGNIFICANT map equality mirroring the production map hosts'
/// `_orderedHeadersEqual` / `_orderedVariablesEqual` — a pure reorder must
/// compare unequal so the editor's didUpdateWidget rebuild path runs.
bool _orderedMapEquals(Map<String, String> a, Map<String, String> b) =>
    _mapEquality.equals(a, b) &&
    _stringListEquality.equals(a.keys.toList(), b.keys.toList());

/// Harness that echoes every emission back into the editor, mimicking the
/// BLoC round-trip the real editors live in.
class _EchoHarness extends StatefulWidget {
  const new({
    required this.initial,
    super.key,
    this.onEmit,
    this.variables,
    this.recentValues,
  });
  final List<String> Function(String)? recentValues;
  final LayeredVariableContext? variables;
  final Map<String, String> initial;
  final void Function(Map<String, String>)? onEmit;

  @override
  State<_EchoHarness> createState() => _EchoHarnessState();
}

class _EchoHarnessState extends State<_EchoHarness> {
  late Map<String, String> items = widget.initial;

  void replace(Map<String, String> next) => setState(() => items = next);

  @override
  Widget build(BuildContext context) {
    return KeyValueListEditor<Map<String, String>>(
      items: items,
      fieldPrefix: 'kv',
      variableContext: widget.variables,
      recentValues: widget.recentValues,
      decode: (map) => [for (final e in map.entries) (e.key, e.value)],
      encode: (rows) => {
        for (final (key, value) in rows)
          if (key.isNotEmpty) key: value,
      },
      equals: _mapEquality.equals,
      onChanged: (map) {
        widget.onEmit?.call(map);
        setState(() => items = map);
      },
    );
  }
}

void main() {
  _rowEditingTests();
  _rowContinuityTests();
  _rowActionTests();
  _heldActionTests();
  _additionRowTests();
  _clearedKeyTests();
  _duplicateKeyTests();
  _layoutTests();
}

Future<void> _pump(WidgetTester tester, Widget child) {
  return tester.pumpWidget(
    MaterialApp(
      theme: brutalistTheme(Brightness.light),
      home: Scaffold(body: child),
    ),
  );
}

Finder _keyFieldAt(int index) =>
    find.widgetWithText(TextField, 'KEY').at(index);

Future<void> _dragHandleBy(
  WidgetTester tester,
  Finder handle,
  double dy,
) async {
  final gesture = await tester.startGesture(tester.getCenter(handle));
  await tester.pump(const Duration(milliseconds: 20));
  await gesture.moveBy(Offset(0, dy / 2));
  await tester.pump(const Duration(milliseconds: 20));
  await gesture.moveBy(Offset(0, dy / 2));
  await tester.pump(const Duration(milliseconds: 20));
  await gesture.up();
  await tester.pumpAndSettle();
}

String _keyTextAt(WidgetTester tester, int index) => tester
    .widget<TextField>(
      find.descendant(
        of: find.byKey(ValueKey('kv_key_$index')),
        matching: find.byType(TextField),
      ),
    )
    .controller!
    .text;

String _valTextAt(WidgetTester tester, int index) => tester
    .widget<TextField>(
      find.descendant(
        of: find.byKey(ValueKey('kv_val_$index')),
        matching: find.byType(TextField),
      ),
    )
    .controller!
    .text;

void _rowContinuityTests() {
  testWidgets('row visibility before accepting a suggestion after scrolling', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(850, 325);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await _pump(
      tester,
      _EchoHarness(
        initial: {for (var i = 0; i < 18; i++) 'Header-$i': 'value'},
        variables: LayeredVariableContext(
          environmentVariables: {
            for (var i = 0; i < 25; i++) 'env$i': 'example',
          },
          environmentName: 'Development',
        ),
      ),
    );
    final target = find.descendant(
      of: find.byKey(const ValueKey('kv_val_7')),
      matching: find.byType(TextField),
    );
    final parent = Scrollable.of(
      tester.element(find.byKey(const ValueKey('kv_val_0'))),
      axis: Axis.vertical,
    ).position..jumpTo(180);
    await tester.pump();
    await Scrollable.ensureVisible(tester.element(target), alignment: 1);
    await tester.pump();
    await tester.enterText(target, '{{env');
    await tester.pump();
    final focus = tester.widget<TextField>(target).focusNode!;
    final first = find.text('env0');
    expect(first.hitTestable(), findsOneWidget);
    expect(tester.getRect(first).bottom, lessThan(tester.getRect(target).top));
    expect(focus.hasPrimaryFocus, isTrue);
    parent.jumpTo(parent.pixels + tester.getTopLeft(target).dy - 10);
    await tester.pump();
    expect(first.hitTestable(), findsOneWidget);
    expect(
      tester.getRect(first).top,
      greaterThan(tester.getRect(target).bottom),
    );
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.tap(first, kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(_valTextAt(tester, 7), '{{env0}}');
    expect(focus.hasPrimaryFocus, isTrue);
  });

  group('editing across external row changes', () {
    const draft = TextEditingValue(
      text: 'edição',
      selection: TextSelection(baseOffset: 5, extentOffset: 3),
      composing: TextRange(start: 3, end: 5),
    );

    Finder value(int i) => find.descendant(
      of: find.byKey(ValueKey('kv_val_$i')),
      matching: find.byType(TextField),
    );

    Future<_EchoHarnessState> editRow(WidgetTester tester, int i) async {
      final key = GlobalKey<_EchoHarnessState>();
      await _pump(
        tester,
        _EchoHarness(key: key, initial: const {'a': 'first', 'b': 'second'}),
      );
      await tester.showKeyboard(value(i));
      tester.testTextInput.updateEditingValue(draft);
      await tester.pump();
      return key.currentState!;
    }

    void expectActiveValue(WidgetTester tester, int i) {
      final field = tester.widget<TextField>(value(i));
      expect(field.controller!.value, draft);
      expect(field.focusNode!.hasPrimaryFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(tester.takeException(), isNull);
    }

    testWidgets('updating a sibling keeps focus and the IME range', (
      tester,
    ) async {
      final host = await editRow(tester, 1);
      host.replace({'a': 'changed', 'b': draft.text});
      await tester.pump();
      expect(_valTextAt(tester, 0), 'changed');
      expectActiveValue(tester, 1);
    });

    testWidgets('adding a sibling keeps the value typed before its key', (
      tester,
    ) async {
      final host = await editRow(tester, 2);
      host.replace({'a': 'first', 'b': 'second', 'c': 'third'});
      await tester.pump();
      expect(_keyTextAt(tester, 2), 'c');
      expect(_keyTextAt(tester, 3), isEmpty);
      expectActiveValue(tester, 3);
      await tester.enterText(_keyFieldAt(3), 'new');
      await tester.pump();
      expect(host.items['new'], draft.text);
      expect(_keyTextAt(tester, 4), isEmpty);
    });

    testWidgets('cleared key keeps focus and the value being composed', (
      tester,
    ) async {
      final host = await editRow(tester, 1);
      await tester.enterText(_keyFieldAt(1), '');
      await tester.pump();
      await tester.showKeyboard(value(1));
      tester.testTextInput.updateEditingValue(draft);
      await tester.pump();
      host.replace({'a': 'changed', 'c': 'third'});
      await tester.pump();
      expect(_keyTextAt(tester, 1), isEmpty);
      expectActiveValue(tester, 1);
      expect(_keyTextAt(tester, 2), 'c');
      expect(host.items.keys, ['a', 'c']);
    });

    testWidgets('focus follows the same value after a sibling is removed', (
      tester,
    ) async {
      final host = await editRow(tester, 1);
      host.replace({'b': draft.text});
      await tester.pump();
      expect(_keyTextAt(tester, 0), 'b');
      expectActiveValue(tester, 0);
      await tester.enterText(value(0), 'edited');
      await tester.pump();
      expect(host.items, {'b': 'edited'});
    });

    testWidgets('a focused empty draft can receive the next keystroke', (
      tester,
    ) async {
      final key = GlobalKey<_EchoHarnessState>();
      await _pump(tester, _EchoHarness(key: key, initial: const {}));
      await tester.showKeyboard(_keyFieldAt(0));
      await tester.pump();
      key.currentState!.replace({'inserted': 'by the host'});
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText('new-key');
      await tester.pump();
      expect(_keyTextAt(tester, 0), 'inserted');
      expect(_keyTextAt(tester, 1), 'new-key');
      expect(_keyTextAt(tester, 2), isEmpty);
    });

    testWidgets('reflow during input preserves the composing editor', (
      tester,
    ) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(960, 750);
      await editRow(tester, 1);
      for (final width in [380.0, 850.0, 400.0]) {
        tester.view.physicalSize = Size(width, 750);
        await tester.pump();
        expectActiveValue(tester, 1);
      }
    });

    testWidgets('variable-aware values retain the live editable when moved', (
      tester,
    ) async {
      final key = GlobalKey<_EchoHarnessState>();
      await _pump(
        tester,
        _EchoHarness(
          key: key,
          initial: const {'a': 'first', 'b': '{{baseUrl}}'},
          variables: const LayeredVariableContext(
            environmentVariables: {'baseUrl': 'https://example.test'},
            environmentName: 'Dev',
          ),
        ),
      );
      Finder editable(int i) =>
          find.descendant(of: value(i), matching: find.byType(EditableText));
      await tester.showKeyboard(value(1));
      tester.testTextInput.updateEditingValue(draft);
      await tester.pump();
      final before = tester.state<EditableTextState>(editable(1));
      key.currentState!.replace({'b': draft.text});
      await tester.pump();
      expect(tester.state<EditableTextState>(editable(0)), same(before));
      expectActiveValue(tester, 0);
    });

    testWidgets('replacing the active value does not restore stale text', (
      tester,
    ) async {
      final host = await editRow(tester, 1);
      host.replace({'a': 'first', 'b': 'replacement'});
      await tester.pump();
      final field = tester.widget<TextField>(value(1));
      expect(field.controller!.text, 'replacement');
      expect(field.controller!.value.composing.isValid, isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}

void _rowEditingTests() {
  testWidgets('row hover leaves the key and value widgets intact', (
    tester,
  ) async {
    await _pump(tester, const _EchoHarness(initial: {'Accept': 'json'}));
    final key = _keyFieldAt(0);
    final value = find.widgetWithText(TextField, 'VALUE').first;
    final oldKey = tester.widget<TextField>(key);
    final oldValue = tester.widget<TextField>(value);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(700, 500));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(key));
    await tester.pump();
    expect(tester.widget<TextField>(key), same(oldKey));
    expect(tester.widget<TextField>(value), same(oldValue));
    await tester.pumpAndSettle();
  });
  testWidgets('renders one row per item plus a trailing empty row', (
    tester,
  ) async {
    await _pump(tester, const _EchoHarness(initial: {'Accept': '*/*'}));

    expect(find.widgetWithText(TextField, 'KEY'), findsNWidgets(2));
    expect(find.text('Accept'), findsOneWidget);
  });

  testWidgets(
    'typing a key into the trailing row emits it and grows a new trailing row',
    (tester) async {
      final emissions = <Map<String, String>>[];
      await _pump(
        tester,
        _EchoHarness(initial: const {}, onEmit: emissions.add),
      );

      await tester.enterText(_keyFieldAt(0), 'X-Token');
      await tester.pump();

      expect(emissions.last, {'X-Token': ''});
      expect(find.widgetWithText(TextField, 'KEY'), findsNWidgets(2));
    },
  );

  testWidgets('deleting a row emits without it and never leaves zero rows', (
    tester,
  ) async {
    final emissions = <Map<String, String>>[];
    await _pump(
      tester,
      _EchoHarness(initial: const {'Accept': '*/*'}, onEmit: emissions.add),
    );

    await tester.tap(find.byIcon(Icons.delete_outline).first);
    await tester.pump();
    expect(emissions.last, isEmpty);
    expect(find.widgetWithText(TextField, 'KEY'), findsOneWidget);

    // The last remaining row is for entry and has no delete action.
    expect(find.byIcon(Icons.delete_outline), findsNothing);
  });

  testWidgets(
    'deleting a trailing value-only draft (with a non-empty row remaining) '
    'still leaves an "add new row" affordance',
    (tester) async {
      // A2: clearing a draft must leave an insertion row.
      await _pump(tester, const _EchoHarness(initial: {'a': '1'}));

      // Two rows: 'a' and the trailing blank.
      expect(find.widgetWithText(TextField, 'KEY'), findsNWidgets(2));

      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('kv_val_1')), 'draft');
      await tester.pump();
      expect(find.byIcon(Icons.delete_outline), findsNWidgets(2));
      await tester.tap(find.byIcon(Icons.delete_outline).last);
      await tester.pump();

      // The remaining 'a' row's key is non-empty, so a fresh blank row must
      // have been re-added — the count should still be 2 (a + new blank),
      // not 1.
      expect(
        find.widgetWithText(TextField, 'KEY'),
        findsNWidgets(2),
        reason:
            'a blank trailing row must survive so the user can still '
            'add a new entry',
      );
      expect(find.text('a'), findsOneWidget);
    },
  );

  testWidgets(
    'echoes of its own emission do not rebuild the text controllers',
    (tester) async {
      await _pump(tester, const _EchoHarness(initial: {}));

      final controllerBefore = tester
          .widget<TextField>(_keyFieldAt(0))
          .controller;
      await tester.enterText(_keyFieldAt(0), 'X-Token');
      await tester.pump(); // echo round-trip via the harness setState

      final controllerAfter = tester
          .widget<TextField>(_keyFieldAt(0))
          .controller;
      expect(
        identical(controllerBefore, controllerAfter),
        isTrue,
        reason: 'an echo rebuild would destroy focus and half-typed state',
      );
      expect(find.text('X-Token'), findsOneWidget);
    },
  );

  testWidgets('a genuinely external change rebuilds the rows', (tester) async {
    final key = GlobalKey<_EchoHarnessState>();
    await _pump(tester, _EchoHarness(key: key, initial: const {}));

    key.currentState!.replace({'Authorization': 'Bearer x'});
    await tester.pump();

    expect(find.text('Authorization'), findsOneWidget);
    expect(find.text('Bearer x'), findsOneWidget);
  });

  group('secret keys', () {
    testWidgets(
      'no lock toggle when secretKeys is null (params/headers mode)',
      (tester) async {
        await _pump(tester, const _EchoHarness(initial: {'Accept': '*/*'}));
        expect(find.byIcon(Icons.lock_open_outlined), findsNothing);
        expect(find.byIcon(Icons.lock_outline), findsNothing);
      },
    );

    testWidgets(
      'a secret variable obscures its value and offers a reveal toggle',
      (tester) async {
        await _pump(
          tester,
          const _SecretHarness(
            initialVars: {'TOKEN': 'abc123'},
            initialSecrets: {'TOKEN'},
          ),
        );

        bool anyObscured() => tester
            .widgetList<TextField>(find.byType(TextField))
            .any((f) => f.obscureText);

        expect(anyObscured(), isTrue);
        expect(find.byIcon(Icons.visibility), findsOneWidget);
        expect(find.byIcon(Icons.lock_outline), findsOneWidget);

        await tester.tap(find.byIcon(Icons.visibility));
        await tester.pump();

        expect(
          anyObscured(),
          isFalse,
          reason: 'reveal toggle un-obscures the value',
        );
        expect(find.byIcon(Icons.visibility_off), findsOneWidget);
      },
    );

    testWidgets(
      're-marking a previously-revealed variable secret re-obscures it',
      (tester) async {
        await _pump(
          tester,
          const _SecretHarness(
            initialVars: {'TOKEN': 'abc123'},
            initialSecrets: {'TOKEN'},
          ),
        );

        bool anyObscured() => tester
            .widgetList<TextField>(find.byType(TextField))
            .any((f) => f.obscureText);

        // Reveal the secret value.
        await tester.tap(find.byIcon(Icons.visibility));
        await tester.pump();
        expect(anyObscured(), isFalse);

        // Unmark secret (lock -> open), then mark it secret again.
        await tester.tap(find.byIcon(Icons.lock_outline));
        await tester.pump();
        await tester.tap(find.byIcon(Icons.lock_open_outlined).first);
        await tester.pump();

        // The re-marked secret must start obscured, not inherit the stale
        // reveal.
        expect(anyObscured(), isTrue);
      },
    );

    testWidgets('two locks before the next frame both stay set', (
      tester,
    ) async {
      final updates = <Set<String>>[];
      await _pump(
        tester,
        _SecretHarness(
          initialVars: const {'A': 'a', 'B': 'b'},
          initialSecrets: const {},
          onSecrets: updates.add,
        ),
      );
      final buttons = find.byIcon(Icons.lock_open_outlined);
      await tester.tap(buttons.at(0));
      await tester.tap(buttons.at(1));
      await tester.pump();
      expect(updates, [
        {'A'},
        {'A', 'B'},
      ]);
      expect(find.byIcon(Icons.lock_outline), findsNWidgets(2));
    });

    testWidgets('tapping the lock reports the new secret set', (tester) async {
      Set<String>? reported;
      await _pump(
        tester,
        _SecretHarness(
          initialVars: const {'TOKEN': 'abc'},
          initialSecrets: const {},
          onSecrets: (s) => reported = s,
        ),
      );

      // Only the named row shows an open lock.
      await tester.tap(find.byIcon(Icons.lock_open_outlined).first);
      await tester.pump();

      expect(reported, {'TOKEN'});
    });
  });

  testWidgets('value field shows {{var}} autocomplete when a '
      'variableContext is provided', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: KeyValueListEditor<Map<String, String>>(
            items: const <String, String>{},
            decode: (map) => [for (final e in map.entries) (e.key, e.value)],
            encode: (rows) => {
              for (final (key, value) in rows)
                if (key.isNotEmpty) key: value,
            },
            equals: const MapEquality<String, String>().equals,
            variableContext: const LayeredVariableContext(
              environmentVariables: {'baseUrl': 'https://x', 'token': 't'},
              environmentName: 'Dev',
            ),
            onChanged: (_) {},
          ),
        ),
      ),
    );

    // First (empty) row's value field.
    await tester.enterText(find.widgetWithText(TextField, 'VALUE').first, '{{');
    await tester.pumpAndSettle();
    expect(find.text('baseUrl'), findsOneWidget);
    expect(find.text('token'), findsOneWidget);
  });

  testWidgets('accepting a {{var}} suggestion persists via onChanged '
      '(programmatic accept skips TextField.onChanged)', (tester) async {
    Map<String, String>? emitted;

    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: KeyValueListEditor<Map<String, String>>(
            items: const <String, String>{'X': ''},
            decode: (map) => [for (final e in map.entries) (e.key, e.value)],
            encode: (rows) => {
              for (final (key, value) in rows)
                if (key.isNotEmpty) key: value,
            },
            equals: const MapEquality<String, String>().equals,
            variableContext: const LayeredVariableContext(
              environmentVariables: {'baseUrl': 'https://x'},
              environmentName: 'Dev',
            ),
            onChanged: (map) => emitted = map,
          ),
        ),
      ),
    );

    // The row for key 'X' is the first VALUE field (index 0).
    await tester.enterText(find.widgetWithText(TextField, 'VALUE').first, '{{');
    await tester.pumpAndSettle();
    expect(find.text('baseUrl'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(
      emitted,
      {'X': '{{baseUrl}}'},
      reason:
          'accepting a suggestion must emit via onChanged (onAccepted path)',
    );
  });
}

Iterable<bool> _dragStates(WidgetTester tester) => tester
    .widgetList<ReorderableDragStartListener>(
      find.byType(ReorderableDragStartListener),
    )
    .map((handle) => handle.enabled);

Iterable<bool> _duplicateStates(WidgetTester tester) => tester
    .widgetList<IconButton>(find.widgetWithIcon(IconButton, Icons.content_copy))
    .map((button) => button.onPressed != null);

void _heldActionTests() {
  // A pointer outside a field can disconnect the web keyboard on down.
  // Target the original input client directly, as a late platform edit
  // or autofill does. Keep the real gesture active until after the edit.
  void deliver(WidgetTester tester, Finder field, String text) {
    final input = find.descendant(
      of: field,
      matching: find.byType(EditableText),
    );
    tester
        .state<EditableTextState>(input)
        .updateEditingValue(
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          ),
        );
  }

  group('actions held while typing', () {
    testWidgets('recent values do not override a later edit', (tester) async {
      await _pump(
        tester,
        _EchoHarness(initial: const {'page': '1'}, recentValues: (_) => ['12']),
      );
      final value = find.widgetWithText(TextField, 'VALUE').first;
      final button = find.byTooltip('Recent values');
      await tester.tap(value);
      await tester.pump();
      final press = await tester.startGesture(tester.getCenter(button));
      tester.testTextInput.enterText('2');
      await press.up();
      await tester.pumpAndSettle();
      expect(find.text('12'), findsNothing);
      expect(_valTextAt(tester, 0), '2');

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('12'), findsOneWidget);
      // Deliver the edit that was pending when the menu took focus.
      await tester.enterText(value, '3');
      await tester.pump();
      await tester.tap(find.text('12').hitTestable());
      await tester.pumpAndSettle();
      expect(_valTextAt(tester, 0), '3');

      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('12').hitTestable());
      await tester.pumpAndSettle();
      expect(_valTextAt(tester, 0), '12');
    });

    testWidgets('a held delete cannot discard text entered during the press', (
      tester,
    ) async {
      await _pump(
        tester,
        const _ReorderDuplicateHarness(initial: {}, disabledKeys: {}),
      );
      final value = find.widgetWithText(TextField, 'VALUE').first;
      await tester.enterText(value, 'draft');
      await tester.pump();
      final button = find.byIcon(Icons.delete_outline).first;
      final press = await tester.startGesture(tester.getCenter(button));
      deliver(tester, value, 'revision');
      await tester.pump();
      await press.up();
      await tester.pump();
      expect(_valTextAt(tester, 0), 'revision');
      await tester.tap(button);
      await tester.pump();
      expect(_valTextAt(tester, 0), '');
      expect(find.text('revision'), findsNothing);
    });

    testWidgets('a held reveal cannot show a renamed secret', (tester) async {
      await _pump(
        tester,
        const _SecretHarness(
          initialVars: {'A': 'example'},
          initialSecrets: {'A'},
        ),
      );
      await tester.tap(_keyFieldAt(0));
      await tester.pump();
      final reveal = find.byIcon(Icons.visibility);
      final press = await tester.startGesture(tester.getCenter(reveal));
      tester.testTextInput.enterText('B');
      await tester.pump();
      await press.up();
      await tester.pump();
      expect(find.text('B'), findsOneWidget);
      expect(reveal, findsOneWidget);
      expect(find.byIcon(Icons.visibility_off), findsNothing);
    });

    for (final toggle in [true, false]) {
      testWidgets(
        'a held ${toggle ? "checkbox" : "duplicate"} cannot target new text',
        (tester) async {
          final copies = <int>[];
          await _pump(
            tester,
            _ReorderDuplicateHarness(
              initial: const {'a': '1'},
              disabledKeys: const {},
              onDuplicateCalls: copies,
            ),
          );
          await tester.tap(_keyFieldAt(0));
          await tester.pump();
          final action = toggle
              ? find.byType(Checkbox).first
              : find.byIcon(Icons.content_copy).first;
          final press = await tester.startGesture(tester.getCenter(action));
          deliver(tester, _keyFieldAt(0), 'b');
          await press.up();
          await tester.pump();
          expect(_keyTextAt(tester, 0), 'b');
          expect(
            tester.widget<Checkbox>(find.byType(Checkbox).first).value,
            isTrue,
          );
          expect(copies, isEmpty);

          await tester.tap(action);
          await tester.pump();
          expect(
            tester.widget<Checkbox>(find.byType(Checkbox).first).value,
            !toggle,
          );
          expect(copies, toggle ? <int>[] : [0]);
        },
      );
    }

    testWidgets('moving the caret leaves a held lock usable', (tester) async {
      await _pump(
        tester,
        const _SecretHarness(
          initialVars: {'AB': 'example'},
          initialSecrets: {},
        ),
      );
      await tester.tap(_keyFieldAt(0));
      await tester.pump();
      final press = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.lock_open_outlined).first),
      );
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'AB',
          selection: TextSelection.collapsed(offset: 1),
        ),
      );
      await press.up();
      await tester.pump();
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    });
  });
}

void _additionRowTests() {
  group('addition row', () {
    const empty = _ReorderDuplicateHarness(initial: {}, disabledKeys: {});

    for (final width in [390.0, 920.0]) {
      testWidgets('Tab keeps a named key and its value together ($width)', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 800);
        tester.platformDispatcher.textScaleFactorTestValue = 1.8;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pump(tester, empty);
        final key = _keyFieldAt(0);
        final value = find.widgetWithText(TextField, 'VALUE').first;
        await tester.enterText(key, 'name');
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(
          tester.widget<TextField>(value).focusNode!.hasPrimaryFocus,
          isTrue,
        );
        tester.testTextInput.enterText('São');
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(
          tester.widget<TextField>(key).focusNode!.hasPrimaryFocus,
          isTrue,
        );
        expect(_keyTextAt(tester, 0), 'name');
        expect(_valTextAt(tester, 0), 'São');
        await tester.pumpAndSettle();
      });

      testWidgets('reserves aligned fields through typing ($width)', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 800);
        addTearDown(tester.view.reset);
        await _pump(tester, empty);
        final key = _keyFieldAt(0);
        final value = find.widgetWithText(TextField, 'VALUE').first;
        final before = [tester.getRect(key), tester.getRect(value)];
        expect(find.byType(Checkbox), findsNothing);
        expect(find.byType(IconButton), findsNothing);
        expect(find.byIcon(Icons.drag_indicator), findsNothing);

        await tester.tap(key);
        await tester.pump();
        final input = tester.widget<TextField>(key);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(tester.widget<TextField>(value).focusNode!.hasFocus, isTrue);
        await tester.enterText(value, 'value first');
        await tester.pump();
        expect(find.byType(IconButton), findsOneWidget);
        expect(find.byIcon(Icons.delete_outline).hitTestable(), findsOneWidget);
        expect([tester.getRect(key), tester.getRect(value)], before);

        await tester.enterText(key, 'name');
        await tester.pump();
        expect(tester.widget<TextField>(key).focusNode, same(input.focusNode));
        expect(input.focusNode!.hasFocus, isTrue);
        expect(tester.testTextInput.hasAnyClients, isTrue);
        expect(_valTextAt(tester, 0), 'value first');
        expect(_duplicateStates(tester), [true]);
        expect(_dragStates(tester), [true]);
        expect(find.byType(Checkbox), findsOneWidget);
        expect([tester.getRect(key), tester.getRect(value)], before);
        expect(tester.getRect(_keyFieldAt(1)).width, before.first.width);
        await tester.pumpAndSettle();
      });
    }

    testWidgets('key-first input keeps its IME and focus while growing', (
      tester,
    ) async {
      await _pump(tester, empty);
      final key = _keyFieldAt(0);
      await tester.showKeyboard(key);
      await tester.pump();
      final before = tester.widget<TextField>(key);
      const composing = TextEditingValue(
        text: 'ação',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 1, end: 4),
      );
      tester.testTextInput.updateEditingValue(composing);
      await tester.pump();
      final active = tester.widget<TextField>(key);
      expect(active.focusNode, same(before.focusNode));
      expect(active.focusNode!.hasPrimaryFocus, isTrue);
      expect(active.controller!.value, composing);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.byType(Checkbox), findsOneWidget);
      tester.testTextInput.enterText('nova');
      await tester.pump();
      expect(_keyTextAt(tester, 0), 'nova');
      expect(_keyTextAt(tester, 1), isEmpty);
    });

    testWidgets('keeps the keyboard on the last row of a scrolling list', (
      tester,
    ) async {
      await _pump(
        tester,
        _ReorderDuplicateHarness(
          initial: {for (var i = 0; i < 40; i++) 'key$i': 'value'},
        ),
      );
      final insertion = find.byKey(const ValueKey('kv_key_40'));
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(insertion.hitTestable(), findsOneWidget);
      await tester.tap(insertion);
      await tester.pump();
      tester.testTextInput.enterText('X');
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText('X-Next');
      await tester.pumpAndSettle();
      expect(_keyTextAt(tester, 40), 'X-Next');
      expect(insertion.hitTestable(), findsOneWidget);
    });

    testWidgets('the insertion fields cannot be moved', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(
        tester,
        const _ReorderDuplicateHarness(initial: {'a': '1', 'b': '2'}),
      );
      bool hasMoves(int row) => tester
          .widgetList<Semantics>(
            find.ancestor(
              of: _keyFieldAt(row),
              matching: find.byType(Semantics),
            ),
          )
          .any((s) => s.properties.customSemanticsActions?.isNotEmpty ?? false);
      expect(hasMoves(0), isTrue);
      final list = tester.widget<ReorderableListView>(
        find.byType(ReorderableListView),
      );
      if (kIsWeb) {
        // Flutter web keeps the DOM input under the same parent. Browser
        // keyboard tests in launch_test.cjs exercise the first keystroke.
        expect(list.footer, isNull);
        expect(list.itemCount, 3);
      } else {
        expect(hasMoves(2), isFalse);
        expect(list.footer, isNotNull);
      }
      list.onReorderItem!(2, 0);
      await tester.pump();
      expect(_keyTextAt(tester, 0), 'a');
      expect(_keyTextAt(tester, 1), 'b');
      expect(_keyTextAt(tester, 2), isEmpty);
      semantics.dispose();
    });

    testWidgets('a cleared name cannot park or copy its local value', (
      tester,
    ) async {
      await _pump(
        tester,
        const _ToggleHarness(
          initial: {'a': '1', 'b': '2'},
          initiallyDisabled: {},
          readOnlyWhenDisabled: true,
        ),
      );
      await tester.enterText(_keyFieldAt(0), '');
      await tester.pump();
      final box = find.byType(Checkbox).first;
      await tester.tap(box);
      await tester.pump();
      expect(tester.widget<Checkbox>(box).onChanged, isNull);
      expect(tester.widget<Checkbox>(box).value, isTrue);
      expect(find.text('1').hitTestable(), findsOneWidget);
      await tester.enterText(_keyFieldAt(0), 'back');
      await tester.pump();
      expect(tester.widget<Checkbox>(box).onChanged, isNotNull);
    });

    testWidgets('only named and unambiguous headers can be copied', (
      tester,
    ) async {
      final copies = <int>[];
      await _pump(
        tester,
        _ReorderDuplicateHarness(
          initial: const {'a': '1', 'b': '2', 'c': '3'},
          onDuplicateCalls: copies,
        ),
      );
      await tester.enterText(_keyFieldAt(1), '');
      await tester.pump();
      final clearedCanCopy = _duplicateStates(tester).elementAt(1);
      await tester.enterText(_keyFieldAt(1), 'a');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.content_copy).first);
      await tester.pump();
      expect(copies, isEmpty);
      expect(clearedCanCopy, isFalse);
      expect(_duplicateStates(tester), [false, false, true]);
      expect(_valTextAt(tester, 0), '1');
      expect(_valTextAt(tester, 1), '2');
      await tester.enterText(_keyFieldAt(1), 'b');
      await tester.pump();
      expect(_duplicateStates(tester), [true, true, true]);
    });

    testWidgets('Tab reaches Delete only when there is a draft to remove', (
      tester,
    ) async {
      await _pump(tester, empty);
      final value = find.widgetWithText(TextField, 'VALUE').first;
      await tester.enterText(value, 'draft');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(_valTextAt(tester, 0), isEmpty);
      expect(find.byIcon(Icons.delete_outline), findsNothing);
    });

    testWidgets('a press in a reserved slot cannot delete a new row', (
      tester,
    ) async {
      await _pump(
        tester,
        const _ReorderDuplicateHarness(initial: {'a': '1'}, disabledKeys: {}),
      );
      final key = _keyFieldAt(1);
      await tester.tap(key);
      await tester.pump();
      final offset = tester.getCenter(key) - tester.getCenter(_keyFieldAt(0));
      final slot =
          tester.getCenter(find.byIcon(Icons.delete_outline).first) + offset;
      // Hovering the slot must not advertise Delete before a row exists.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: slot);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byTooltip('DELETE'), findsOneWidget);
      expect(find.text('DELETE'), findsNothing);
      await mouse.removePointer();

      final press = await tester.startGesture(slot);
      // Chrome blurs the field on down. Deliver a late platform edit to
      // the original editable even if it is no longer the active client.
      tester
          .state<EditableTextState>(
            find.descendant(of: key, matching: find.byType(EditableText)),
          )
          .updateEditingValue(
            const TextEditingValue(
              text: 'new',
              selection: TextSelection.collapsed(offset: 3),
            ),
          );
      await tester.pump();
      expect(tester.getCenter(find.byIcon(Icons.delete_outline).at(1)), slot);
      await press.up();
      await tester.pump();
      expect(_keyTextAt(tester, 1), 'new');
    });

    testWidgets('the empty variable row never offers a dead lock or delete', (
      tester,
    ) async {
      await _pump(
        tester,
        const _SecretHarness(initialVars: {}, initialSecrets: {}),
      );
      expect(find.byType(IconButton), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextField, 'VALUE').first,
        'draft',
      );
      await tester.pump();
      expect(find.byType(IconButton), findsOneWidget);
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pump();
      expect(find.byType(IconButton), findsNothing);
      await tester.enterText(_keyFieldAt(0), 'TOKEN');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.lock_open_outlined));
      await tester.pump();
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    });
  });
}

void _rowActionTests() {
  group('per-row enable checkbox (B1)', () {
    testWidgets('no checkbox column when rowEnabled/onToggleEnabled are null', (
      tester,
    ) async {
      await _pump(tester, const _EchoHarness(initial: {'Accept': '*/*'}));
      expect(find.byType(Checkbox), findsNothing);
    });

    testWidgets('the trailing blank row reserves the checkbox space', (
      tester,
    ) async {
      await _pump(
        tester,
        const _ToggleHarness(
          initial: {'A': '1', 'B': '2'},
          initiallyDisabled: {},
        ),
      );
      expect(find.widgetWithText(TextField, 'KEY'), findsNWidgets(3));
      expect(find.byType(Checkbox), findsNWidgets(2));
      expect(
        tester.getRect(_keyFieldAt(2)).left,
        tester.getRect(_keyFieldAt(1)).left,
      );
    });

    testWidgets('toggling reports index, key, value and the new state', (
      tester,
    ) async {
      (int, String, String, bool)? reported;
      await _pump(
        tester,
        _ToggleHarness(
          initial: const {'A': '1', 'B': '2'},
          initiallyDisabled: const {},
          onToggle: (index, key, value, enabled) =>
              reported = (index, key, value, enabled),
        ),
      );

      await tester.tap(find.byType(Checkbox).first);
      await tester.pump();

      expect(reported, (0, 'A', '1', false));
      final checkbox = tester.widget<Checkbox>(find.byType(Checkbox).first);
      expect(checkbox.value, isFalse);
    });

    testWidgets('a disabled row renders dimmed (key and value cells)', (
      tester,
    ) async {
      await _pump(
        tester,
        const _ToggleHarness(
          initial: {'A': '1', 'B': '2'},
          initiallyDisabled: {0},
        ),
      );
      expect(
        find.byWidgetPredicate((w) => w is Opacity && w.opacity < 1.0),
        findsNWidgets(2),
        reason: 'the disabled row dims its key cell and its value cell',
      );
    });

    testWidgets(
      'disabledRowsReadOnly makes disabled row fields non-interactive',
      (tester) async {
        await _pump(
          tester,
          const _ToggleHarness(
            initial: {'A': '1', 'B': '2'},
            initiallyDisabled: {0},
            readOnlyWhenDisabled: true,
          ),
        );
        expect(
          find.byWidgetPredicate((w) => w is IgnorePointer && w.ignoring),
          findsNWidgets(2),
          reason: 'key + value cells of the disabled row are pointer-blocked',
        );
      },
    );

    testWidgets(
      'a headers-style toggle (items unchanged) keeps controllers alive',
      (tester) async {
        await _pump(
          tester,
          const _ToggleHarness(
            initial: {'A': '1', 'B': '2'},
            initiallyDisabled: {},
          ),
        );
        final controllerBefore = tester
            .widget<TextField>(_keyFieldAt(0))
            .controller;

        await tester.tap(find.byType(Checkbox).first);
        await tester.pump();

        final controllerAfter = tester
            .widget<TextField>(_keyFieldAt(0))
            .controller;
        expect(
          identical(controllerBefore, controllerAfter),
          isTrue,
          reason: 'toggling must not rebuild rows when items are unchanged',
        );
      },
    );

    testWidgets('deleting a row keeps flags aligned with remaining rows', (
      tester,
    ) async {
      await _pump(
        tester,
        const _ToggleHarness(
          initial: {'A': '1', 'B': '2', 'C': '3'},
          initiallyDisabled: {1},
        ),
      );
      // Delete row 0 (A). B's disabled flag must follow B to index 0.
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pump();

      final firstCheckbox = tester.widget<Checkbox>(
        find.byType(Checkbox).at(0),
      );
      final secondCheckbox = tester.widget<Checkbox>(
        find.byType(Checkbox).at(1),
      );
      expect(firstCheckbox.value, isFalse, reason: 'B stays disabled');
      expect(secondCheckbox.value, isTrue, reason: 'C stays enabled');
    });
  });

  group('reorder + duplicate (B2)', () {
    testWidgets(
      'no drag handles or duplicate buttons when the callbacks are null '
      '(existing hosts unchanged)',
      (tester) async {
        await _pump(tester, const _EchoHarness(initial: {'a': '1', 'b': '2'}));
        expect(find.byIcon(Icons.drag_indicator), findsNothing);
        expect(find.byIcon(Icons.content_copy), findsNothing);
      },
    );

    testWidgets('the trailing blank row leaves action slots empty', (
      tester,
    ) async {
      await _pump(
        tester,
        const _ReorderDuplicateHarness(initial: {'a': '1', 'b': '2'}),
      );
      expect(find.byIcon(Icons.delete_outline), findsNWidgets(2));
      expect(find.byIcon(Icons.drag_indicator), findsNWidgets(2));
      expect(find.byIcon(Icons.content_copy), findsNWidgets(2));
      expect(_dragStates(tester), [true, true]);
      expect(_duplicateStates(tester), [true, true]);
    });

    testWidgets(
      'dragging row 0 below row 1 reports onReorder(0, 1) and moves the '
      'row visually',
      (tester) async {
        final calls = <(int, int)>[];
        await _pump(
          tester,
          _ReorderDuplicateHarness(
            initial: const {'a': '1', 'b': '2'},
            onReorderCalls: calls,
          ),
        );

        final row0 = tester.getCenter(find.byKey(const ValueKey('kv_key_0')));
        final row1 = tester.getCenter(find.byKey(const ValueKey('kv_key_1')));
        await _dragHandleBy(
          tester,
          find.byIcon(Icons.drag_indicator).first,
          row1.dy - row0.dy + 8,
        );

        expect(calls, [(0, 1)]);
        expect(_keyTextAt(tester, 0), 'b');
        expect(_keyTextAt(tester, 1), 'a');
      },
    );

    testWidgets(
      'a drop past the trailing blank row clamps to the last data slot',
      (tester) async {
        final calls = <(int, int)>[];
        await _pump(
          tester,
          _ReorderDuplicateHarness(
            initial: const {'a': '1', 'b': '2'},
            onReorderCalls: calls,
          ),
        );

        await _dragHandleBy(
          tester,
          find.byIcon(Icons.drag_indicator).first,
          500,
        );

        expect(calls, [
          (0, 1),
        ], reason: 'newIndex must clamp to the last data row, never the blank');
        expect(_keyTextAt(tester, 0), 'b');
        expect(_keyTextAt(tester, 1), 'a');
      },
    );

    testWidgets(
      'tapping duplicate reports the row index and the host copy appears '
      'below',
      (tester) async {
        final calls = <int>[];
        await _pump(
          tester,
          _ReorderDuplicateHarness(
            initial: const {'a': '1', 'b': '2'},
            onDuplicateCalls: calls,
          ),
        );

        await tester.tap(find.byIcon(Icons.content_copy).first);
        await tester.pumpAndSettle();

        expect(calls, [0]);
        // Host inserted a-copy below a: rows are now a, a-copy, b (+ blank).
        expect(find.widgetWithText(TextField, 'KEY'), findsNWidgets(4));
        expect(_keyTextAt(tester, 1), 'a-copy');
      },
    );

    testWidgets(
      'a parked row keeps only its checkbox and delete button active',
      (tester) async {
        await _pump(
          tester,
          const _ReorderDuplicateHarness(
            initial: {'a': '1', 'z': '9', 'b': '2'},
            disabledKeys: {'z'},
          ),
        );
        expect(_dragStates(tester), [true, false, true]);
        expect(_duplicateStates(tester), [true, false, true]);
        expect(
          tester.widget<Checkbox>(find.byType(Checkbox).at(1)).onChanged,
          isNotNull,
        );
        expect(
          tester
              .widget<IconButton>(
                find.widgetWithIcon(IconButton, Icons.delete_outline).at(1),
              )
              .onPressed,
          isNotNull,
        );
      },
    );
  });
}

void _clearedKeyTests() {
  group('cleared interior KEY rows translate host indices (_hostIndexFor)', () {
    // Clearing an interior row's KEY keeps the row alive in the editor
    // (echo suppression) while every host's encode drops it — raw editor
    // indices then sit one past the host's for every row below the cleared
    // one, so index-based host ops must translate through _hostIndexFor.
    Future<void> clearInteriorKey(WidgetTester tester) async {
      await tester.enterText(find.byKey(const ValueKey('kv_key_1')), '');
      await tester.pump();
      // Unfocus: dragging the still-focused row into the reorder overlay
      // trips the LeaderLayer-before-FollowerLayer paint assertion.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
    }

    testWidgets(
      "dragging the row below a cleared-key row reports the host's decoded "
      "indices — (1, 0), not the editor's raw (2, 0)",
      (tester) async {
        final calls = <(int, int)>[];
        await _pump(
          tester,
          _ReorderDuplicateHarness(
            initial: const {'a': '1', 'b': '2', 'c': '3'},
            onReorderCalls: calls,
          ),
        );
        await clearInteriorKey(tester);

        // Editor rows: a, '' (cleared b, editor-only), c, blank. Drag 'c'
        // (editor row 2, handle icon 2) to the top slot.
        await _dragHandleBy(
          tester,
          find.byIcon(Icons.drag_indicator).at(2),
          -1000,
        );

        expect(
          calls,
          [(1, 0)],
          reason:
              "the host's decoded rows are [a, c] — 'c' is host index 1, "
              'not raw editor index 2',
        );
        expect(_keyTextAt(tester, 0), 'c');
        expect(_keyTextAt(tester, 1), 'a');
      },
    );

    testWidgets(
      'dragging the cleared-key row itself never reaches the host — it has '
      'no canonical counterpart to move',
      (tester) async {
        final calls = <(int, int)>[];
        await _pump(
          tester,
          _ReorderDuplicateHarness(
            initial: const {'a': '1', 'b': '2', 'c': '3'},
            onReorderCalls: calls,
          ),
        );
        await clearInteriorKey(tester);

        // The cleared row (editor row 1, handle icon 1) drags to the top.
        await _dragHandleBy(
          tester,
          find.byIcon(Icons.drag_indicator).at(1),
          -1000,
        );

        expect(calls, isEmpty);
      },
    );

    testWidgets(
      'duplicate on the row below a cleared-key row reports the decoded '
      'index — 1, not raw 2 — and the cleared row itself is a no-op',
      (tester) async {
        final calls = <int>[];
        await _pump(
          tester,
          _ReorderDuplicateHarness(
            initial: const {'a': '1', 'b': '2', 'c': '3'},
            onDuplicateCalls: calls,
          ),
        );
        await clearInteriorKey(tester);

        // The cleared row's duplicate button is inert — no canonical row.
        await tester.tap(find.byIcon(Icons.content_copy).at(1));
        await tester.pump();
        expect(calls, isEmpty);

        // 'c' (editor row 2) duplicates as host index 1.
        await tester.tap(find.byIcon(Icons.content_copy).at(2));
        await tester.pumpAndSettle();

        expect(calls, [1]);
        expect(find.text('c-copy'), findsOneWidget);
      },
    );

    testWidgets(
      'toggling the checkbox of a row below a cleared-key row reports the '
      'decoded index — 1, not raw 2',
      (tester) async {
        (int, String, String, bool)? reported;
        await _pump(
          tester,
          _ToggleHarness(
            initial: const {'a': '1', 'b': '2', 'c': '3'},
            initiallyDisabled: const {},
            onToggle: (index, key, value, enabled) =>
                reported = (index, key, value, enabled),
          ),
        );

        // Clear the interior 'b' key (no fieldPrefix here — find by text).
        await tester.enterText(find.widgetWithText(TextField, 'b'), '');
        await tester.pump();

        // Rows: a, '' (cleared), c, blank — checkboxes on the first three.
        await tester.tap(find.byType(Checkbox).at(2));
        await tester.pump();

        expect(reported, (1, 'c', '3', false));
      },
    );
  });

  group('keyless-row reconcile: cleared-key rows survive genuine rebuilds', () {
    // Echo suppression alone cannot keep a cleared-key row alive across a
    // host mutation whose echo genuinely differs (params toggle, any
    // reorder/duplicate): didUpdateWidget rebuilds from canonical items,
    // which dropped the keyless row when its clear was emitted. The
    // reconcile snapshots such rows and reinserts them — the typed VALUE is
    // the data being protected.
    testWidgets(
      'params-style toggle (echo genuinely differs) keeps a cleared-key '
      "row's value alive at its position",
      (tester) async {
        await _pump(
          tester,
          const _ParamsStyleToggleHarness(
            initial: [('a', '1', true), ('b', '2', true), ('c', '3', true)],
          ),
        );

        // Clear b's key: the row now lives only inside the editor.
        await tester.enterText(find.byKey(const ValueKey('kv_key_1')), '');
        await tester.pump();

        // Toggle a's checkbox — enabled is part of the canonical rows, so
        // the echo differs and didUpdateWidget takes the full rebuild path.
        await tester.tap(find.byType(Checkbox).first);
        await tester.pump();

        expect(find.widgetWithText(TextField, 'KEY'), findsNWidgets(4));
        expect(_keyTextAt(tester, 0), 'a');
        expect(_keyTextAt(tester, 1), '');
        expect(
          _valTextAt(tester, 1),
          '2',
          reason: "the cleared-key row's typed value must survive the rebuild",
        );
        expect(_keyTextAt(tester, 2), 'c');
        final checkboxes = tester
            .widgetList<Checkbox>(find.byType(Checkbox))
            .toList();
        expect(checkboxes[0].value, isFalse, reason: "a's toggle applied");
        expect(
          checkboxes[1].value,
          isTrue,
          reason: "the keyless row's own enabled flag survives the rebuild",
        );
      },
    );

    testWidgets(
      "reorder on an order-significant map host keeps a cleared-key row's "
      'value alive at its position across the rebuild',
      (tester) async {
        final calls = <(int, int)>[];
        await _pump(
          tester,
          _ReorderDuplicateHarness(
            initial: const {'a': '1', 'b': '2', 'c': '3'},
            onReorderCalls: calls,
            orderedEquals: true,
          ),
        );

        await tester.enterText(find.byKey(const ValueKey('kv_key_1')), '');
        await tester.pump();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        // Drag c (editor row 2) to the top; the ordered-equals echo differs
        // from what was emitted, so the editor rebuilds from canonical
        // [c, a] — the ''=2 row must be reinserted, not eaten.
        await _dragHandleBy(
          tester,
          find.byIcon(Icons.drag_indicator).at(2),
          -1000,
        );

        expect(calls, [(1, 0)]);
        expect(find.widgetWithText(TextField, 'KEY'), findsNWidgets(4));
        expect(_keyTextAt(tester, 0), 'c');
        expect(_keyTextAt(tester, 1), 'a');
        expect(_keyTextAt(tester, 2), '');
        expect(
          _valTextAt(tester, 2),
          '2',
          reason: "the cleared-key row's typed value must survive the rebuild",
        );
      },
    );

    testWidgets(
      "duplicate keeps a cleared-key row's value alive at its position "
      'across the rebuild',
      (tester) async {
        final calls = <int>[];
        await _pump(
          tester,
          _ReorderDuplicateHarness(
            initial: const {'a': '1', 'b': '2', 'c': '3'},
            onDuplicateCalls: calls,
          ),
        );

        await tester.enterText(find.byKey(const ValueKey('kv_key_1')), '');
        await tester.pump();

        // Duplicate 'a' — the echo ({a, a-copy, c}) genuinely differs even
        // under a plain MapEquality, forcing the rebuild path.
        await tester.tap(find.byIcon(Icons.content_copy).first);
        await tester.pumpAndSettle();

        expect(calls, [0]);
        expect(find.widgetWithText(TextField, 'KEY'), findsNWidgets(5));
        expect(_keyTextAt(tester, 0), 'a');
        expect(_keyTextAt(tester, 1), '');
        expect(
          _valTextAt(tester, 1),
          '2',
          reason: "the cleared-key row's typed value must survive the rebuild",
        );
        expect(_keyTextAt(tester, 2), 'a-copy');
        expect(_keyTextAt(tester, 3), 'c');
      },
    );
  });
}

void _duplicateKeyTests() {
  group('map-host index translation with duplicate keys '
      '(KeyValueHostIndexing)', () {
    // Map hosts collapse duplicate keys: the entry's POSITION is the first
    // occurrence's, its VALUE the last's. With a duplicate-key row alive
    // above (echo suppression keeps it), skipping only empty keys reports
    // host indices one past the entry list — reorder/duplicate then hit the
    // wrong row or silently no-op with a persistent visual desync.
    Future<void> renameRowOneTo(WidgetTester tester, String key) async {
      await tester.enterText(find.byKey(const ValueKey('kv_key_1')), key);
      await tester.pump();
      // Unfocus: dragging the still-focused row into the reorder overlay
      // trips the LeaderLayer-before-FollowerLayer paint assertion.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
    }

    testWidgets(
      'with a duplicate-key row alive above, dragging a lower row reports '
      "the ENTRY index — (1, 0), not the editor's non-empty-key count (2, 0)",
      (tester) async {
        final calls = <(int, int)>[];
        await _pump(
          tester,
          _ReorderDuplicateHarness(
            initial: const {'a': '1', 'b': '2', 'c': '3'},
            onReorderCalls: calls,
            orderedEquals: true,
          ),
        );

        // Rename b → a: encode collapses to {a: 2, c: 3}, the echo matches
        // what was emitted, and BOTH 'a' rows stay alive via suppression.
        await renameRowOneTo(tester, 'a');
        expect(find.widgetWithText(TextField, 'KEY'), findsNWidgets(4));

        // Drag c (editor row 2) to the top. Canonical entries are [a, c]:
        // c is entry 1. Empty-only skipping would report (2, 0) — an
        // out-of-range index the host silently drops (persistent desync).
        await _dragHandleBy(
          tester,
          find.byIcon(Icons.drag_indicator).at(2),
          -1000,
        );

        expect(calls, [(1, 0)]);
        // Canonical and visual agree: [c, a], with 'a' carrying the
        // last-write value '2' (the duplicate rows collapse on this
        // genuine rebuild).
        expect(_keyTextAt(tester, 0), 'c');
        expect(_keyTextAt(tester, 1), 'a');
        expect(_valTextAt(tester, 1), '2');
      },
    );

    testWidgets(
      'with a duplicate-key row alive above, duplicating a lower row hits '
      'the right entry — 1, not the non-empty-key count 2',
      (tester) async {
        final calls = <int>[];
        await _pump(
          tester,
          _ReorderDuplicateHarness(
            initial: const {'a': '1', 'b': '2', 'c': '3'},
            onDuplicateCalls: calls,
            orderedEquals: true,
          ),
        );

        await renameRowOneTo(tester, 'a');

        await tester.tap(find.byIcon(Icons.content_copy).at(2));
        await tester.pumpAndSettle();

        expect(calls, [1]);
        expect(find.text('c-copy'), findsOneWidget);
      },
    );

    testWidgets(
      'dragging the collapsed duplicate row itself never reaches the host — '
      'its map entry belongs to the first occurrence',
      (tester) async {
        final calls = <(int, int)>[];
        await _pump(
          tester,
          _ReorderDuplicateHarness(
            initial: const {'a': '1', 'b': '2', 'c': '3'},
            onReorderCalls: calls,
            orderedEquals: true,
          ),
        );

        await renameRowOneTo(tester, 'a');

        // Editor row 1 is the second 'a' occurrence — canonically it is the
        // same entry as row 0, so there is nothing for the host to move.
        await _dragHandleBy(
          tester,
          find.byIcon(Icons.drag_indicator).at(1),
          -1000,
        );

        expect(calls, isEmpty);
      },
    );

    testWidgets('env-style trimming host: keys equal after trim collapse — the '
        'translation derives that from the codec, not a hardcoded rule', (
      tester,
    ) async {
      final calls = <(int, int)>[];
      await _pump(
        tester,
        _ReorderDuplicateHarness(
          initial: const {'a': '1', 'b': '2', 'c': '3'},
          onReorderCalls: calls,
          orderedEquals: true,
          trimKeys: true,
        ),
      );

      // Rename b → ' a ' — trims to a duplicate of 'a', collapsing in
      // encode exactly like the env editor's trimming codec.
      await renameRowOneTo(tester, ' a ');

      await _dragHandleBy(
        tester,
        find.byIcon(Icons.drag_indicator).at(2),
        -1000,
      );

      expect(calls, [(1, 0)]);
      expect(_keyTextAt(tester, 0), 'c');
      expect(_keyTextAt(tester, 1), 'a');
      expect(_valTextAt(tester, 1), '2');
    });

    testWidgets(
      'env-style trimming host: a whitespace-only key row is editor-only — '
      'dragging it never reaches the host',
      (tester) async {
        final calls = <(int, int)>[];
        await _pump(
          tester,
          _ReorderDuplicateHarness(
            initial: const {'a': '1', 'b': '2'},
            onReorderCalls: calls,
            trimKeys: true,
          ),
        );

        // Type a whitespace-only key into the trailing blank row: encode
        // drops it, echo suppression keeps it alive.
        await tester.enterText(find.byKey(const ValueKey('kv_key_2')), ' ');
        await tester.pump();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        expect(find.widgetWithText(TextField, 'KEY'), findsNWidgets(4));

        await _dragHandleBy(
          tester,
          find.byIcon(Icons.drag_indicator).at(2),
          -1000,
        );

        expect(calls, isEmpty);
      },
    );

    testWidgets(
      'list host (auto infers list for non-Map items): duplicate keys are '
      'all real host rows — no first-occurrence collapse',
      (tester) async {
        final calls = <(int, int)>[];
        await _pump(
          tester,
          _ListHostReorderHarness(
            initial: const [('a', '1'), ('a', '2'), ('c', '3')],
            onReorderCalls: calls,
          ),
        );

        await _dragHandleBy(
          tester,
          find.byIcon(Icons.drag_indicator).at(2),
          -1000,
        );

        expect(
          calls,
          [(2, 0)],
          reason:
              'a list-backed host keeps every duplicate-key row; map-style '
              'first-occurrence counting would report (1, 0)',
        );
        expect(_keyTextAt(tester, 0), 'c');
        expect(_keyTextAt(tester, 1), 'a');
        expect(_valTextAt(tester, 1), '1');
        expect(_keyTextAt(tester, 2), 'a');
        expect(_valTextAt(tester, 2), '2');
      },
    );
  });
}

void _layoutTests() {
  testWidgets(
    'blank, enabled and disabled fields keep their column edges on edit',
    (tester) async {
      await _pump(
        tester,
        const _ReorderDuplicateHarness(
          initial: {'A': '1', 'B': '2'},
          disabledKeys: {'B'},
        ),
      );
      (double, double) edges(String role, int index) {
        final rect = tester.getRect(find.byKey(ValueKey('kv_${role}_$index')));
        return (rect.left, rect.right);
      }

      final key = edges('key', 0);
      final value = edges('val', 0);
      for (final row in [1, 2]) {
        expect(edges('key', row), key);
        expect(edges('val', row), value);
      }
      await tester.enterText(find.byKey(const ValueKey('kv_key_2')), 'C');
      await tester.pump();
      for (final row in [2, 3]) {
        expect(edges('key', row), key);
        expect(edges('val', row), value);
      }
      await tester.pumpAndSettle();
    },
  );
  group('phone layout + row hover', () {
    testWidgets('phone width stacks the value field under the key row', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(600, 900); // phone tier ≤ 700
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _pump(tester, const _EchoHarness(initial: {'Accept': '*/*'}));

      final keyRect = tester.getRect(
        find.widgetWithText(TextField, 'KEY').first,
      );
      final valRect = tester.getRect(
        find.widgetWithText(TextField, 'VALUE').first,
      );
      expect(
        valRect.top,
        greaterThanOrEqualTo(keyRect.bottom),
        reason: 'value stacks below the key row instead of beside it',
      );
      expect(
        valRect.width,
        greaterThan(keyRect.width),
        reason: 'the value field spans the full row width on phones',
      );
    });

    testWidgets(
      'phone layout keeps checkbox/drag/duplicate affordances on the key row',
      (tester) async {
        tester.view.physicalSize = const Size(600, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await _pump(
          tester,
          const _ReorderDuplicateHarness(
            initial: {'a': '1', 'b': '2'},
            disabledKeys: {'b'},
          ),
        );

        expect(find.byType(Checkbox), findsNWidgets(2));
        expect(_dragStates(tester), [true, false]);
        expect(_duplicateStates(tester), [true, false]);
        expect(find.byIcon(Icons.delete_outline), findsNWidgets(2));
      },
    );

    testWidgets('phone layout keeps the secret lock toggle on the key row '
        '(env editor)', (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _pump(
        tester,
        const _SecretHarness(
          initialVars: {'TOKEN': 'abc123'},
          initialSecrets: {'TOKEN'},
        ),
      );

      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byIcon(Icons.visibility), findsOneWidget);
      expect(
        tester
            .widgetList<TextField>(find.byType(TextField))
            .any((f) => f.obscureText),
        isTrue,
        reason: 'the secret value stays obscured on the phone layout too',
      );
    });

    testWidgets(
      'hovering a row applies the hover decoration and exit clears it',
      (tester) async {
        await _pump(tester, const _EchoHarness(initial: {'Accept': '*/*'}));

        AnimatedContainer rowContainer() => tester.widget<AnimatedContainer>(
          find
              .ancestor(
                of: find.text('Accept'),
                matching: find.byType(AnimatedContainer),
              )
              .first,
        );
        Color? rowColor() =>
            (rowContainer().decoration as BoxDecoration?)?.color;
        final theme = Theme.of(tester.element(find.text('Accept')));

        expect(rowColor(), Colors.transparent);

        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: const Offset(750, 550));
        addTearDown(gesture.removePointer);
        await tester.pump();

        await gesture.moveTo(tester.getCenter(find.text('Accept')));
        await tester.pumpAndSettle();
        expect(rowColor(), theme.hoverColor);

        await gesture.moveTo(const Offset(750, 550));
        await tester.pumpAndSettle();
        expect(rowColor(), Colors.transparent);
      },
    );
  });
}

class _SecretHarness extends StatefulWidget {
  const new({
    required this.initialVars,
    required this.initialSecrets,
    this.onSecrets,
  });
  final Map<String, String> initialVars;
  final Set<String> initialSecrets;
  final void Function(Set<String>)? onSecrets;

  @override
  State<_SecretHarness> createState() => _SecretHarnessState();
}

class _SecretHarnessState extends State<_SecretHarness> {
  late Map<String, String> vars = widget.initialVars;
  late Set<String> secrets = widget.initialSecrets;

  @override
  Widget build(BuildContext context) {
    return KeyValueListEditor<Map<String, String>>(
      items: vars,
      decode: (map) => [for (final e in map.entries) (e.key, e.value)],
      encode: (rows) => {
        for (final (key, value) in rows)
          if (key.isNotEmpty) key: value,
      },
      equals: _mapEquality.equals,
      secretKeys: secrets,
      onVariablesChanged: (map, s) {
        widget.onSecrets?.call(s);
        setState(() {
          vars = map;
          secrets = s;
        });
      },
    );
  }
}

class _ToggleHarness extends StatefulWidget {
  const new({
    required this.initial,
    required this.initiallyDisabled,
    this.readOnlyWhenDisabled = false,
    this.onToggle,
  });
  final Map<String, String> initial;
  final Set<int> initiallyDisabled;
  final bool readOnlyWhenDisabled;
  // Positional `enabled` mirrors the widget's onToggleEnabled contract.
  final void Function(int index, String key, String value, bool enabled)?
  onToggle;

  @override
  State<_ToggleHarness> createState() => _ToggleHarnessState();
}

class _ToggleHarnessState extends State<_ToggleHarness> {
  late Map<String, String> items = widget.initial;
  late Set<int> disabled = Set.of(widget.initiallyDisabled);

  @override
  Widget build(BuildContext context) {
    return KeyValueListEditor<Map<String, String>>(
      items: items,
      decode: (map) => [for (final e in map.entries) (e.key, e.value)],
      encode: (rows) => {
        for (final (key, value) in rows)
          if (key.isNotEmpty) key: value,
      },
      equals: _mapEquality.equals,
      rowEnabled: (index) => !disabled.contains(index),
      onToggleEnabled: (index, key, value, enabled) {
        widget.onToggle?.call(index, key, value, enabled);
        setState(() {
          enabled ? disabled.remove(index) : disabled.add(index);
        });
      },
      disabledRowsReadOnly: widget.readOnlyWhenDisabled,
      onChanged: (map) => setState(() => items = map),
    );
  }
}

/// Harness for the B2 affordances: applies reorder/duplicate to its canonical
/// map exactly the way a map-backed host (headers/env) does, and records the
/// callback arguments for assertions. Optional [disabledKeys] wires
/// `rowEnabled`/`onToggleEnabled` too, so a single harness covers the B1+B2
/// interaction (a disabled row's affordance gating).
class _ReorderDuplicateHarness extends StatefulWidget {
  const new({
    required this.initial,
    this.onReorderCalls,
    this.onDuplicateCalls,
    this.disabledKeys,
    this.orderedEquals = false,
    this.trimKeys = false,
  });
  final Map<String, String> initial;
  final List<(int, int)>? onReorderCalls;
  final List<int>? onDuplicateCalls;
  final Set<String>? disabledKeys;

  /// Mirrors the production hosts' order-SIGNIFICANT `equals` (headers/env)
  /// so a pure reorder echo triggers the editor's rebuild path instead of
  /// slipping past a plain MapEquality.
  final bool orderedEquals;

  /// Mirrors the env editor's encode, which trims keys (whitespace-only keys
  /// drop; keys equal after trim collapse onto the first occurrence).
  final bool trimKeys;

  @override
  State<_ReorderDuplicateHarness> createState() =>
      _ReorderDuplicateHarnessState();
}

class _ReorderDuplicateHarnessState extends State<_ReorderDuplicateHarness> {
  late Map<String, String> items = widget.initial;
  late Set<String> disabled = Set.of(widget.disabledKeys ?? const {});

  @override
  Widget build(BuildContext context) {
    final keys = items.keys.toList();
    return KeyValueListEditor<Map<String, String>>(
      items: items,
      fieldPrefix: 'kv',
      decode: (map) => [for (final e in map.entries) (e.key, e.value)],
      encode: widget.trimKeys
          ? (rows) => {
              for (final (key, value) in rows)
                if (key.trim().isNotEmpty) key.trim(): value,
            }
          : (rows) => {
              for (final (key, value) in rows)
                if (key.isNotEmpty) key: value,
            },
      equals: widget.orderedEquals ? _orderedMapEquals : _mapEquality.equals,
      onChanged: (map) => setState(() => items = map),
      rowEnabled: widget.disabledKeys == null
          ? null
          : (index) => index >= keys.length || !disabled.contains(keys[index]),
      onToggleEnabled: widget.disabledKeys == null
          ? null
          : (index, key, value, enabled) {
              setState(() {
                enabled ? disabled.remove(key) : disabled.add(key);
              });
            },
      onReorder: (oldIndex, newIndex) {
        widget.onReorderCalls?.add((oldIndex, newIndex));
        final entries = items.entries.toList();
        if (oldIndex < 0 || oldIndex >= entries.length) return;
        final entry = entries.removeAt(oldIndex);
        entries.insert(newIndex.clamp(0, entries.length), entry);
        setState(() => items = Map.fromEntries(entries));
      },
      onDuplicate: (index) {
        widget.onDuplicateCalls?.add(index);
        final entries = items.entries.toList();
        if (index < 0 || index >= entries.length) return;
        final source = entries[index];
        entries.insert(index + 1, MapEntry('${source.key}-copy', source.value));
        setState(() => items = Map.fromEntries(entries));
      },
    );
  }
}

/// Params-mirror harness for the keyless-row reconcile: T is an ordered list
/// of (key, value, enabled) records whose equality is enabled-SIGNIFICANT —
/// exactly like `ParamRow.enabled` inside params' ListEquality — so a
/// checkbox toggle produces an echo that genuinely differs and forces
/// didUpdateWidget's full rebuild path (a map host's toggle leaves items
/// untouched and never rebuilds).
class _ParamsStyleToggleHarness extends StatefulWidget {
  const new({required this.initial});
  final List<(String, String, bool)> initial;

  @override
  State<_ParamsStyleToggleHarness> createState() =>
      _ParamsStyleToggleHarnessState();
}

class _ParamsStyleToggleHarnessState extends State<_ParamsStyleToggleHarness> {
  static const ListEquality<(String, String, bool)> _rowsEquality =
      ListEquality<(String, String, bool)>();
  late List<(String, String, bool)> items = List.of(widget.initial);

  @override
  Widget build(BuildContext context) {
    return KeyValueListEditor<List<(String, String, bool)>>(
      items: items,
      fieldPrefix: 'kv',
      decode: (list) => [for (final r in list) (r.$1, r.$2)],
      encode: (rows) {
        // Re-attach enabled flags by key (params re-attaches via parked
        // matching); rows with new keys default to enabled.
        final flagByKey = {for (final r in items) r.$1: r.$3};
        return [
          for (final (key, value) in rows)
            if (key.isNotEmpty) (key, value, flagByKey[key] ?? true),
        ];
      },
      equals: _rowsEquality.equals,
      rowEnabled: (index) => index >= items.length || items[index].$3,
      onToggleEnabled: (index, key, value, enabled) => setState(() {
        items = [
          for (final (i, r) in items.indexed)
            if (i == index) (r.$1, r.$2, enabled) else r,
        ];
      }),
      onChanged: (rows) => setState(() => items = rows),
    );
  }
}

/// List-backed host (params-style): duplicate keys are all real host rows —
/// locks `KeyValueHostIndexing.auto`'s list inference for non-Map items.
class _ListHostReorderHarness extends StatefulWidget {
  const new({required this.initial, this.onReorderCalls});
  final List<(String, String)> initial;
  final List<(int, int)>? onReorderCalls;

  @override
  State<_ListHostReorderHarness> createState() =>
      _ListHostReorderHarnessState();
}

class _ListHostReorderHarnessState extends State<_ListHostReorderHarness> {
  static const ListEquality<(String, String)> _rowsEquality =
      ListEquality<(String, String)>();
  late List<(String, String)> items = List.of(widget.initial);

  @override
  Widget build(BuildContext context) {
    return KeyValueListEditor<List<(String, String)>>(
      items: items,
      fieldPrefix: 'kv',
      decode: List.of,
      encode: (rows) => [
        for (final row in rows)
          if (row.$1.isNotEmpty) row,
      ],
      equals: _rowsEquality.equals,
      onChanged: (rows) => setState(() => items = rows),
      onReorder: (oldIndex, newIndex) {
        widget.onReorderCalls?.add((oldIndex, newIndex));
        if (oldIndex < 0 || oldIndex >= items.length) return;
        final next = List.of(items);
        final row = next.removeAt(oldIndex);
        next.insert(newIndex.clamp(0, next.length), row);
        setState(() => items = next);
      },
    );
  }
}
