// Control clipboard replies independently of the conversion and modal route.
// No platform clipboard contents or actual tool operations are needed.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/developer_toolbox/domain/developer_tool.dart';
import 'package:getman/features/developer_toolbox/presentation/developer_toolbox_dialog.dart';
import 'package:getman/l10n/l10n.dart';

class _Tools implements ToolboxRepository {
  final seen = <String>[];
  Completer<ToolResults>? pending;

  @override
  Future<ToolResults> convert(ToolInput input) async {
    seen.add(input.text);
    return await pending?.future ?? {ToolOutput.result: 'Result ${input.text}'};
  }
}

class _Clipboard {
  new(WidgetTester tester) {
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        switch (call.method) {
          case 'Clipboard.getData':
            final read = Completer<String?>();
            reads.add(read);
            final text = await read.future;
            return text == null ? null : {'text': text};
          case 'Clipboard.hasStrings':
            return {'value': true};
          case 'Clipboard.setData':
            fail('Paste must not write to the clipboard');
        }
        return null;
      });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  }

  final reads = <Completer<String?>>[];

  void replyLate({required bool denied}) {
    if (denied) {
      deny();
    } else {
      reads.single.complete('late');
    }
  }

  void deny([int index = 0]) => reads[index].completeError(
    PlatformException(code: 'blocked', message: 'synthetic-detail'),
  );
}

void main() {
  final field = find.byKey(const ValueKey('toolbox_input'));
  final paste = find.byIcon(Icons.content_paste).hitTestable();
  final picker = find.byKey(const ValueKey('toolbox_picker'));
  late _Tools tools;

  TextEditingController input(WidgetTester tester) =>
      tester.widget<TextField>(field).controller!;

  Future<_Clipboard> open(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    bool anchored = false,
    bool phone = false,
    String? selection = 'first',
    Completer<ToolResults>? pending,
  }) async {
    final clipboard = _Clipboard(tester);
    tools = _Tools()..pending = pending;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = phone
        ? const Size(360, 700)
        : const Size(1100, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepositoryProvider.value(
        value: RunDeveloperTool(tools),
        child: MaterialApp(
          theme: resolveThemeData(
            'classic',
            Brightness.light,
            isCompact: false,
          ),
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(phone ? 1.5 : 1)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => DeveloperToolboxDialog.show(
                  context,
                  initial: DeveloperTool.url,
                  selection: selection,
                  anchor: anchored ? const Offset(360, 290) : null,
                ),
                child: const Text('Open toolbox'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open toolbox'));
    await tester.pumpAndSettle();
    expect(clipboard.reads, isEmpty);
    return clipboard;
  }

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets(
      '$locale denied paste is local, announced once and recoverable',
      (tester) async {
        final clipboard = await open(
          tester,
          locale: locale,
          phone: locale.languageCode == 'pt',
          anchored: locale.languageCode == 'es',
        );
        final strings = lookupAppLocalizations(locale);
        final error = find.text(strings.pasteFailed);
        await tester.showKeyboard(field);
        final focus = FocusManager.instance.primaryFocus;
        final before = input(tester)
          ..selection = const TextSelection(baseOffset: 1, extentOffset: 4);
        final value = before.value;
        await tester.pump();
        await tester.tap(paste, kind: PointerDeviceKind.mouse);
        await tester.pump();
        clipboard.deny();
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(error.hitTestable(), findsOneWidget);
        expect(
          tester.getSemantics(error),
          isSemantics(label: strings.pasteFailed, isLiveRegion: true),
        );
        expect(find.semantics.byLabel(strings.pasteFailed), findsOne);
        expect(find.textContaining('synthetic-detail'), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        expect(find.text(strings.toolInvalid), findsNothing);
        expect(input(tester).value, value);
        expect(FocusManager.instance.primaryFocus, same(focus));
        expect(find.text('Result first'), findsOneWidget);
        expect(tools.seen, ['first']);

        await tester.tap(paste);
        await tester.pump();
        expect(error, findsNothing);
        clipboard.reads.last.complete('retry');
        await tester.pump();
        expect(input(tester).text, 'retry');
        expect(tools.seen, ['first', 'retry']);
        await tester.pumpAndSettle();
        expect(find.text('Result retry'), findsOneWidget);
      },
    );
  }

  for (final olderFirst in [true, false]) {
    testWidgets('only the latest paste converts, olderFirst=$olderFirst', (
      tester,
    ) async {
      final clipboard = await open(tester);
      await tester.tap(paste);
      await tester.tap(paste);
      expect(clipboard.reads, hasLength(2));
      if (olderFirst) {
        clipboard.reads.first.complete('older');
        await tester.pump();
        expect(input(tester).text, 'first');
      }
      clipboard.reads.last.complete('latest');
      await tester.pump();
      if (!olderFirst) {
        clipboard.reads.first.complete('older');
        await tester.pump();
      }
      expect(input(tester).text, 'latest');
      expect(tools.seen, ['first', 'latest']);
      expect(find.text('Result latest'), findsOneWidget);
    });
  }

  testWidgets('a failed newer read does not revive the first paste', (
    tester,
  ) async {
    final pending = Completer<ToolResults>();
    final clipboard = await open(tester, pending: pending);
    await tester.tap(paste);
    await tester.tap(paste);
    clipboard.deny(1);
    await tester.pump();
    expect(find.text(english.pasteFailed), findsOneWidget);
    pending.complete({ToolOutput.result: 'Earlier conversion'});
    clipboard.reads.first.complete('late');
    await tester.pump();
    expect(find.text('Earlier conversion'), findsOneWidget);
    expect(input(tester).text, 'first');
    await tester.enterText(field, 'edit');
    await tester.pump();
    expect(find.text(english.pasteFailed), findsNothing);
    await tester.pumpAndSettle();
  });

  for (final text in <String?>[null, '']) {
    testWidgets(
      'a ${text == null ? "non-text" : "blank"} clipboard preserves the input',
      (tester) async {
        final clipboard = await open(tester);
        await tester.tap(paste);
        clipboard.reads.single.complete(text);
        await tester.pump();
        expect(input(tester).text, 'first');
        expect(find.text('Result first'), findsOneWidget);
        expect(tools.seen, ['first']);
      },
    );
  }

  testWidgets('changing just the selection retires an old read', (
    tester,
  ) async {
    final clipboard = await open(tester);
    await tester.tap(paste);
    await tester.showKeyboard(field);
    final controller = input(tester)
      ..selection = const TextSelection(baseOffset: 2, extentOffset: 4);
    final selected = controller.value;
    await tester.pump();
    clipboard.reads.single.complete('late');
    await tester.pump();
    expect(controller.value, selected);
    expect(tools.seen, ['first']);
  });

  testWidgets(
    'the keyboard can retry a denied paste without leaving the button',
    (tester) async {
      final clipboard = await open(tester, selection: null);
      final focus = Focus.of(tester.element(paste))..requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      clipboard.deny();
      await tester.pump();
      expect(find.text(english.pasteFailed).hitTestable(), findsOneWidget);
      expect(focus.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(clipboard.reads, hasLength(2));
      clipboard.reads.last.complete(' fresh ');
      await tester.pump();
      expect(input(tester).text, ' fresh ');
      expect(tools.seen, [' fresh ']);
      expect(find.text(english.pasteFailed), findsNothing);
    },
  );

  testWidgets('choosing a different operation retires the previous paste', (
    tester,
  ) async {
    final clipboard = await open(tester);
    await tester.tap(paste);
    final encode = find.byKey(const ValueKey('toolbox_encode'));
    await tester.tap(encode);
    await tester.pump();
    clipboard.reads.single.complete('late');
    await tester.pump();
    expect(tester.widget<ChoiceChip>(encode).selected, isTrue);
    expect(input(tester).text, 'first');
    expect(tools.seen, ['first', 'first']);
  });

  testWidgets('a denial behind the tool picker stays silent', (tester) async {
    final clipboard = await open(tester);
    await tester.tap(paste);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    clipboard.deny();
    await tester.pump();
    expect(find.text(english.pasteFailed), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(paste, findsOneWidget);
    expect(find.text(english.pasteFailed), findsNothing);
    expect(input(tester).text, 'first');
  });

  for (final deny in [true, false]) {
    testWidgets('an edit survives a late reply, denied=$deny', (tester) async {
      final clipboard = await open(tester);
      await tester.tap(paste);
      await tester.enterText(field, 'typing');
      await tester.pump();
      final typed = input(tester).value;
      clipboard.replyLate(denied: deny);
      await tester.pump();
      expect(input(tester).value, typed);
      expect(find.text(english.pasteFailed), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tools.seen, ['first', 'typing']);
    });

    testWidgets(
      'a new tool keeps its own choice and selected text, denied=$deny',
      (tester) async {
        final clipboard = await open(tester, anchored: true);
        await tester.tap(paste);
        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.text(english.toolJson).last);
        await tester.pumpAndSettle();
        clipboard.replyLate(denied: deny);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('toolbox_format')).hitTestable(),
          findsOneWidget,
        );
        expect(input(tester).text, 'first');
        expect(find.text(english.pasteFailed), findsNothing);
        expect(tools.seen, ['first', 'first']);
      },
    );

    testWidgets('a closing route cannot consume a reply, denied=$deny', (
      tester,
    ) async {
      final clipboard = await open(tester);
      await tester.tap(paste);
      await tester.tap(find.text(english.close));
      // The dialog is still mounted for the reverse animation.
      expect(field, findsOneWidget);
      clipboard.replyLate(denied: deny);
      await tester.pump();
      expect(tools.seen, ['first']);
      expect(find.text(english.pasteFailed), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Open toolbox').hitTestable(), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    });
  }
}
