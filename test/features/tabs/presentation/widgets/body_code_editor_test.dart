import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/features/tabs/domain/entities/body_field_entry.dart';
import 'package:getman/features/tabs/domain/repositories/body_field_dictionary_repository.dart';
import 'package:getman/features/tabs/presentation/bloc/body_field_dictionary_cubit.dart';
import 'package:getman/features/tabs/presentation/widgets/body_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:re_editor/re_editor.dart';

class _Dictionary implements BodyFieldDictionaryRepository {
  final counts = <String, int>{'name': 8, 'nationality': 2};
  Completer<void>? delayNextWrite;

  @override
  List<BodyFieldEntry> get entries => [
    for (final e in counts.entries)
      BodyFieldEntry(name: e.key, usageCount: e.value),
  ];

  @override
  Future<void> recordUsage(Map<String, int> increments) async {
    increments.forEach(
      (key, count) =>
          counts.update(key, (value) => value + count, ifAbsent: () => count),
    );
    final delay = delayNextWrite;
    delayNextWrite = null;
    if (delay != null) await delay.future;
  }
}

void main() {
  late CodeLineEditingController controller;
  late _Dictionary repository;
  late BodyFieldDictionaryCubit dictionary;

  setUp(() {
    controller = createJsonCodeController();
    repository = _Dictionary();
    dictionary = BodyFieldDictionaryCubit(repository);
  });

  tearDown(() async {
    controller.dispose();
    await dictionary.close();
  });

  Future<void> mount(WidgetTester tester, {bool offstage = false}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: Offstage(
            offstage: offstage,
            child: TickerMode(
              enabled: !offstage,
              child: SizedBox(
                width: 600,
                height: 400,
                child: BodyCodeEditor(
                  controller: controller,
                  dictionary: dictionary,
                  variableContext: const LayeredVariableContext(
                    environmentVariables: {'token': 'secret-value'},
                    environmentSecrets: {'token'},
                    environmentName: 'Production',
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> complete(WidgetTester tester, {bool paint = true}) async {
    final modifier = defaultTargetPlatform == TargetPlatform.macOS
        ? LogicalKeyboardKey.altLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(modifier);
    if (paint) await tester.pump();
  }

  Future<void> waitForLearning(WidgetTester tester, String name) async {
    for (var i = 0; i < 250 && repository.counts[name] == null; i++) {
      if (!kIsWeb) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      await tester.pump();
    }
    expect(repository.counts[name], isNotNull);
  }

  testWidgets('a slow dictionary write cannot swallow another stable edit', (
    tester,
  ) async {
    await mount(tester);
    final delay = Completer<void>();
    repository.delayNextWrite = delay;
    for (final name in ['first', 'second', 'third']) {
      controller.text = '{"$name":1}';
      await tester.pump(const Duration(milliseconds: 250));
    }
    delay.complete();
    await tester.pump();
    for (final name in ['first', 'second', 'third']) {
      expect(repository.counts[name], 1, reason: name);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  for (final close in [false, true]) {
    testWidgets(
      'large field learning follows only the latest edit, close=$close',
      (tester) async {
        final start = '[${'{"base":1},' * 24000}{"base":2';
        controller.text = start;
        await mount(tester);

        // Interrupt a scan already started by the debounce. The baseline
        // may itself still be pending when the first keystroke arrives.
        controller.text = '$start,"abandoned":1';
        await tester.pump(const Duration(milliseconds: 200));
        expect(repository.counts['abandoned'], isNull);
        final latest = '$start,"base":3,"extra":1,"extra":{{id}},"🎁":';
        controller.text = latest;
        await tester.pump(const Duration(milliseconds: 200));
        if (close) {
          await tester.pumpWidget(const SizedBox());
        } else {
          await mount(tester, offstage: true);
        }
        await waitForLearning(tester, 'extra');
        expect(repository.counts['base'], 1);
        expect(repository.counts['extra'], 2);
        expect(repository.counts['🎁'], 1);
        expect(repository.counts['abandoned'], isNull);
        if (!close) {
          await mount(tester);
          // An incomplete edit can hide previously seen fields. Restoring
          // the text should only count occurrences beyond the high water.
          controller.text = '{"base":';
          await tester.pump(const Duration(milliseconds: 250));
          controller.text = '${latest}0,"extra":2,"done":';
          await tester.pump(const Duration(milliseconds: 250));
          await waitForLearning(tester, 'done');
          expect(repository.counts['extra'], 3);
          expect(repository.counts['base'], 1);
          expect(repository.counts['🎁'], 1);
          await tester.pumpWidget(const SizedBox());
        }
        await tester.pump(const Duration(milliseconds: 500));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }

  testWidgets('a tab closing mid-comparison flushes only the latest edit', (
    tester,
  ) async {
    // Many different short names stress comparison independently from
    // extraction. Both documents fit inside the synchronous scan limit.
    final keys = List.generate(
      8250,
      (i) => '"${i.toRadixString(36)}":1',
    ).join(',');
    controller.text = '{$keys}';
    await mount(tester);
    controller.text = '{"interrupted":1,$keys}';
    expect(controller.text.length, lessThan(64 * 1024));
    await tester.pump(const Duration(milliseconds: 200));
    expect(repository.counts['interrupted'], isNull);
    controller.text = '{"kept":1,$keys}';
    await tester.pumpWidget(const SizedBox());
    await waitForLearning(tester, 'kept');
    expect(repository.counts, {'name': 8, 'nationality': 2, 'kept': 1});
    await tester.pump(const Duration(milliseconds: 500));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a replacement dictionary starts from the current document', (
    tester,
  ) async {
    await mount(tester);
    controller.text = '{"loaded":1';
    final prior = repository;
    addTearDown(dictionary.close);
    repository = _Dictionary();
    dictionary = BodyFieldDictionaryCubit(repository);
    await mount(tester);
    controller.text = '{"loaded":1,"newField":1}';
    await tester.pump(const Duration(milliseconds: 250));
    expect(prior.counts['loaded'], isNull);
    expect(repository.counts['loaded'], isNull);
    expect(repository.counts['newField'], 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'large field learning abandons an editor replaced during a scan',
    (tester) async {
      final start = '[${'{"n":1},' * 24000}{"n":2';
      controller.text = start;
      await mount(tester);
      controller.text = '$start,"abandoned":1';
      await tester.pump(const Duration(milliseconds: 200));
      final old = controller;
      controller = createJsonCodeController()..text = '{"restored":0';
      await mount(tester);
      old.dispose();
      controller.text = '{"restored":0,"fresh":1}';
      await tester.pump(const Duration(milliseconds: 250));
      await waitForLearning(tester, 'fresh');
      await tester.pumpAndSettle();
      expect(repository.counts['restored'], isNull);
      expect(repository.counts['abandoned'], isNull);
      expect(repository.counts['fresh'], 1);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  for (final multiline in [true, false]) {
    testWidgets(
      'near-tail completion preserves the suffix, multiline=$multiline',
      (tester) async {
        const count = 10000;
        final row = multiline ? '{"n":1},\n' : '{"n":1},';
        final prefix = '[${row * count}';
        controller.text = '$prefix{"na": 42}]';
        await mount(tester);
        controller.selection = CodeLineSelection.collapsed(
          index: multiline ? count : 0,
          offset: multiline ? 4 : prefix.length + 4,
        );
        await complete(tester);
        // No JSON prefix scan should run on the input event's synchronous path.
        expect(find.text('name'), findsNothing);
        for (var i = 0; i < 200 && find.text('name').evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(find.text('name'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(controller.text == '$prefix{"name": 42}]', isTrue);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 500));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }

  testWidgets(
    'rapid near-tail edits supersede the old prefix before accepting',
    (tester) async {
      final prefix = '[${'{"😀":1},\r\n' * 10000}{"na';
      controller.dispose();
      controller = CodeLineEditingController(
        options: const CodeLineOptions(lineBreak: TextLineBreak.crlf),
        spanBuilder: jsonHighlightSpanBuilder,
      )..text = '${prefix}me": 42}]';
      await mount(tester);
      controller.selection = const CodeLineSelection.collapsed(
        index: 10000,
        offset: 4,
      );
      await complete(tester);
      expect(find.text('name'), findsNothing);
      controller.replaceSelection('t');
      await tester.pump();
      for (
        var i = 0;
        i < 200 && find.text('nationality').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
        expect(find.text('name'), findsNothing);
      }
      expect(find.text('nationality'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(controller.text == '${prefix}tionality": 42}]', isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  for (final immediate in [false, true]) {
    testWidgets('Escape cancels a pending long token, immediate=$immediate', (
      tester,
    ) async {
      final prefix = '{"description":"${'x' * 500000}","na';
      final source = '${prefix}me": 42}';
      controller.text = source;
      await mount(tester);
      controller.selection = CodeLineSelection.collapsed(
        index: 0,
        offset: prefix.length,
      );
      await complete(tester, paint: !immediate);
      if (kIsWeb && !immediate) {
        // Even a fast browser must return control between slices.
        await tester.pump();
        expect(find.text('name'), findsNothing);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(find.text('name'), findsNothing);
      expect(controller.text == source, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  testWidgets(
    'late completion cannot reopen on a changed, hidden or disposed editor',
    (tester) async {
      final source = '[${'{"n":1},\n' * 10000}{"na": 42}]';
      controller.text = source;
      await mount(tester);
      const end = CodeLineSelection.collapsed(index: 10000, offset: 4);
      controller.selection = end;
      await complete(tester);
      controller.selection = const CodeLineSelection.collapsed(
        index: 0,
        offset: 0,
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      expect(find.text('name'), findsNothing);
      controller.selection = end;
      await complete(tester);
      await mount(tester, offstage: true);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await mount(tester);
      expect(find.text('name'), findsNothing);
      await complete(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(controller.text, source);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('manual completion ranks keys and inserts without losing value', (
    tester,
  ) async {
    controller.text = '{"na": 42}';
    await mount(tester);
    controller.selection = const CodeLineSelection.collapsed(
      index: 0,
      offset: 4,
    );
    await complete(tester);
    expect(find.text('name').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(controller.text, '{"name": 42}');
    expect(find.text('name').hitTestable(), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('learns added keys once and ignores caret moves and reopening', (
    tester,
  ) async {
    await mount(tester);
    controller.text = '{"accountId": 1, "nested": {"accountId": 2}}';
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(repository.counts['accountId'], 2);
    controller.selection = const CodeLineSelection.collapsed(
      index: 0,
      offset: 3,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(repository.counts['accountId'], 2);
    await tester.pumpWidget(const SizedBox());
    await mount(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(repository.counts['accountId'], 2);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('variable completion masks secrets and keeps paired braces', (
    tester,
  ) async {
    controller.text = '{"auth": "{{to}}"}';
    await mount(tester);
    controller.selection = const CodeLineSelection.collapsed(
      index: 0,
      offset: 13,
    );
    await complete(tester);
    expect(find.text('token').hitTestable(), findsOneWidget);
    expect(find.textContaining('secret-value'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(controller.text, '{"auth": "{{token}}"}');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('offstage edits do not leave a stale completion visible', (
    tester,
  ) async {
    controller.text = '{"na": 1}';
    await mount(tester);
    controller.selection = const CodeLineSelection.collapsed(
      index: 0,
      offset: 4,
    );
    await complete(tester);
    expect(find.text('name').hitTestable(), findsOneWidget);
    await mount(tester, offstage: true);
    controller.text = '{"value": true}';
    await tester.pump(const Duration(milliseconds: 300));
    await mount(tester);
    expect(find.text('name').hitTestable(), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  }, variant: TargetPlatformVariant.desktop());
  testWidgets('incomplete edits do not inflate later field frequencies', (
    tester,
  ) async {
    await mount(tester);
    controller.text = '{"first": 1, "second": 2}';
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(repository.counts['second'], 1);
    controller.text = '{"first: 1, "second": 2}';
    await tester.pump(const Duration(milliseconds: 300));
    controller.text = '{"first": 1, "second": 2}';
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(repository.counts['second'], 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('closing before debounce still retains a completed field', (
    tester,
  ) async {
    await mount(tester);
    controller.text = '{"quickField": 1}';
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
    expect(repository.counts['quickField'], 1);
  }, variant: TargetPlatformVariant.desktop());
}
