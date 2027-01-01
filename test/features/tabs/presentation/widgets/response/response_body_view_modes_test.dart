import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/code_find_panel.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/response/large_response_text_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_view.dart';
import 'package:getman/main.dart' show buildAppShortcuts;
import 'package:re_editor/re_editor.dart';

// Lightweight fake blocs that only expose `state`. The pushable ones let a
// test simulate a re-send / setting flip after the initial pump.
class _FakeTabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  new(super._state);

  void push(TabsState next) => emit(next);

  @override
  bool get canReopenClosedTab => false;

  @override
  Future<void> flushPendingSaves() async {}
}

class _FakeCollectionsBloc extends Bloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc {
  new(super._state);

  @override
  Future<void> flushPendingSaves() async {}
}

class _FakeHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  new(super._state);
}

class _FakeSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  new(super._state);

  @override
  Future<void> flushPendingSaves() async {}

  void push(SettingsState next) => emit(next);
}

const _tabId = 'tab-modes';

HttpRequestTabEntity _tabWith(
  String body, {
  Map<String, String> headers = const {},
}) => HttpRequestTabEntity(
  tabId: _tabId,
  config: const HttpRequestConfigEntity(
    id: 'cfg-modes',
    url: 'https://api.example.com/data',
  ),
  response: HttpResponseEntity(
    statusCode: 200,
    body: body,
    headers: headers,
    durationMs: 10,
  ),
);

/// Pumps [ResponseBodyView] over pushable tabs/settings fakes and returns
/// them (plus the editor controller) so tests can drive follow-up states.
Future<({_FakeTabsBloc tabs, _FakeSettingsBloc settings})> _pump(
  WidgetTester tester, {
  required String body,
  required CodeLineEditingController controller,
  SettingsEntity settings = const SettingsEntity(),
  bool settle = true,
  VoidCallback? onSend,
  FocusNode? neighbor,
}) async {
  final tabsBloc = _FakeTabsBloc(TabsState(tabs: [_tabWith(body)]));
  final settingsBloc = _FakeSettingsBloc(SettingsState(settings: settings));
  addTearDown(tabsBloc.close);
  addTearDown(settingsBloc.close);
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<TabsBloc>.value(value: tabsBloc),
        BlocProvider<CollectionsBloc>(
          create: (_) => _FakeCollectionsBloc(CollectionsState()),
        ),
        BlocProvider<HistoryBloc>(
          create: (_) => _FakeHistoryBloc(const HistoryState()),
        ),
        BlocProvider<SettingsBloc>.value(value: settingsBloc),
      ],
      child: Shortcuts(
        shortcuts: {
          if (onSend != null) ...{
            ...buildAppShortcuts(useMeta: true),
            ...buildAppShortcuts(useMeta: false),
          },
        },
        child: MaterialApp(
          theme: resolveTheme(kClassicThemeId)(
            Brightness.light,
            isCompact: false,
          ),
          home: Actions(
            actions: {
              if (onSend != null)
                SendRequestIntent: CallbackAction<SendRequestIntent>(
                  onInvoke: (_) {
                    onSend();
                    return null;
                  },
                ),
            },
            child: Scaffold(
              bottomNavigationBar: neighbor == null
                  ? null
                  : TextField(focusNode: neighbor),
              body: ResponseBodyView(
                tabId: _tabId,
                responseController: controller,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  if (settle) await _settle(tester);
  return (tabs: tabsBloc, settings: settingsBloc);
}

/// Lets `compute`-based prettify/decode isolates finish (real async), then
/// flushes the resulting setStates — same pattern as the lazy-tree test.
Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 120)),
  );
  await _settleResponseWork(tester);
}

List<String> _mockClipboard(WidgetTester tester) {
  final clips = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        clips.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return clips;
}

// Isolate messages need real event-loop turns; fake-time pumpAndSettle alone
// cannot complete formatting followed by the viewer's background chunk index.
Future<void> _settleResponseWork(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        find.text('FORMATTING…').evaluate().isEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

void main() {
  group('Reading the next response in the same tab', () {
    final treeFilter = find.byKey(const ValueKey('tree_filter_field'));
    final findButton = find.byKey(const ValueKey('response_find_button'));

    final regular = find.descendant(
      of: find.byType(CodeFindPanel),
      matching: find.byType(TextField),
    );
    final window = find.byKey(const ValueKey('large_find_field'));
    const small = 'token\nmore\nmore';
    final large = 'token\nmore\n${'x' * kLargeResponseViewerChars}';
    final long = '${'x' * (maxRenderedLineChars + 10)}\nmore\ntoken';

    Future<void> waitForMatches(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await _settleResponseWork(tester);
    }

    testWidgets('Tree round trip resumes the last unsubmitted find query', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      await _pump(
        tester,
        controller: controller,
        body: '{"id":1,"name":"name"}',
      );
      await tester.tap(findButton);
      await _settleResponseWork(tester);
      await tester.enterText(regular, 'id');
      await waitForMatches(tester);
      expect(find.text('1/1'), findsOneWidget);
      await tester.enterText(regular, 'name');
      await tester.tap(find.byKey(const ValueKey('body_toggle_TREE')));
      await tester.pump();
      expect(regular, findsNothing);
      await tester.tap(find.byKey(const ValueKey('body_toggle_PRETTY')));
      await waitForMatches(tester);
      expect(tester.widget<TextField>(regular).controller!.text, 'name');
      expect(find.text('1/2'), findsOneWidget);
    });

    for (final oversized in [false, true]) {
      final body = oversized ? large : long;
      testWidgets(
        'crossing search thresholds keeps draft and focus, large=$oversized',
        (tester) async {
          final controller = createJsonCodeController();
          addTearDown(controller.dispose);
          final harness = await _pump(
            tester,
            controller: controller,
            body: small,
          );
          await tester.tap(findButton);
          await _settleResponseWork(tester);
          await tester.enterText(regular, 'token');
          const selection = TextSelection(baseOffset: 1, extentOffset: 3);
          tester.widget<TextField>(regular).controller!.selection = selection;
          // A different viewer replaces the editor inside the debounce.
          harness.tabs.push(TabsState(tabs: [_tabWith(body)]));
          await waitForMatches(tester);
          expect(window, findsOneWidget);
          final largeField = tester.widget<TextField>(window);
          expect(largeField.controller!.text, 'token');
          expect(largeField.controller!.selection, selection);
          expect(find.text('1/1'), findsOneWidget);
          expect(largeField.focusNode!.hasFocus, isTrue);
          await tester.enterText(window, 'more');
          harness.tabs.push(TabsState(tabs: [_tabWith(small)]));
          await waitForMatches(tester);
          expect(window, findsNothing);
          final restored = tester.widget<TextField>(regular);
          expect(restored.controller!.text, 'more');
          expect(restored.focusNode!.hasFocus, isTrue);
          expect(find.text('1/2'), findsOneWidget);
          expect(controller.text, small);
        },
      );

      testWidgets(
        'inactive search never takes focus when crossing, large=$oversized',
        (tester) async {
          final neighbor = FocusNode();
          final controller = createJsonCodeController();
          addTearDown(neighbor.dispose);
          addTearDown(controller.dispose);
          final harness = await _pump(
            tester,
            controller: controller,
            body: body,
            neighbor: neighbor,
          );
          await tester.tap(findButton);
          await _settleResponseWork(tester);
          await tester.enterText(window, 'more');
          await waitForMatches(tester);
          neighbor.requestFocus();
          await tester.pump();
          expect(neighbor.hasFocus, isTrue);
          harness.tabs.push(TabsState(tabs: [_tabWith(small)]));
          await waitForMatches(tester);
          expect(neighbor.hasFocus, isTrue);
          expect(tester.widget<TextField>(regular).controller!.text, 'more');
          expect(find.text('1/2'), findsOneWidget);
          harness.tabs.push(TabsState(tabs: [_tabWith(body)]));
          await waitForMatches(tester);
          expect(neighbor.hasFocus, isTrue);
          expect(tester.widget<TextField>(window).controller!.text, 'more');
          expect(find.text('1/1'), findsOneWidget);
        },
      );
    }

    testWidgets('dismissed window search stays closed after a smaller send', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final harness = await _pump(tester, controller: controller, body: small);
      await tester.tap(findButton);
      await _settleResponseWork(tester);
      await tester.enterText(regular, 'more');
      await waitForMatches(tester);
      harness.tabs.push(TabsState(tabs: [_tabWith(large)]));
      await waitForMatches(tester);
      expect(window, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settleResponseWork(tester);
      expect(window, findsNothing);
      harness.tabs.push(TabsState(tabs: [_tabWith(small)]));
      await waitForMatches(tester);
      expect(regular, findsNothing);
      expect(controller.text, small);
    });

    testWidgets(
      'dense response find paints visible hits and follows the latest send',
      (tester) async {
        final controller = createJsonCodeController();
        addTearDown(controller.dispose);
        const count = 4096;
        final harness = await _pump(
          tester,
          controller: controller,
          body: List.filled(count, 'token').join('\n'),
        );
        await _settleResponseWork(tester);
        await tester.tap(findButton);
        await tester.pump();
        final field = find.descendant(
          of: find.byType(CodeFindPanel),
          matching: find.byType(TextField),
        );
        await tester.enterText(field, 'token');
        await tester.pump(const Duration(milliseconds: 200));
        await _settleResponseWork(tester);
        final editor = tester.widget<JsonCodeEditor>(
          find.byType(JsonCodeEditor),
        );
        final finder = editor.findController!;
        expect(editor.readOnly, isTrue);
        expect(finder.value!.result!.matches, hasLength(count));
        expect(finder.allMatchSelections!.length, inInclusiveRange(2, 200));
        finder.previousMatch();
        await tester.pump();
        expect(finder.currentMatchSelection!.startIndex, count - 1);
        harness.tabs.push(TabsState(tabs: [_tabWith('new\ntoken')]));
        await _settleResponseWork(tester);
        expect(tester.widget<TextField>(field).controller!.text, 'token');
        expect(finder.value!.result!.matches, hasLength(1));
        expect(finder.currentMatchSelection!.startIndex, 1);
        expect(controller.text, 'new\ntoken');
      },
    );

    for (final large in [false, true]) {
      testWidgets(
        '${large ? 'Large' : 'Editor'} find forwards each send shortcut once',
        (tester) async {
          final controller = CodeLineEditingController();
          addTearDown(controller.dispose);
          var sends = 0;
          final filler = large ? 'x' * kLargeResponseViewerChars : '';
          await _pump(
            tester,
            controller: controller,
            body: 'needle\nneedle\n$filler',
            onSend: () => sends++,
          );
          await tester.tap(findButton);
          await tester.pump();
          final field = large
              ? find.byKey(const ValueKey('large_find_field'))
              : find.descendant(
                  of: find.byType(CodeFindPanel),
                  matching: find.byType(TextField),
                );
          await tester.enterText(field, 'needle');
          await tester.pump(const Duration(milliseconds: 200));
          await _settleResponseWork(tester);
          expect(find.text('1/2'), findsOneWidget);
          var expected = 0;
          for (final modifier in [
            LogicalKeyboardKey.metaLeft,
            LogicalKeyboardKey.controlLeft,
          ]) {
            await tester.sendKeyDownEvent(modifier);
            for (final key in [
              LogicalKeyboardKey.enter,
              LogicalKeyboardKey.numpadEnter,
            ]) {
              await tester.sendKeyEvent(key);
              await tester.pump();
              expected++;
              expect(sends, expected);
              expect(find.text('1/2'), findsOneWidget);
            }
            await tester.sendKeyUpEvent(modifier);
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(find.text('2/2'), findsOneWidget);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          await tester.pump();
          expect(find.text('1/2'), findsOneWidget);
          expect(sends, expected);
        },
      );
    }

    testWidgets('small TREE refresh skips a pending frame while formatting', (
      tester,
    ) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final harness = await _pump(
        tester,
        controller: controller,
        body: '{"user":{"details":{"id":1}}}',
      );
      await tester.tap(find.byKey(const ValueKey('body_toggle_TREE')));
      await tester.pump();
      await tester.tap(find.text('details'));
      await tester.pump();
      expect(find.text('1').hitTestable(), findsOneWidget);

      harness.tabs.push(
        TabsState(tabs: [_tabWith('{"user":{"details":{"id":2}}}')]),
      );
      await tester.pump(Duration.zero);
      expect(find.text('2').hitTestable(), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await _settle(tester);
      expect(find.text('2').hitTestable(), findsOneWidget);
      expect(controller.text, contains('"id": 2'));
    });

    testWidgets('TREE keeps filter selection through asynchronous re-decode', (
      tester,
    ) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final harness = await _pump(
        tester,
        controller: controller,
        body: '{"account":{"extra":{"name":"old"}}}',
      );
      await tester.tap(find.byKey(const ValueKey('body_toggle_TREE')));
      await tester.pump();
      await tester.tap(find.text('extra'));
      await tester.pump();
      expect(find.text('"old"').hitTestable(), findsOneWidget);
      await tester.enterText(treeFilter, 'nam');
      const selection = TextSelection(baseOffset: 0, extentOffset: 2);
      final filter = tester.widget<TextField>(treeFilter).controller!
        ..selection = selection;
      await tester.pump();
      final next =
          '{"account":{"extra":{"name":"new"}},'
          '"pad":"${'x' * kTreeInlineDecodeLimit}"}';
      harness.tabs.push(TabsState(tabs: [_tabWith(next)]));
      await tester.pump(Duration.zero);
      expect(find.text('"old"').hitTestable(), findsNothing);
      expect(tester.widget<TextField>(treeFilter).controller, same(filter));
      // Pretty text can finish indexing after the visible tree on web.
      // Wait for both views before disposing their pending worker tasks.
      for (var i = 0; i < 200; i++) {
        if (find.text('"new"').evaluate().isNotEmpty &&
            controller.text.contains('"new"')) {
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(find.text('"new"').hitTestable(), findsOneWidget);
      expect(controller.text, contains('"new"'));
      expect(find.text('pad'), findsNothing);
      expect(filter.text, 'nam');
      expect(filter.selection, selection);
      expect(tester.widget<TextField>(treeFilter).focusNode!.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(filter.text, isEmpty);
      expect(find.text('pad').hitTestable(), findsOneWidget);
      expect(find.text('"new"').hitTestable(), findsOneWidget);
    });

    testWidgets(
      'TREE discards an older pending decode when a newer send wins',
      (tester) async {
        final controller = CodeLineEditingController();
        addTearDown(controller.dispose);
        final harness = await _pump(
          tester,
          controller: controller,
          body: '{"user":{"details":{"id":1}}}',
        );
        await tester.tap(find.byKey(const ValueKey('body_toggle_TREE')));
        await tester.pump();
        await tester.tap(find.text('details'));
        await tester.pump();
        expect(find.text('id').hitTestable(), findsOneWidget);
        final stale = '{"large":"${'x' * kTreeInlineDecodeLimit}"}';
        harness.tabs.push(TabsState(tabs: [_tabWith(stale)]));
        // Deliver both responses before a frame. An inline browser decode
        // can otherwise display the intermediate tree and retire its paths.
        await tester.idle();
        harness.tabs.push(
          TabsState(tabs: [_tabWith('{"user":{"details":{"id":3}}}')]),
        );
        await _settle(tester);
        expect(find.text('3').hitTestable(), findsOneWidget);
        expect(find.text('large'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('large find stays open, rescans and keeps its match ordinal', (
      tester,
    ) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final filler = 'x' * (kLargeResponseViewerChars + 1);
      final harness = await _pump(
        tester,
        controller: controller,
        body: 'needle${filler}needle old',
      );
      await tester.tap(findButton);
      await tester.pump();
      final field = find.byKey(const ValueKey('large_find_field'));
      await tester.enterText(field, 'needle');
      await tester.pump(const Duration(milliseconds: 200));
      await _settleResponseWork(tester);
      await tester.tap(find.byKey(const ValueKey('large_find_next')));
      await tester.pump();
      expect(find.text('2/2'), findsOneWidget);
      harness.tabs.push(
        TabsState(tabs: [_tabWith('needle${filler}needle new needle')]),
      );
      await tester.pump();
      expect(field.hitTestable(), findsOneWidget);
      expect(tester.widget<TextField>(field).controller!.text, 'needle');
      final window = find.byKey(const ValueKey('large_find_window_text'));
      expect(window, findsNothing);
      await _settleResponseWork(tester);
      expect(find.text('2/3'), findsOneWidget);
      expect(
        tester.widget<SelectableText>(window).textSpan!.toPlainText(),
        contains('new needle'),
      );
      await tester.tap(field);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(field, findsNothing);
      await _settleResponseWork(tester);
      expect(find.byType(LargeResponseTextView), findsOneWidget);
    });

    testWidgets('an editor find stays open while an updated body is searched', (
      tester,
    ) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final harness = await _pump(
        tester,
        controller: controller,
        body: 'old\nneedle\nneedle',
      );
      await tester.tap(findButton);
      await tester.pump();
      final field = find.descendant(
        of: find.byType(CodeFindPanel),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, 'needle');
      await tester.pump(const Duration(milliseconds: 200));
      await _settleResponseWork(tester);
      expect(find.text('1/2'), findsOneWidget);
      harness.tabs.push(TabsState(tabs: [_tabWith('needle')]));
      // Deliver the bloc event before drawing the first frame.
      await tester.pump(Duration.zero);
      expect(controller.text, 'needle');
      expect(find.text('1/2'), findsNothing);
      expect(tester.widget<TextField>(field).controller!.text, 'needle');
      await _settleResponseWork(tester);
      expect(find.text('1/1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('a newer response wins during large line preparation', (
    tester,
  ) async {
    final controller = CodeLineEditingController();
    addTearDown(controller.dispose);
    final state = await _pump(
      tester,
      controller: controller,
      body: 'payload line\n' * 30000,
      settle: false,
    );
    state.tabs.push(TabsState(tabs: [_tabWith('latest')]));
    await tester.pump();
    expect(controller.text, 'latest');
    await _settleResponseWork(tester);
    expect(controller.text, 'latest');
  });

  group('Copy during JSON formatting', () {
    testWidgets(
      'copies current raw response before initial formatting finishes',
      (tester) async {
        final controller = CodeLineEditingController();
        addTearDown(controller.dispose);
        final clips = _mockClipboard(tester);
        // Exercise a pending worker job on both native and web. Small
        // JSON can complete synchronously on the browser's first frame.
        final raw = '{"current":1}${' ' * 8192}';
        await _pump(tester, body: raw, controller: controller, settle: false);
        expect(controller.text, isEmpty, reason: 'Formatting is still pending');
        await tester.tap(find.byTooltip('Copy response'));
        await tester.pump();
        expect(clips, [raw]);
        expect(find.byIcon(Icons.check), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);

        await _settle(tester);
        await tester.tap(find.byTooltip('Copy response'));
        await tester.pump();
        expect(clips.last, '{\n    "current": 1\n}');
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('copies new raw response instead of stale formatted response', (
      tester,
    ) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final clips = _mockClipboard(tester);
      final harness = await _pump(
        tester,
        body: '{"old":1}',
        controller: controller,
      );
      final raw = '{"new":2}${' ' * 8192}';
      harness.tabs.push(TabsState(tabs: [_tabWith(raw)]));
      await tester.pump();
      expect(
        controller.text,
        '{\n    "old": 1\n}',
        reason: 'The new response is still formatting in its isolate',
      );
      await tester.tap(find.byTooltip('Copy response'));
      await tester.pump();
      expect(clips, [raw]);

      await _settle(tester);
      await tester.tap(find.byTooltip('Copy response'));
      await tester.pump();
      expect(clips.last, '{\n    "new": 2\n}');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('PRETTY / RAW toggle', () {
    testWidgets('RAW shows the verbatim body; PRETTY re-prettifies', (
      tester,
    ) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      await _pump(tester, body: '{"a":1}', controller: controller);

      expect(
        controller.text,
        contains('\n'),
        reason: 'PRETTY (default) renders prettified multi-line JSON',
      );

      await tester.tap(find.byKey(const ValueKey('body_toggle_RAW')));
      await _settle(tester);
      expect(controller.text, '{"a":1}');

      await tester.tap(find.byKey(const ValueKey('body_toggle_PRETTY')));
      await _settle(tester);
      expect(controller.text, contains('\n'));
      expect(controller.text, contains('"a"'));
    });

    testWidgets(
      'the over-1-MB placeholder stays verbatim and TREE is disabled',
      (tester) async {
        final controller = CodeLineEditingController();
        addTearDown(controller.dispose);
        await _pump(
          tester,
          body: kResponseBodyTooLargePlaceholder,
          controller: controller,
        );

        expect(controller.text, kResponseBodyTooLargePlaceholder);
        // Disabled TREE is wrapped in an explanatory Tooltip.
        expect(
          find.ancestor(
            of: find.byKey(const ValueKey('body_toggle_TREE')),
            matching: find.byType(Tooltip),
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('TREE decode fallbacks', () {
    testWidgets(
      'malformed JSON-looking body falls back to PRETTY with a snackbar',
      (tester) async {
        final controller = CodeLineEditingController();
        addTearDown(controller.dispose);
        await _pump(tester, body: '{oops!', controller: controller);

        // The cheap shape probe enables TREE optimistically…
        final treeFinder = find.byKey(const ValueKey('body_toggle_TREE'));
        expect(
          find.ancestor(of: treeFinder, matching: find.byType(Tooltip)),
          findsNothing,
        );

        // …but the real decode fails on tap and PRETTY takes back over.
        await tester.tap(treeFinder);
        await tester.pump();

        expect(find.text('Not a JSON object/array'), findsOneWidget);
        expect(find.byType(JsonCodeEditor), findsOneWidget);
        expect(
          find.ancestor(of: treeFinder, matching: find.byType(Tooltip)),
          findsOneWidget,
          reason: 'TREE must be disabled after the failed decode',
        );
        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets('TREE renders a JSON body over 64 KiB', (tester) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      // > kTreeInlineDecodeLimit but < kLargeResponseViewerChars.
      final body = '[${List.filled(5000, '"aaaaaaaaaaaaaa"').join(',')}]';
      assert(body.length > kTreeInlineDecodeLimit, 'must take compute path');
      assert(body.length < kLargeResponseViewerChars, 'must stay sub-large');
      await _pump(tester, body: body, controller: controller);

      await tester.tap(find.byKey(const ValueKey('body_toggle_TREE')));
      await tester.pump();
      if (kIsWeb) {
        // compute uses the browser event loop and can finish in this frame.
        expect(find.text('[0]'), findsOneWidget);
      } else {
        expect(
          find.byType(CircularProgressIndicator),
          findsOneWidget,
          reason: 'background decode shows a spinner first',
        );
      }

      await _settle(tester);
      expect(find.text('[0]'), findsOneWidget);
    });
  });

  group('response / settings changes re-sync the body', () {
    testWidgets('a re-sent response with a new body updates the editor', (
      tester,
    ) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final blocs = await _pump(
        tester,
        body: '{"a":1}',
        controller: controller,
      );

      blocs.tabs.push(TabsState(tabs: [_tabWith('{"b":2}')]));
      await _settle(tester);

      expect(controller.text, contains('"b"'));
      expect(controller.text, isNot(contains('"a"')));
    });

    testWidgets('a body change while viewing TREE re-decodes the tree', (
      tester,
    ) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final blocs = await _pump(
        tester,
        body: '{"first":1}',
        controller: controller,
      );

      await tester.tap(find.byKey(const ValueKey('body_toggle_TREE')));
      await _settleResponseWork(tester);
      expect(find.text('first'), findsOneWidget);

      blocs.tabs.push(TabsState(tabs: [_tabWith('{"second":2}')]));
      await _settle(tester);

      expect(find.text('second'), findsOneWidget);
      expect(find.text('first'), findsNothing);
    });

    testWidgets('a content-type flip to image reroutes to the media panel '
        'even when body text and bytes identity are unchanged', (tester) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final blocs = await _pump(tester, body: 'hello', controller: controller);
      expect(find.byType(JsonCodeEditor), findsOneWidget);

      // Same body string, same (null) bodyBytes identity — only the
      // content-type header changes. The buildWhen gate must still fire.
      blocs.tabs.push(
        TabsState(
          tabs: [
            _tabWith('hello', headers: const {'content-type': 'image/png'}),
          ],
        ),
      );
      await _settleResponseWork(tester);

      expect(
        find.byKey(const ValueKey('media_preview_placeholder')),
        findsOneWidget,
        reason: 'image content-type without live bytes → media placeholder',
      );
      expect(find.byType(JsonCodeEditor), findsNothing);
    });

    testWidgets(
      'flipping alwaysPrettifyLargeResponses re-renders the current body '
      'without a re-send',
      (tester) async {
        final controller = CodeLineEditingController();
        addTearDown(controller.dispose);
        final big = 'x' * (kLargeResponseViewerChars + 10);
        final blocs = await _pump(tester, body: big, controller: controller);

        expect(find.byType(LargeResponseTextView), findsOneWidget);
        expect(find.byType(JsonCodeEditor), findsNothing);

        blocs.settings.push(
          const SettingsState(
            settings: SettingsEntity(alwaysPrettifyLargeResponses: true),
          ),
        );
        await _settleResponseWork(tester);
        expect(find.byType(JsonCodeEditor), findsOneWidget);
        expect(find.byType(LargeResponseTextView), findsNothing);

        blocs.settings.push(const SettingsState(settings: SettingsEntity()));
        await _settleResponseWork(tester);
        expect(find.byType(LargeResponseTextView), findsOneWidget);
        expect(find.byType(JsonCodeEditor), findsNothing);
      },
    );
  });

  group('11.3 MB response regression', () {
    testWidgets('prettify formats the full JSON without loading the editor', (
      tester,
    ) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final clips = _mockClipboard(tester);
      final body = '{"description":"${'x' * 11300000}","total":42}';
      await _pump(tester, body: body, controller: controller);
      await tester.tap(find.text('PRETTIFY ANYWAY'));
      await tester.pump();
      // The preview index can still be pending after formatting finishes.
      await _settleResponseWork(tester);
      await tester.tap(find.byTooltip('Copy response'));
      await tester.pump();
      expect(
        clips.single.substring(0, 24),
        startsWith('{\n    "description":'),
      );
      expect(
        clips.single.substring(clips.single.length - 20),
        endsWith('"total": 42\n}'),
      );
      expect(controller.text, isEmpty);
      expect(find.byType(JsonCodeEditor), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets(
      'plain preview never lays out the entire preview as one paragraph',
      (tester) async {
        final controller = CodeLineEditingController();
        addTearDown(controller.dispose);
        await _pump(
          tester,
          body: '{"description":"${'x' * 11300000}"}',
          controller: controller,
        );
        final chunks = find.descendant(
          of: find.byType(LargeResponseTextView),
          matching: find.byType(Text),
        );
        final paragraphs = tester.widgetList<Text>(chunks).toList();
        expect(paragraphs, isNotEmpty);
        expect(
          paragraphs.every((text) => text.data!.length <= 4096),
          isTrue,
          reason: 'A single 256 KiB paragraph blocks layout and search opening',
        );
        expect(
          paragraphs.fold<int>(0, (sum, text) => sum + text.data!.length),
          lessThan(20000),
        );
      },
    );
  });

  group('large plain-text mode', () {
    testWidgets('Copy copies the full verbatim body, not the preview', (
      tester,
    ) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final clips = _mockClipboard(tester);
      final big = 'x' * (kLargeResponseViewerChars + 123);
      await _pump(tester, body: big, controller: controller);

      await tester.tap(find.byTooltip('Copy response'));
      await tester.pump();

      expect(clips, hasLength(1));
      expect(clips.single.length, big.length);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('SHOW FULL reveals the whole body', (tester) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final big = 'x' * (kLargeResponseViewerChars + 5);
      await _pump(tester, body: big, controller: controller);

      String shownText() => tester
          .widget<LargeResponseTextView>(find.byType(LargeResponseTextView))
          .text;
      expect(shownText().length, kLargeResponsePreviewChars);

      await tester.tap(find.text('SHOW FULL'));
      await _settleResponseWork(tester);

      expect(shownText().length, big.length);
      expect(find.text('SHOW FULL'), findsNothing);
    });

    testWidgets('alwaysPrettify formats JSON above the highlighting cap', (
      tester,
    ) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final huge = '{"value":"${'x' * (kMaxHighlightChars + 10)}"}';
      await _pump(
        tester,
        body: huge,
        controller: controller,
        settings: const SettingsEntity(alwaysPrettifyLargeResponses: true),
      );
      for (
        var i = 0;
        i < 200 && find.text('FORMATTING…').evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      final view = tester.widget<LargeResponseTextView>(
        find.byType(LargeResponseTextView),
      );
      expect(view.text.substring(0, 20), startsWith('{\n    "value":'));
      expect(controller.text, isEmpty);
      expect(find.byType(JsonCodeEditor), findsNothing);
      expect(find.text('PRETTIFY ANYWAY'), findsNothing);
    });

    testWidgets('formatted output above the cap never enters the editor', (
      tester,
    ) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      // Input <3 MiB, formatted output >3 MiB: the guard must use output size.
      final body = '[${List.filled(500000, '0').join(',')}]';
      await _pump(tester, body: body, controller: controller);
      await tester.tap(find.text('PRETTIFY ANYWAY'));
      await _settleResponseWork(tester);
      expect(find.byType(JsonCodeEditor), findsNothing);
      expect(controller.text, isEmpty);
      expect(
        tester
            .widget<LargeResponseTextView>(find.byType(LargeResponseTextView))
            .text
            .length,
        greaterThan(kMaxHighlightChars),
      );
    });

    testWidgets('no prettify-cap note when the setting is off', (tester) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final huge = 'x' * (kMaxHighlightChars + 10);
      await _pump(tester, body: huge, controller: controller);

      expect(find.byKey(const ValueKey('prettify_cap_note')), findsNothing);
    });

    testWidgets('PRETTIFY ANYWAY under the cap opts into the editor', (
      tester,
    ) async {
      final controller = CodeLineEditingController();
      addTearDown(controller.dispose);
      final big = 'x' * (kLargeResponseViewerChars + 10);
      await _pump(tester, body: big, controller: controller);

      await tester.tap(find.text('PRETTIFY ANYWAY'));
      await _settle(tester);

      expect(find.byType(JsonCodeEditor), findsOneWidget);
      expect(find.textContaining('HIGHLIGHTING ENABLED'), findsOneWidget);
      expect(find.text('PRETTIFY ANYWAY'), findsNothing);
    });
  });

  group('editor controller replacement', () {
    testWidgets('a swapped-in controller keeps find working', (tester) async {
      final controllerA = CodeLineEditingController();
      addTearDown(controllerA.dispose);
      await _pump(tester, body: '{"a":1}', controller: controllerA);

      // Re-pump the same tree with a fresh controller — the state must
      // rebuild its CodeFindController over the new editor controller.
      final controllerB = CodeLineEditingController();
      addTearDown(controllerB.dispose);
      await _pump(tester, body: '{"a":1}', controller: controllerB);

      await tester.tap(find.byKey(const ValueKey('response_find_button')));
      await _settleResponseWork(tester);

      expect(
        find.descendant(
          of: find.byType(CodeFindPanel),
          matching: find.byType(TextField),
        ),
        findsOneWidget,
      );
    });
  });
}
