// The dialog owns one response snapshot. Drive its asynchronous work in
// completion order and never use the system clipboard in these tests.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/json_path.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_projection_dialog.dart';
import 'package:getman/l10n/l10n.dart';

const _body = '{"alpha":1,"bravo":2,"charlie":3}';
const _debounce = Duration(milliseconds: 200);
const _alpha = r'$.alpha';
const _bravo = r'$.bravo';
const _charlie = r'$.charlie';

final Finder _field = find.byType(TextField);
final Finder _search = find.byIcon(Icons.search);
final Finder _copy = find.text(english.copy);

class _Jobs {
  final projections = <String>[];
  final suggestions = <String>[];
  final writes = <String>[];
  final pending = <Completer<JsonProjection?>>[];
  final hints = <Completer<List<ProjectionSuggestion>>>[];

  Future<void> open(
    WidgetTester tester, {
    bool delayResults = false,
    bool delaySuggestions = false,
    double width = 1080,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 760);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          writes.add((call.arguments as Map)['text'] as String);
        }
        if (call.method == 'Clipboard.hasStrings') return {'value': false};
        return null;
      });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final dialog = JsonProjectionDialog(
      body: _body,
      project: (input) {
        projections.add(input.path);
        if (!delayResults) return JsonPath.project(input);
        final job = Completer<JsonProjection?>();
        pending.add(job);
        return job.future;
      },
      suggest: (input) {
        suggestions.add(input.path);
        if (!delaySuggestions) return JsonPath.suggest(input);
        final job = Completer<List<ProjectionSuggestion>>();
        hints.add(job);
        return job.future;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showResponsiveDialog<void>(context, builder: (_) => dialog),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  void finish(int index) => pending[index].complete(
    JsonPath.project((body: _body, path: projections[index])),
  );

  void finishHint(int index) => hints[index].complete(
    JsonPath.suggest((
      body: _body,
      path: suggestions[index],
      caret: suggestions[index].length,
    )),
  );
}

TextField _input(WidgetTester tester) => tester.widget<TextField>(_field);

Future<void> _submit(WidgetTester tester, String path) async {
  await tester.enterText(_field, path);
  await tester.pump();
  await tester.tap(_search.hitTestable());
  await tester.pump();
}

void main() {
  for (final width in [390.0, 1080.0]) {
    testWidgets('progress stays in the search control at $width', (
      tester,
    ) async {
      final jobs = _Jobs();
      await jobs.open(tester, width: width, delayResults: true);
      await tester.enterText(_field, _alpha);
      await tester.pumpAndSettle(const Duration(milliseconds: 10));
      final initial = tester.getRect(_field);
      final button = tester.getCenter(_search);
      await tester.tap(_search);
      await tester.pump();
      expect(tester.getRect(_field), initial);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.pump(const Duration(milliseconds: 249));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      final progress = find.byType(CircularProgressIndicator);
      expect(tester.getCenter(progress), button);
      expect(tester.getRect(_field), initial);
      expect(_input(tester).focusNode!.hasPrimaryFocus, isTrue);
      jobs.finish(0);
      await tester.pump();
      expect(progress, findsNothing);
      expect(find.text('[1]'), findsOneWidget);
    });
  }

  testWidgets('reduced motion shows a static, labelled wait', (tester) async {
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    final jobs = _Jobs();
    await jobs.open(tester, delayResults: true);
    await _submit(tester, _alpha);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    final icon = tester.widget<Icon>(find.byIcon(Icons.hourglass_empty));
    expect(icon.semanticLabel, english.loadingResponse);
    await tester.enterText(_field, _bravo);
    await tester.pump();
    expect(find.byIcon(Icons.hourglass_empty), findsNothing);
    jobs.finish(0);
    await tester.pump();
    expect(_copy, findsNothing);
  });

  testWidgets('slow progress follows the active window', (tester) async {
    final jobs = _Jobs();
    await jobs.open(tester, delayResults: true);
    await _submit(tester, _alpha);
    await tester.pump(const Duration(milliseconds: 250));
    final active = find.byType(CircularProgressIndicator);
    final still = find.byIcon(Icons.hourglass_empty);
    final binding = tester.binding;
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    expect(active, findsOneWidget);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(still, findsOneWidget);
    expect(active, findsNothing);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(active, findsOneWidget);
    expect(still, findsNothing);
    jobs.finish(0);
    await tester.pump();
    expect(find.text('[1]'), findsOneWidget);
  });

  testWidgets('a quick filter never flashes a late indicator', (tester) async {
    final jobs = _Jobs();
    await jobs.open(tester, delayResults: true);
    await _submit(tester, _bravo);
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    jobs.finish(0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('[2]'), findsOneWidget);
  });
  testWidgets('only the last submitted edit follows a slow evaluation', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester, delayResults: true);
    await _submit(tester, _alpha);
    expect(jobs.projections, [_alpha]);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await _submit(tester, _bravo);
    await tester.enterText(_field, _charlie);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(jobs.projections, [_alpha]);
    jobs.finish(0);
    await tester.pump();
    expect(jobs.projections, [_alpha, _charlie]);
    expect(find.byType(SelectableText), findsNothing);
    expect(_copy, findsNothing);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    jobs.finish(1);
    await tester.pump();
    expect(find.text('[3]').hitTestable(), findsOneWidget);
    expect(_input(tester).focusNode!.hasPrimaryFocus, isTrue);
    await tester.tap(_copy.hitTestable());
    await tester.pumpAndSettle();
    expect(jobs.writes, ['[3]']);
  });

  testWidgets('an edit retires queued work even if the text returns', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester, delayResults: true);
    await _submit(tester, _alpha);
    await _submit(tester, _bravo);
    await tester.enterText(_field, _alpha);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    jobs.finish(0);
    await tester.pump();
    expect(jobs.projections, [_alpha]);
    expect(find.byType(SelectableText), findsNothing);
    expect(_copy, findsNothing);
    await _submit(tester, _alpha);
    expect(jobs.projections, [_alpha, _alpha]);
    jobs.finish(1);
    await tester.pump();
    expect(find.text('[1]'), findsOneWidget);
  });

  testWidgets('a late suggestion cannot cover a result or invalidate a copy', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester, delaySuggestions: true);
    await tester.enterText(_field, r'$.a');
    await tester.pump(_debounce);
    expect(jobs.suggestions, [r'$.a']);
    await tester.tap(_search);
    await tester.pump();
    expect(find.text(english.editorPathEmpty), findsOneWidget);
    jobs.finishHint(0);
    await tester.idle();
    await tester.pump();
    expect(find.byType(ActionChip), findsNothing);
    await _submit(tester, _bravo);
    final controller = _input(tester).controller!
      ..selection = const TextSelection.collapsed(offset: 3);
    await tester.pump(_debounce);
    expect(jobs.suggestions, [r'$.a']);
    expect(find.text('[2]'), findsOneWidget);
    expect(_copy.hitTestable(), findsOneWidget);
    expect(controller.selection.extentOffset, 3);
  });

  testWidgets('submission consumes visible chips and pending debounces', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester);
    await tester.enterText(_field, r'$.a');
    await tester.pump(_debounce);
    expect(find.byType(ActionChip), findsOneWidget);
    await tester.tap(_search);
    await tester.pump();
    expect(find.byType(ActionChip), findsNothing);
    expect(find.text(english.editorPathEmpty), findsOneWidget);
    await _submit(tester, r'$.[');
    await tester.pump(_debounce);
    expect(find.text(english.editorPathError), findsOneWidget);
    final controller = _input(tester).controller!
      ..selection = const TextSelection.collapsed(offset: 2);
    await tester.pump(_debounce);
    expect(controller.selection.extentOffset, 2);
    expect(jobs.suggestions, [r'$.a']);
    expect(find.text(english.editorPathError), findsOneWidget);
    expect(find.byType(ActionChip), findsNothing);
  });

  testWidgets('suggestions skip superseded edits and stop after insertion', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester, delaySuggestions: true);
    for (final path in [r'$.a', r'$.b', r'$.c']) {
      await tester.enterText(_field, path);
      await tester.pump(_debounce);
    }
    expect(jobs.suggestions, [r'$.a']);
    jobs.finishHint(0);
    await tester.idle();
    await tester.pump();
    expect(jobs.suggestions, [r'$.a', r'$.c']);
    expect(find.byType(ActionChip), findsNothing);
    jobs.finishHint(1);
    await tester.idle();
    await tester.pump();
    await tester.tap(find.text('charlie').hitTestable());
    await tester.pump(_debounce);
    expect(_input(tester).controller!.text, _charlie);
    expect(_input(tester).focusNode!.hasPrimaryFocus, isTrue);
    expect(jobs.suggestions, [r'$.a', r'$.c']);
    expect(jobs.projections, isEmpty);
  });

  testWidgets('closing retires the next expression and pending suggestions', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester, delayResults: true, delaySuggestions: true);
    await tester.enterText(_field, r'$.a');
    await tester.pump(_debounce);
    await _submit(tester, _alpha);
    await _submit(tester, _bravo);
    await tester.tap(find.text(english.close));
    jobs
      ..finish(0)
      ..finishHint(0);
    await tester.pumpAndSettle();
    expect(jobs.projections, [_alpha]);
    expect(jobs.suggestions, [r'$.a']);
    expect(find.byType(JsonProjectionDialog), findsNothing);
    expect(find.text('Open').hitTestable(), findsOneWidget);
  });

  for (final width in [390.0, 1080.0]) {
    testWidgets('Escape first hides chips and keeps the edit at $width', (
      tester,
    ) async {
      final jobs = _Jobs();
      await jobs.open(tester, width: width);
      await tester.enterText(_field, r'$.a');
      await tester.pump(_debounce);
      final value = _input(tester).controller!.value;
      expect(find.byType(ActionChip).hitTestable(), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ActionChip), findsNothing);
      expect(_input(tester).controller!.value, value);
      expect(_input(tester).focusNode!.hasPrimaryFocus, isTrue);
      expect(jobs.projections, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(JsonProjectionDialog), findsNothing);
      expect(find.text('Open').hitTestable(), findsOneWidget);
    });
  }

  testWidgets(
    'the input method owns composition and the next Enter runs once',
    (tester) async {
      final jobs = _Jobs();
      await jobs.open(tester);
      await tester.showKeyboard(_field);
      const composing = TextEditingValue(
        text: _alpha,
        selection: TextSelection.collapsed(offset: 7),
        composing: TextRange(start: 2, end: 7),
      );
      tester.testTextInput.updateEditingValue(composing);
      await tester.pump(_debounce);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(jobs.projections, isEmpty);
      expect(jobs.suggestions, isEmpty);
      expect(_input(tester).controller!.value, composing);
      tester.testTextInput.updateEditingValue(
        composing.copyWith(composing: TextRange.empty),
      );
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pump();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.numpadEnter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pump(_debounce);
      expect(jobs.projections, [_alpha]);
      expect(jobs.suggestions, isEmpty);
      expect(find.text('[1]'), findsOneWidget);
      expect(_input(tester).focusNode!.hasPrimaryFocus, isTrue);
      await tester.enterText(_field, _bravo);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(jobs.projections, [_alpha, _bravo]);
      expect(find.text('[2]'), findsOneWidget);
    },
  );

  testWidgets('Enter on a focused suggestion inserts without evaluating', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester);
    await tester.enterText(_field, r'$.b');
    await tester.pump(_debounce);
    final chip = find.byType(ActionChip).hitTestable();
    expect(chip, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(Focus.of(tester.element(find.text('bravo'))).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(jobs.projections, isEmpty);
    expect(_input(tester).controller!.text, _bravo);
    expect(_input(tester).focusNode!.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(jobs.projections, [_bravo]);
  });

  testWidgets('a press on search cannot submit a different edit', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester);
    await tester.enterText(_field, _alpha);
    final press = await tester.startGesture(tester.getCenter(_search));
    await tester.enterText(_field, _bravo);
    await press.up();
    await tester.pump();
    expect(jobs.projections, isEmpty);
    await tester.tap(_search);
    await tester.pump();
    expect(jobs.projections, [_bravo]);
  });

  testWidgets('a chip press stays with the expression under the pointer', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester);
    await tester.enterText(_field, r'$.a');
    await tester.pump(_debounce);
    final press = await tester.startGesture(
      tester.getCenter(find.text('alpha')),
    );
    _input(tester).controller!.value = const TextEditingValue(
      text: r'$.b',
      selection: TextSelection.collapsed(offset: 3),
    );
    await tester.pump(_debounce);
    expect(find.text('bravo').hitTestable(), findsOneWidget);
    await press.up();
    await tester.pump();
    expect(_input(tester).controller!.text, r'$.b');
    await tester.tap(find.text('bravo'));
    await tester.pump();
    expect(_input(tester).controller!.text, _bravo);
  });

  testWidgets('a held copy cannot move to a new result in the same frame', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester);
    await _submit(tester, _alpha);
    final press = await tester.startGesture(tester.getCenter(_copy));
    _input(tester).controller!.value = const TextEditingValue(
      text: _bravo,
      selection: TextSelection.collapsed(offset: 7),
    );
    _input(tester).onSubmitted!(_bravo);
    await tester.pump();
    expect(find.text('[2]'), findsOneWidget);
    await press.up();
    await tester.pump();
    expect(jobs.writes, isEmpty);
    await tester.tap(_copy);
    await tester.pumpAndSettle();
    expect(jobs.writes, ['[2]']);
  });

  testWidgets('a just-edited expression retires copy before the next frame', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester);
    await _submit(tester, _alpha);
    final press = await tester.startGesture(tester.getCenter(_copy));
    _input(tester).controller!.text = _bravo;
    await press.up();
    await tester.pump();
    expect(jobs.writes, isEmpty);
    expect(_copy, findsNothing);
  });

  testWidgets('an obsolete failure never replaces a later run or its edit', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester, delayResults: true);
    await _submit(tester, _alpha);
    await tester.enterText(_field, _bravo);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    jobs.pending.first.completeError(StateError('obsolete'));
    await tester.pump();
    expect(jobs.projections, [_alpha, _bravo]);
    expect(find.text(english.editorPathError), findsNothing);
    jobs.pending.last.completeError(StateError('unavailable'));
    await tester.pump();
    expect(find.text(english.editorPathError), findsOneWidget);
    expect(find.textContaining('unavailable'), findsNothing);
    expect(_input(tester).controller!.text, _bravo);
    await tester.tap(_search);
    await tester.pump();
    expect(jobs.projections, [_alpha, _bravo, _bravo]);
    jobs.finish(2);
    await tester.pump(_debounce);
    expect(find.text('[2]'), findsOneWidget);
    expect(find.text(english.editorPathError), findsNothing);
  });

  testWidgets('search accepts another expression and preserves its selection', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester, delayResults: true);
    await _submit(tester, _alpha);
    await _submit(tester, _bravo);
    const selected = TextSelection(baseOffset: 2, extentOffset: 6);
    final controller = _input(tester).controller!..selection = selected;
    await tester.pump(_debounce);
    expect(jobs.projections, [_alpha]);
    expect(jobs.suggestions, isEmpty);
    jobs.finish(0);
    await tester.pump();
    expect(jobs.projections, [_alpha, _bravo]);
    expect(find.byType(SelectableText), findsNothing);
    jobs.finish(1);
    await tester.pump();
    expect(find.text('[2]'), findsOneWidget);
    expect(controller.selection, selected);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(jobs.projections, [_alpha, _bravo]);
    expect(controller.selection, selected);
    expect(_copy.hitTestable(), findsOneWidget);
  });

  testWidgets('missing suggestions leave selection and evaluation available', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester, delaySuggestions: true);
    await tester.enterText(_field, r'$.a');
    await tester.pump(_debounce);
    jobs.hints.single.completeError(StateError('unavailable'));
    await tester.idle();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('unavailable'), findsNothing);
    expect(find.text(english.editorPathError), findsNothing);
    final controller = _input(tester).controller!
      ..selection = const TextSelection(baseOffset: 1, extentOffset: 3);
    await tester.pump(_debounce);
    expect(controller.selection.textInside(controller.text), '.a');
    expect(jobs.suggestions, [r'$.a']);
    await _submit(tester, _alpha);
    expect(find.text('[1]'), findsOneWidget);
    expect(_copy.hitTestable(), findsOneWidget);
  });

  testWidgets('a dismissed session cannot publish to a reopened dialog', (
    tester,
  ) async {
    final jobs = _Jobs();
    await jobs.open(tester, delayResults: true, delaySuggestions: true);
    await tester.enterText(_field, r'$.a');
    await tester.pump(_debounce);
    await _submit(tester, _alpha);
    await _submit(tester, _bravo);
    await tester.tap(find.text(english.close));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await _submit(tester, _charlie);
    expect(jobs.projections, [_alpha, _charlie]);
    jobs
      ..finish(0)
      ..finishHint(0);
    await tester.idle();
    await tester.pump();
    expect(jobs.projections, [_alpha, _charlie]);
    expect(find.byType(ActionChip), findsNothing);
    expect(find.byType(SelectableText), findsNothing);
    expect(_input(tester).controller!.text, _charlie);
    jobs.finish(1);
    await tester.pump();
    expect(find.text('[3]'), findsOneWidget);
  });
}
