import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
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
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/core/utils/large_response_text.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_semantics.dart';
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
import 'package:getman/features/tabs/presentation/widgets/response/response_action_target.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_controls.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_large_body_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_reading_position.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:getman/main.dart' show buildAppShortcuts;
import 'package:re_editor/re_editor.dart';

import '../../../../../support/saved_collections_bloc.dart';
import '../../../../../support/test_file_picker.dart';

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
  int statusCode = 200,
  Map<String, String> headers = const {},
  int? textByteLength,
}) => HttpRequestTabEntity(
  tabId: _tabId,
  config: const HttpRequestConfigEntity(
    id: 'cfg-modes',
    url: 'https://api.example.com/data',
  ),
  response: HttpResponseEntity(
    statusCode: statusCode,
    body: body,
    headers: headers,
    textByteLength: textByteLength,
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
  bool restoreTree = false,
  Locale? locale,
  VoidCallback? onSend,
  FocusNode? neighbor,
  ValueNotifier<bool>? offstage,
}) async {
  final state = TabsState(
    tabs: [_tabWith(body)],
    openings: {if (restoreTree) _tabId: Object()},
  );
  if (restoreTree) {
    ResponseReadingPosition.of(responseActionTarget(state, _tabId))!.tree =
        ResponseTreePosition();
  }
  final tabsBloc = _FakeTabsBloc(state);
  final settingsBloc = _FakeSettingsBloc(SettingsState(settings: settings));
  addTearDown(tabsBloc.close);
  addTearDown(settingsBloc.close);
  final view = ResponseBodyView(tabId: _tabId, responseController: controller);
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<TabsBloc>.value(value: tabsBloc),
        BlocProvider<CollectionsBloc>(
          create: (_) => SavedCollectionsBloc(CollectionsState()),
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
          locale: locale,
          localizationsDelegates: locale == null
              ? null
              : AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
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
              body: offstage == null
                  ? view
                  : ValueListenableBuilder<bool>(
                      valueListenable: offstage,
                      child: view,
                      builder: (context, hidden, child) => Offstage(
                        offstage: hidden,
                        child: TickerMode(enabled: !hidden, child: child!),
                      ),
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
  final formatting = find.byWidgetPredicate(
    (widget) => widget is ResponseLargeBodyView && widget.formatting,
  );
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        formatting.evaluate().isEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

void _testRestoredTreePreparation() {
  group('Restored TREE preparation', () {
    final filter = find.byKey(const ValueKey('tree_filter_field'));
    final controls = find.byType(ResponseBodyControls);
    String output(WidgetTester tester) =>
        tester.widget<ResponseBodyControls>(controls).getCopyableText();

    testWidgets('PRETTY and TREE expose the same configured line endings', (
      tester,
    ) async {
      final controller = CodeLineEditingController(
        options: const CodeLineOptions(lineBreak: TextLineBreak.crlf),
      );
      addTearDown(controller.dispose);
      await _pump(
        tester,
        body: '{\r"escaped":"\\u003c","n":1e+10\r\n}\n',
        controller: controller,
        restoreTree: true,
      );
      final copied = output(tester);
      expect(copied, '{\r\n    "escaped": "\\u003c",\r\n    "n": 1e+10\r\n}');
      expect(controller.text, isEmpty);
      await tester.tap(find.byKey(const ValueKey('body_toggle_PRETTY')));
      await _settle(tester);
      expect(controller.text, copied);
    });

    testWidgets('a failed decode prepares the actual editor and its text', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final body = '{\r\n"bad":"${'x' * kTreeInlineDecodeLimit}"\r?}';
      await _pump(
        tester,
        body: body,
        controller: controller,
        restoreTree: true,
        locale: const Locale('pt'),
      );
      expect(filter, findsNothing);
      expect(find.byType(JsonCodeEditor).hitTestable(), findsOneWidget);
      expect(find.text('Não é um objeto ou lista JSON'), findsOneWidget);
      expect(
        controller.text == body.replaceAll('\r\n', '\n').replaceAll('\r', '\n'),
        isTrue,
      );
      expect(output(tester) == controller.text, isTrue);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
      'text mode selected before decode wins even after replacement',
      (tester) async {
        final controller = createJsonCodeController();
        addTearDown(controller.dispose);
        final body = '{\r\n"old":"${'x' * kTreeInlineDecodeLimit}"\r}';
        final harness = await _pump(
          tester,
          body: body,
          controller: controller,
          restoreTree: true,
          settle: false,
          locale: const Locale('es'),
        );
        expect(find.text('ÁRBOL'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('body_toggle_RAW')));
        await tester.pump();
        expect(output(tester) == body, isTrue);
        const current = '{\r\n"nuevo":"reciente"\r}';
        harness.tabs.push(
          harness.tabs.state.copyWith(tabs: [_tabWith(current)]),
        );
        await tester.pump();
        expect(output(tester), current);
        await _settle(tester);
        expect(filter, findsNothing);
        expect(controller.text, '{\n"nuevo":"reciente"\n}');
        expect(output(tester), current);
        expect(controller.canUndo, isFalse);
      },
    );

    testWidgets('a new opening abandons a pending restoration', (tester) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final harness = await _pump(
        tester,
        body: '{"old":"${'x' * kTreeInlineDecodeLimit}"}',
        controller: controller,
        restoreTree: true,
        settle: false,
      );
      harness.tabs.push(
        harness.tabs.state.copyWith(
          openings: {_tabId: Object()},
          tabs: [_tabWith('{"latest":2}')],
        ),
      );
      await tester.pump();
      expect(filter, findsNothing);
      await _settle(tester);
      expect(output(tester), '{\n    "latest": 2\n}');
      expect(controller.text, output(tester));
      expect(controller.canUndo, isFalse);
    });

    testWidgets('expansion above the highlight cap keeps the full result', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final rows = List.filled(180000, '0').join(',');
      final body = '{"outer":{"inner":{"items":[$rows]}}}';
      expect(body.length, lessThan(kLargeResponseViewerChars));
      await _pump(
        tester,
        body: body,
        controller: controller,
        restoreTree: true,
      );
      final viewer = find.byType(LargeResponseTextView);
      for (var i = 0; i < 140 && viewer.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await _settleResponseWork(tester);
      expect(filter, findsNothing);
      expect(controller.text, isEmpty);
      final full = output(tester);
      expect(full.length, greaterThan(kMaxHighlightChars));
      expect(full.endsWith(']\n        }\n    }\n}'), isTrue);
      expect(tester.widget<LargeResponseTextView>(viewer).text == full, isTrue);
    });
  });
}

void _testDocumentReuse() {
  group('Reading the same document', () {
    const automatic = SettingsState(
      settings: SettingsEntity(alwaysPrettifyLargeResponses: true),
    );

    testWidgets('making a manual opt-in the default keeps its selection', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final harness = await _pump(
        tester,
        controller: controller,
        body: 'first line\n${'line\n' * 110000}',
      );
      await tester.tap(find.text('PRETTIFY ANYWAY'));
      await _settle(tester);
      final original = controller.codeLines;
      controller.selection = const CodeLineSelection(
        baseIndex: 0,
        baseOffset: 0,
        extentIndex: 0,
        extentOffset: 5,
      );
      harness.settings.push(automatic);
      await tester.pump(Duration.zero);
      expect(find.byType(JsonCodeEditor).hitTestable(), findsOneWidget);
      await _settle(tester);
      expect(identical(controller.codeLines, original), isTrue);
      expect(controller.selectedText, 'first');
    });

    testWidgets('simultaneous responses and a preference use the latest pair', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final harness = await _pump(tester, controller: controller, body: 'old');
      final payload = 'x' * kLargeResponseViewerChars;
      for (final id in [1, 2, 3]) {
        harness.tabs.push(
          TabsState(tabs: [_tabWith('{"id":$id,"payload":"$payload"}')]),
        );
      }
      harness.settings.push(automatic);
      await tester.pump(Duration.zero);
      expect(find.text('FORMATTING…'), findsOneWidget);
      await _settle(tester);
      expect(controller.text.startsWith('{\n    "id": 3,'), isTrue);
      expect(controller.canUndo, isFalse);
    });

    testWidgets('returning to PRETTY reuses this response only', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final rows = List.filled(14000, '"detail"').join(',');
      final body =
          '{"id":1,"escape":"\\u0061","number":9223372036854775809,"items":[$rows]}';
      final harness = await _pump(tester, controller: controller, body: body);
      final original = controller.codeLines;
      final pretty = controller.text;
      expect(pretty.startsWith('{\n    "id": 1,'), isTrue);
      expect(pretty.contains(r'"escape": "\u0061"'), isTrue);
      expect(pretty.contains('"number": 9223372036854775809'), isTrue);
      for (final mode in [
        'TREE',
        'PRETTY',
        'RAW',
        'PRETTY',
        'TREE',
        'PRETTY',
      ]) {
        await tester.tap(find.byKey(ValueKey('body_toggle_$mode')));
        await _settle(tester);
        if (mode == 'TREE') {
          expect(find.text('items').hitTestable(), findsOneWidget);
        } else {
          expect(controller.text == (mode == 'RAW' ? body : pretty), isTrue);
        }
      }
      expect(identical(controller.codeLines, original), isTrue);
      expect(controller.canUndo, isFalse);
      final replacement = body.replaceFirst('"id":1', '"id":2');
      harness.tabs.push(TabsState(tabs: [_tabWith(replacement)]));
      await _settle(tester);
      expect(controller.text.startsWith('{\n    "id": 2,'), isTrue);
      expect(identical(controller.codeLines, original), isFalse);
      await tester.tap(find.byKey(const ValueKey('body_toggle_TREE')));
      await _settle(tester);
      expect(find.text('2').hitTestable(), findsOneWidget);
      expect(find.text('1'), findsNothing);
    });

    testWidgets('mode changes during preparation use only the newest body', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final payload = 'z' * kTreeInlineDecodeLimit;
      final harness = await _pump(
        tester,
        controller: controller,
        body: '{"id":"previous","payload":"$payload"}',
        settle: false,
      );
      for (final mode in ['RAW', 'TREE', 'PRETTY', 'TREE']) {
        await tester.tap(find.byKey(ValueKey('body_toggle_$mode')));
        await tester.pump();
      }
      final body = '{"id":"current","payload":"$payload"}';
      harness.tabs.push(TabsState(tabs: [_tabWith(body)]));
      await tester.pump(Duration.zero);
      await _settle(tester);
      expect(find.text('"current"').hitTestable(), findsOneWidget);
      expect(find.text('"previous"'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('body_toggle_PRETTY')));
      await _settle(tester);
      expect(controller.text.startsWith('{\n    "id": "current"'), isTrue);
      expect(controller.canUndo, isFalse);
    });

    testWidgets('SHOW FULL restores the reading position after search', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final body = 'alpha\n${'data line\n' * 120000}beta';
      final clips = _mockClipboard(tester);
      final harness = await _pump(tester, controller: controller, body: body);
      final preview = find.byType(LargeResponseTextView);
      final field = find.byKey(const ValueKey('large_find_field'));
      final reading = find.descendant(
        of: preview,
        matching: find.byType(Scrollable),
      );
      ScrollPosition position() =>
          tester.state<ScrollableState>(reading).position;

      await tester.tap(find.text('SHOW FULL'));
      await _settle(tester);
      position().jumpTo(3200);
      await tester.pump();
      final offset = position().pixels;
      expect(offset, greaterThan(0));
      await tester.tap(find.byKey(const ValueKey('response_find_button')));
      await tester.pump();
      expect(position().pixels, offset);
      for (final query in ['alpha', 'beta']) {
        await tester.enterText(field, query);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await _settle(tester);
        expect(find.text('1/1'), findsOneWidget);
        expect(preview, findsNothing);
      }
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      if (kIsWeb) {
        // Browsers own Ctrl+C. Exercise the focused editor's selection and
        // copy commands without using the real system clipboard.
        tester.state<EditableTextState>(
            find.descendant(of: field, matching: find.byType(EditableText)),
          )
          ..selectAll(SelectionChangedCause.keyboard)
          ..copySelection(SelectionChangedCause.keyboard);
      } else {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }
      await tester.pump();
      expect(clips.single, 'beta');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(field, findsNothing);
      expect(position().pixels, offset);
      expect(
        tester.widget<LargeResponseTextView>(preview).text == body,
        isTrue,
      );
      harness.tabs.push(TabsState(tabs: [_tabWith('replacement $body')]));
      await _settle(tester);
      expect(position().pixels, 0);
      expect(find.text('SHOW FULL').hitTestable(), findsOneWidget);
    });

    testWidgets('identical preview prefixes still reset a changed document', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final clips = _mockClipboard(tester);
      final prefix = 'shared\n' * 80000;
      final harness = await _pump(
        tester,
        controller: controller,
        body: '${prefix}first',
      );
      final first = find.byKey(const ValueKey('large_response_chunk_0'));
      await tester.tapAt(tester.getTopLeft(first) + const Offset(5, 5));
      await tester.pump();
      Actions.invoke(
        tester.element(first),
        const SelectAllTextIntent(SelectionChangedCause.keyboard),
      );
      final scroll = find.descendant(
        of: find.byType(LargeResponseTextView),
        matching: find.byType(Scrollable),
      );
      tester.state<ScrollableState>(scroll).position.jumpTo(3200);
      await tester.pump();
      final latest = '${prefix}last';
      harness.tabs.push(TabsState(tabs: [_tabWith(latest)]));
      await _settle(tester);
      expect(tester.state<ScrollableState>(scroll).position.pixels, 0);
      Actions.invoke(tester.element(first), CopySelectionTextIntent.copy);
      await tester.pump();
      expect(clips, isEmpty);
      await tester.tap(find.byTooltip('Copy response'));
      await tester.pump();
      expect(clips.single == latest, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}

void _testReadOnlyHistory() {
  group('Retiring response pages', () {
    final large = 'next line\n' * 60000;
    final timeout = _tabWith('RECEIVE_TIMEOUT', statusCode: 0);
    for (final (kind, replacement) in [
      ('a failure', timeout),
      ('a large preview', _tabWith(large)),
      (
        'saved media',
        _tabWith('[binary]', headers: const {'content-type': 'image/png'}),
      ),
    ]) {
      testWidgets('an offstage switch to $kind releases the old lines', (
        tester,
      ) async {
        final controller = createJsonCodeController();
        final hidden = ValueNotifier(false);
        addTearDown(controller.dispose);
        addTearDown(hidden.dispose);
        final body = 'synthetic line\n' * 20000;
        final harness = await _pump(
          tester,
          controller: controller,
          body: body,
          offstage: hidden,
        );
        final pages = controller.codeLines;
        expect(pages.length, 20001);
        controller.selection = const CodeLineSelection(
          baseIndex: 0,
          baseOffset: 0,
          extentIndex: 0,
          extentOffset: 9,
        );
        hidden.value = true;
        // Pending and interrupted sends still show the previous result.
        for (final sending in [true, false]) {
          harness.tabs.push(
            TabsState(tabs: [_tabWith(body).copyWith(isSending: sending)]),
          );
          await tester.pump(Duration.zero);
          expect(controller.codeLines, same(pages));
          expect(controller.selectedText, 'synthetic');
        }

        final changes = <(int, int)>[];
        void changed() {
          final lines = controller.codeLines;
          if (!identical(lines, pages)) {
            changes.add((lines.length, lines[0].length));
          }
        }

        controller.addListener(changed);
        harness.tabs.push(TabsState(tabs: [replacement]));
        await tester.pump(Duration.zero);
        controller.removeListener(changed);
        expect(find.byType(JsonCodeEditor, skipOffstage: false), findsNothing);
        expect(controller.codeLines.length, 1);
        expect(controller.text.isEmpty, isTrue);
        // preValue is separate from Undo and can retain the entire old index.
        expect(identical(controller.preValue?.codeLines, pages), isFalse);
        expect(changes, [(1, 0)]);
        expect(controller.canUndo, isFalse);
        expect(controller.canRedo, isFalse);
        hidden.value = false;
        await tester.pump();
        if (replacement.response?.body == large) {
          final controls = tester.widget<ResponseBodyControls>(
            find.byType(ResponseBodyControls),
          );
          expect(controls.getCopyableText() == large, isTrue);
        }
        harness.tabs.push(TabsState(tabs: [_tabWith(body)]));
        await _settle(tester);
        expect(controller.text == body, isTrue);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a failure superseded before the frame keeps the result', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final harness = await _pump(
        tester,
        controller: controller,
        body: 'previous',
      );
      final previous = controller.codeLines;
      harness.tabs.push(TabsState(tabs: [timeout]));
      await tester.idle();
      harness.tabs.push(TabsState(tabs: [_tabWith('previous')]));
      await tester.pump(Duration.zero);
      await _settle(tester);
      expect(controller.codeLines, same(previous));
      expect(controller.text, 'previous');
    });

    testWidgets('a newer revision wins during teardown', (tester) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final harness = await _pump(
        tester,
        controller: controller,
        body: 'previous',
      );
      harness.tabs.push(TabsState(tabs: [timeout]));
      await tester.idle();
      tester.binding.addPostFrameCallback((_) {
        controller.value = CodeLineEditingValue(codeLines: 'new'.codeLines);
      });
      await tester.pump();
      expect(controller.text, 'new');
    });
  });

  group('Read-only response history', () {
    testWidgets('resends and mode changes cannot undo to an older response', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final harness = await _pump(
        tester,
        controller: controller,
        body: '{"old":1}',
      );
      controller.selectAll();
      expect(controller.selectedText, contains('"old"'));
      final oldPages = controller.codeLines;

      final next = '{"current":"${'x' * kTreeInlineDecodeLimit}"}';
      harness.tabs.push(TabsState(tabs: [_tabWith(next)]));
      await _settle(tester);
      expect(identical(controller.preValue?.codeLines, oldPages), isFalse);
      for (final mode in ['PRETTY', 'RAW', 'PRETTY']) {
        await tester.tap(find.byKey(ValueKey('body_toggle_$mode')));
        await _settle(tester);
        final displayed = controller.text;
        expect(displayed, contains('"current"'));
        expect(displayed == next, mode == 'RAW');
        expect(controller.selection.isCollapsed, isTrue);
        expect(controller.canUndo, isFalse);
        expect(controller.canRedo, isFalse);
        controller.undo();
        expect(controller.text, displayed);
      }
    });

    testWidgets('large editor opt-in drops earlier documents from undo', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final harness = await _pump(
        tester,
        controller: controller,
        body: 'previous',
      );
      final next = 'current\n' * 70000;
      harness.tabs.push(TabsState(tabs: [_tabWith(next)]));
      await tester.pump(Duration.zero);
      await tester.tap(find.text('PRETTIFY ANYWAY'));
      await _settle(tester);
      expect(controller.text == next, isTrue);
      expect(controller.canUndo, isFalse);
      expect(controller.canRedo, isFalse);
      controller.undo();
      expect(controller.text == next, isTrue);
    });
  });
}

void _testResponseReplacement() {
  group('Replacing a preview', () {
    final banner = find.byType(ResponseLargeBodyView);
    final preview = find.byType(LargeResponseTextView);
    final copy = find.byTooltip('Copy response');
    final large = 'previous\n' * 60000;
    final next = '{"current":1,"payload":"${'x' * kTreeInlineDecodeLimit}"}';

    testWidgets('a late prettify action cannot supersede the latest result', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final clips = _mockClipboard(tester);
      final harness = await _pump(tester, controller: controller, body: large);
      final old = tester.widget<ResponseLargeBodyView>(banner);
      harness.tabs.push(TabsState(tabs: [_tabWith(next)]));
      await tester.pump(Duration.zero);
      // The gesture began on the previous response before the new one arrived.
      old.onPrettifyAndOptIn();
      await tester.tap(copy);
      await tester.pump();
      expect(clips.single == next, isTrue);
      await _settle(tester);
      expect(banner, findsNothing);
      expect(controller.text.startsWith('{\n    "current": 1,'), isTrue);
      await tester.tap(copy);
      await tester.pump();
      expect(clips.last == controller.text, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('the old selection disappears while new text prepares', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final harness = await _pump(tester, controller: controller, body: large);
      final chunk = find.byKey(const ValueKey('large_response_chunk_0'));
      Actions.invoke(
        tester.element(chunk),
        const SelectAllTextIntent(SelectionChangedCause.keyboard),
      );
      await tester.pump();
      harness.tabs.push(TabsState(tabs: [_tabWith(next)]));
      await tester.pump(Duration.zero);
      expect(banner, findsNothing);
      expect(preview, findsNothing);
      expect(chunk, findsNothing);
      expect(copy.hitTestable(), findsOneWidget);
      final controls = tester.widget<ResponseBodyControls>(
        find.byType(ResponseBodyControls),
      );
      expect(controls.getCopyableText() == next, isTrue);
      await _settle(tester);
      expect(controller.selection.isCollapsed, isTrue);
      expect(controls.getCopyableText() == controller.text, isTrue);
    });

    testWidgets('a delayed large-mode action cannot opt a newer preview in', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final harness = await _pump(tester, controller: controller, body: large);
      final old = tester.widget<ResponseLargeBodyView>(banner);
      final replacement = 'latest $large';
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('PRETTIFY ANYWAY')),
      );
      harness.tabs.push(TabsState(tabs: [_tabWith(replacement)]));
      await tester.pump(Duration.zero);
      await gesture.up();
      old
        ..onShowFull()
        ..onPrettifyAndOptIn();
      await _settle(tester);
      expect(find.text('SHOW FULL').hitTestable(), findsOneWidget);
      expect(find.text('PRETTIFY ANYWAY').hitTestable(), findsOneWidget);
      final text = tester.widget<LargeResponseTextView>(preview).text;
      expect(text.length, kLargeResponsePreviewChars);
      expect(text.startsWith('latest '), isTrue);
      expect(controller.text, isEmpty);
    });

    testWidgets('an offstage timeout exposes only the current diagnostic', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      final hidden = ValueNotifier(false);
      addTearDown(controller.dispose);
      addTearDown(hidden.dispose);
      final clips = _mockClipboard(tester);
      final harness = await _pump(
        tester,
        controller: controller,
        body: large,
        offstage: hidden,
      );
      final oldControls = tester.widget<ResponseBodyControls>(
        find.byType(ResponseBodyControls),
      );
      await tester.tap(find.text('PRETTIFY ANYWAY'));
      hidden.value = true;
      await tester.pump();
      harness.tabs.push(
        TabsState(tabs: [_tabWith('RECEIVE_TIMEOUT', statusCode: 0)]),
      );
      await tester.pump(Duration.zero);
      hidden.value = false;
      await tester.pump();
      expect(banner, findsNothing);
      expect(preview, findsNothing);
      expect(find.byType(JsonCodeEditor), findsNothing);
      await tester.tap(copy);
      await tester.pump();
      expect(clips.single, startsWith('Response timed out\n'));
      expect(clips.single, endsWith('\nRECEIVE_TIMEOUT'));
      expect(clips.single, isNot(contains('previous')));
      expect(oldControls.getCopyableText().isEmpty, isTrue);
      await _settle(tester);
      expect(controller.text, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a pending result never exposes the old editor selection', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final clips = _mockClipboard(tester);
      final harness = await _pump(
        tester,
        controller: controller,
        body: 'previous',
      );
      await tester.tap(find.byType(CodeEditor));
      await tester.pump();
      controller.selectAll();
      await tester.pump();
      expect(controller.selectedText, 'previous');
      harness.tabs.push(TabsState(tabs: [_tabWith(next)]));
      await tester.pump(Duration.zero);
      expect(find.byType(CodeEditor).hitTestable(), findsNothing);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(clips, isEmpty);
      await tester.tap(copy);
      await tester.pump();
      expect(clips.single == next, isTrue);
      await _settle(tester);
      expect(controller.selection.isCollapsed, isTrue);
      expect(controller.text.startsWith('{\n    "current": 1,'), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a search survives consecutive replacements offstage', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      final hidden = ValueNotifier(false);
      addTearDown(controller.dispose);
      addTearDown(hidden.dispose);
      final clips = _mockClipboard(tester);
      final harness = await _pump(
        tester,
        controller: controller,
        body: large,
        offstage: hidden,
      );
      final field = find.byKey(const ValueKey('large_find_field'));
      await tester.tap(find.byKey(const ValueKey('response_find_button')));
      await tester.pump();
      await tester.enterText(field, 'current');
      hidden.value = true;
      await tester.pump();
      for (final body in [next, '{"current":2}']) {
        harness.tabs.push(TabsState(tabs: [_tabWith(body)]));
        await tester.pump(Duration.zero);
      }
      hidden.value = false;
      await tester.pump();
      // A short response may finish formatting in the same browser frame.
      // The query and copy target must survive both phases of replacement.
      final editorReady = find.byType(CodeFindPanel).evaluate().isNotEmpty;
      final currentField = editorReady
          ? find.descendant(
              of: find.byType(CodeFindPanel),
              matching: find.byType(TextField),
            )
          : field;
      expect(currentField.hitTestable(), findsOneWidget);
      expect(
        tester.widget<TextField>(currentField).controller!.text,
        'current',
      );
      expect(
        find.byKey(const ValueKey('large_find_window_text')),
        findsNothing,
      );
      await tester.tap(copy);
      await tester.pump();
      expect(
        clips.single,
        editorReady ? '{\n    "current": 2\n}' : '{"current":2}',
      );
      await _settle(tester);
      expect(find.text('1/1'), findsOneWidget);
      expect(controller.text, '{\n    "current": 2\n}');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      'a pending editor keeps the active query visible and editable',
      (tester) async {
        final controller = createJsonCodeController();
        addTearDown(controller.dispose);
        final harness = await _pump(
          tester,
          controller: controller,
          body: 'previous',
        );
        final field = find.byType(TextField).hitTestable();
        await tester.tap(find.byKey(const ValueKey('response_find_button')));
        await tester.pump();
        await tester.enterText(field, 'cur');
        const selection = TextSelection(baseOffset: 1, extentOffset: 3);
        tester.widget<TextField>(field).controller!.selection = selection;
        final rows = List.filled(8000, '"detail"').join(',');
        harness.tabs.push(
          TabsState(tabs: [_tabWith('{"current":1,"payload":[$rows]}')]),
        );
        await tester.pump(Duration.zero);
        expect(field, findsOneWidget);
        expect(
          tester.widget<TextField>(field).controller!.selection,
          selection,
        );
        expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
        await tester.enterText(field, 'current');
        await _settle(tester);
        expect(find.byType(CodeFindPanel), findsOneWidget);
        expect(find.text('1/1'), findsOneWidget);
        expect(tester.widget<TextField>(field).controller!.text, 'current');
        expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      },
    );
  });
}

void _testResponseCopy() {
  group('Response text fidelity', () {
    installTestFilePicker();

    List<String> mockFiles(WidgetTester tester) {
      final files = <String>[];
      const picker = MethodChannel('miguelruivo.flutter.plugins.filepicker');
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(picker, (call) async {
          final args = call.arguments as Map<Object?, Object?>;
          files.add(utf8.decode(args['bytes']! as List<int>));
          return null; // Capture the proposed bytes without writing a file.
        });
      addTearDown(() => messenger.setMockMethodCallHandler(picker, null));
      return files;
    }

    Future<void> copyAndSave(WidgetTester tester, List<String> files) async {
      final before = files.length;
      await tester.tap(find.byTooltip('Copy response'));
      await tester.pump();
      await tester.tap(find.byTooltip('Save response to file'));
      await tester.pump();
      for (var i = 0; i < 100 && files.length == before; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(files.length, before + 1);
    }

    testWidgets('restored TREE copies formatted JSON without editor pages', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final clips = _mockClipboard(tester);
      final files = mockFiles(tester);
      final original = controller.codeLines;
      final rows = List.filled(14000, '"item"');
      final body =
          '{\r\n"probe":"line-count",'
          '\r"n":9223372036854775809,"literal":"\\u0061","items":['
          '${rows.join(',\r\n')}]\n}\r\n';
      final pretty =
          '{\n    "probe": "line-count",\n    "n": 9223372036854775809,'
          '\n    "literal": "\\u0061",\n    "items": [\n        '
          '${rows.join(',\n        ')}\n    ]\n}';
      await _pump(
        tester,
        body: body,
        controller: controller,
        restoreTree: true,
        settle: false,
      );
      final controls = find.byType(ResponseBodyControls);
      String output() =>
          tester.widget<ResponseBodyControls>(controls).getCopyableText();
      expect(output() == body, isTrue, reason: 'original during preparation');
      await _settle(tester);
      for (var i = 0; i < 100 && output() == body; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(find.text('items').hitTestable(), findsOneWidget);
      expect(output() == pretty, isTrue);
      await copyAndSave(tester, files);
      expect(clips.single == pretty, isTrue);
      expect(files.single == pretty, isTrue);
      expect(
        identical(controller.codeLines, original),
        isTrue,
        reason: 'opening a tree must not index editor lines just for Copy',
      );

      CodeLines? prepared;
      for (final mode in ['PRETTY', 'TREE', 'RAW', 'TREE', 'PRETTY']) {
        await tester.tap(find.byKey(ValueKey('body_toggle_$mode')));
        await _settle(tester);
        if (mode == 'TREE') {
          expect(output() == controller.text, isTrue);
          expect(find.text('items').hitTestable(), findsOneWidget);
          continue;
        }
        final raw = mode == 'RAW';
        final shown = raw
            ? body.replaceAll('\r\n', '\n').replaceAll('\r', '\n')
            : pretty;
        expect(controller.text == shown, isTrue);
        expect(output() == (raw ? body : pretty), isTrue);
        if (!raw) {
          prepared ??= controller.codeLines;
          expect(identical(controller.codeLines, prepared), isTrue);
        }
        final start = raw ? 1 : 5;
        controller.selection = CodeLineSelection(
          baseIndex: 1,
          baseOffset: start,
          extentIndex: 1,
          extentOffset: start + 5,
        );
        await tester.pump();
        expect(controller.selectedText, 'probe');
        expect(output() == (raw ? body : pretty), isTrue);
      }
      expect(controller.canUndo, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final editor in [false, true]) {
      testWidgets(
        'unchanged large response keeps raw actions, editor=$editor',
        (tester) async {
          final controller = createJsonCodeController();
          addTearDown(controller.dispose);
          final clips = _mockClipboard(tester);
          final files = mockFiles(tester);
          final length = editor
              ? kLargeResponseViewerChars
              : kMaxHighlightChars;
          final body = '${'x' * length}\r\nend marker\r🧪\n';
          await _pump(tester, controller: controller, body: body);
          await tester.tap(find.text('PRETTIFY ANYWAY'));
          await _settleResponseWork(tester);
          expect(find.text('PRETTIFY ANYWAY'), findsNothing);
          expect(find.text('SHOW FULL'), findsNothing);
          expect(find.byType(SnackBar), findsNothing);
          expect(find.textContaining('— FORMATTED'), findsNothing);
          expect(
            find.textContaining(
              editor ? 'HIGHLIGHTING ENABLED' : '— ORIGINAL TEXT',
            ),
            findsOneWidget,
          );
          if (!editor) {
            final viewer = tester.widget<LargeResponseTextView>(
              find.byType(LargeResponseTextView),
            );
            expect(viewer.text == body, isTrue);
            expect(controller.text, isEmpty);
          }
          await copyAndSave(tester, files);
          expect(clips.single == body, isTrue, reason: 'full copy with CRLF');
          expect(files.single == body, isTrue, reason: 'full file with CRLF');
          if (!editor) {
            await tester.tap(
              find.byKey(const ValueKey('response_find_button')),
            );
            await tester.pump();
            final field = find.byKey(const ValueKey('large_find_field'));
            await tester.enterText(field, 'end marker');
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 200));
            await _settleResponseWork(tester);
            expect(find.text('1/1'), findsOneWidget);
            expect(find.textContaining('— ORIGINAL TEXT'), findsOneWidget);
          }
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }

    for (final indexed in [false, true]) {
      testWidgets('RAW copy and file preserve line endings, indexed=$indexed', (
        tester,
      ) async {
        final controller = createJsonCodeController();
        addTearDown(controller.dispose);
        final clips = _mockClipboard(tester);
        final files = mockFiles(tester);
        final rows = List.filled(indexed ? 9000 : 1, '"sample"').join(',');
        final body = '{\r\n  "label":"🧪",\r  "items":[$rows]\n}\r\n';
        await _pump(tester, controller: controller, body: body);
        final pretty = controller.text;
        expect(pretty == body, isFalse);
        for (final mode in ['RAW', 'PRETTY']) {
          await tester.tap(find.byKey(ValueKey('body_toggle_$mode')));
          await _settle(tester);
          await copyAndSave(tester, files);
          final expected = mode == 'RAW' ? body : pretty;
          expect(files.length, clips.length);
          expect(files.last == expected, isTrue, reason: '$mode export bytes');
          expect(clips.last == expected, isTrue, reason: '$mode copy');
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    for (final pair in ['😀', '\r\n']) {
      final boundary = pair == '😀' ? 'UTF-16' : 'CRLF';
      testWidgets('preview selection keeps $boundary pairs intact', (
        tester,
      ) async {
        final clips = _mockClipboard(tester);
        final controller = createJsonCodeController();
        addTearDown(controller.dispose);
        final prefix = 'a' * (kLargeResponsePreviewChars - 1);
        final body = '$prefix$pair${'z' * kLargeResponseViewerChars}';
        await _pump(tester, controller: controller, body: body);
        final chunk = find.byKey(const ValueKey('large_response_chunk_0'));
        await tester.tapAt(tester.getTopLeft(chunk) + const Offset(5, 5));
        await tester.pump();
        final element = tester.element(chunk);
        Actions.invoke(
          element,
          const SelectAllTextIntent(SelectionChangedCause.keyboard),
        );
        await tester.pump();
        Actions.invoke(element, CopySelectionTextIntent.copy);
        await tester.pump();
        expect(clips.single.length, prefix.length);
        expect(clips.single == prefix, isTrue);
        await tester.tap(find.byTooltip('Copy response'));
        await tester.pump();
        expect(clips.last == body, isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('changing the large-body default keeps small selections', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final harness = await _pump(
        tester,
        controller: controller,
        body: '{"current":1}',
      );
      controller.selectAll();
      final selected = controller.selectedText;
      expect(selected, isNotEmpty);
      harness.settings.push(
        const SettingsState(
          settings: SettingsEntity(alwaysPrettifyLargeResponses: true),
        ),
      );
      await _settle(tester);
      expect(controller.selectedText, selected);
    });
  });
}

void _testLargeBodyLabels() {
  group('Large response labels', () {
    testWidgets('banner measures accents and emoji as UTF-8 on replacement', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final prefix = 'x' * kLargeResponsePreviewChars;
      final accented = '$prefix${'á' * kLargeResponsePreviewChars}!';
      final emoji = '$prefix${'😀' * kLargeResponsePreviewChars}!';
      final harness = await _pump(
        tester,
        body: accented,
        controller: controller,
      );
      expect(find.text(english.largePlain('768.0 KB')), findsOneWidget);
      harness.tabs.push(TabsState(tabs: [_tabWith(emoji)]));
      await tester.pump(Duration.zero);
      expect(find.text(english.largePlain('1.3 MB')), findsOneWidget);
      await _settleResponseWork(tester);
    });

    testWidgets('identical decoded text can have a new measured byte count', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      // A previous snapshot can show the UTF-8 estimate for the very same
      // text received later as Latin-1 without an explicit length.
      final body = 'á' * (kLargeResponseViewerChars + 1);
      final harness = await _pump(tester, body: body, controller: controller);
      expect(find.text(english.largePlain('1.0 MB')), findsOneWidget);
      final viewer = find.byType(LargeResponseTextView);
      final mounted = tester.state(viewer);
      harness.tabs.push(
        TabsState(tabs: [_tabWith(body, textByteLength: body.length)]),
      );
      await tester.pump(Duration.zero);
      expect(find.text(english.largePlain('512.0 KB')), findsOneWidget);
      expect(tester.state(viewer), same(mounted));
      await _settleResponseWork(tester);
    });

    testWidgets('same text with new Content-Length keeps the full view', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final body = '{"message":"${'x' * kLargeResponseViewerChars}"}';
      final harness = await _pump(tester, body: body, controller: controller);
      await tester.tap(find.text('SHOW FULL'));
      await _settleResponseWork(tester);
      final viewer = find.byType(LargeResponseTextView);
      final mounted = tester.state(viewer);
      harness.tabs.push(
        TabsState(
          tabs: [
            _tabWith(body, headers: const {'cOnTenT-LeNgTh': '3088'}),
          ],
        ),
      );
      await tester.pump(Duration.zero);
      expect(find.text(english.largePlain('3.0 KB')), findsOneWidget);
      expect(tester.state(viewer), same(mounted));
      expect(tester.widget<LargeResponseTextView>(viewer).text == body, isTrue);
      await tester.tap(find.text('PRETTIFY ANYWAY'));
      await _settleResponseWork(tester);
      expect(find.text(english.largeHighlight('3.0 KB')), findsOneWidget);
    });

    testWidgets('unchanged large response at the JSON depth limit', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      // Already indented, so refusing this document at depth 257 is safe
      // even with a fallback formatter that would otherwise expand it.
      const depth = 257;
      final body = [
        for (var i = 0; i < depth; i++) '${'    ' * i}[',
        '${'    ' * depth}"${'x' * kMaxHighlightChars}"',
        for (var i = depth - 1; i >= 0; i--) '${'    ' * i}]',
      ].join('\n');
      await _pump(
        tester,
        body: body,
        controller: controller,
        settings: const SettingsEntity(alwaysPrettifyLargeResponses: true),
      );
      expect(find.textContaining('— ORIGINAL TEXT'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      final view = tester.widget<LargeResponseTextView>(
        find.byType(LargeResponseTextView),
      );
      expect(view.text == body, isTrue);
      expect(controller.text, isEmpty);
    });

    for (final valid in [false, true]) {
      testWidgets('unchanged large response auto format, valid=$valid', (
        tester,
      ) async {
        final controller = createJsonCodeController();
        addTearDown(controller.dispose);
        final payload = 'x' * kMaxHighlightChars;
        final body = '{\n    "value": "$payload"\n${valid ? '}' : '!'}';
        final offstage = ValueNotifier(false);
        addTearDown(offstage.dispose);
        final harness = await _pump(
          tester,
          body: body,
          controller: controller,
          locale: Locale(valid ? 'es' : 'pt'),
          settings: const SettingsEntity(alwaysPrettifyLargeResponses: true),
          offstage: offstage,
        );
        final original = find.textContaining('— TEXTO ORIGINAL');
        expect(original, findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        final view = find.byType(LargeResponseTextView);
        expect(tester.widget<LargeResponseTextView>(view).text == body, isTrue);
        expect(controller.text, isEmpty);
        if (!valid) {
          harness.settings.push(
            const SettingsState(settings: SettingsEntity()),
          );
          await tester.pump(Duration.zero);
          expect(original, findsNothing);
          expect(find.text('FORMATAR MESMO ASSIM'), findsOneWidget);
          expect(find.text('EXIBIR TUDO'), findsOneWidget);
          await _settleResponseWork(tester);
          return;
        }

        offstage.value = true;
        await tester.pump();
        // The new JSON has the same length but different whitespace.
        final replacement = '{"value":      "$payload" }';
        expect(replacement.length, body.length);
        harness.tabs.push(TabsState(tabs: [_tabWith(replacement)]));
        offstage.value = false;
        await tester.pump();
        expect(original, findsNothing);
        await _settleResponseWork(tester);
        expect(find.textContaining('— FORMATEADA'), findsOneWidget);
        expect(tester.widget<LargeResponseTextView>(view).text == body, isTrue);
      });
    }
  });
}

void _testResponseSemantics() {
  group('Reading the response with semantics', () {
    final body = find.semantics.byLabel('BODY');
    final editor = find.byType(CodeEditor);

    testWidgets('PRETTY and RAW have one quiet value outside agent controls', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      final neighbor = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(neighbor.dispose);
      const raw = '{"note":"private_marker 🧪"}';
      const pretty = '{\n    "note": "private_marker 🧪"\n}';
      final fixture = await _pump(
        tester,
        body: raw,
        controller: controller,
        neighbor: neighbor,
      );
      void expectBody(String text) {
        expect(find.semantics.byValue(text), findsOneWidget);
        final node = body.evaluate().single;
        final data = node.getSemanticsData();
        expect(data.value, text);
        expect(data.flagsCollection.isTextField, isFalse);
        expect(data.flagsCollection.isButton, isFalse);
        expect(data.flagsCollection.isLiveRegion, isFalse);
        expect(node.isMergedIntoParent, isFalse);
        final surface = tester.renderObject<RenderRepaintBoundary>(
          find.byType(RepaintBoundary).first,
        );
        final controls = useSemantics(surface, {'action': 'list'}, 1);
        expect(
          controls['controls'],
          contains(containsPair('control', node.id)),
        );
        expect(jsonEncode(controls), isNot(contains('private_marker')));
      }

      expectBody(pretty);
      neighbor.requestFocus();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('body_toggle_RAW')));
      await tester.pump();
      expectBody(raw);
      expect(find.semantics.byValue(pretty), findsNothing);
      fixture.tabs.push(
        TabsState(tabs: [_tabWith('private_marker 422', statusCode: 422)]),
      );
      await tester.pump(Duration.zero);
      expectBody('private_marker 422');
      expect(neighbor.hasPrimaryFocus, isTrue);
      expect(find.semantics.byValue(raw), findsNothing);
    });

    testWidgets('a pending replacement and an offstage editor hide old text', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      final hidden = ValueNotifier(false);
      addTearDown(controller.dispose);
      addTearDown(hidden.dispose);
      final fixture = await _pump(
        tester,
        body: 'old value',
        controller: controller,
        offstage: hidden,
      );
      expect(find.semantics.byValue('old value'), findsOneWidget);
      void send(String text) =>
          fixture.tabs.push(TabsState(tabs: [_tabWith(text)]));
      send('queued value\n' * 20000);
      await tester.pump(Duration.zero);
      expect(find.semantics.byValue('old value'), findsNothing);
      hidden.value = true;
      await tester.pump();
      send('new value');
      await tester.pump(Duration.zero);
      expect(body, findsNothing);
      hidden.value = false;
      await tester.pump();
      expect(find.semantics.byValue('new value'), findsOneWidget);
      await _settleResponseWork(tester);
      expect(body.evaluate().single.value, 'new value');
    });

    testWidgets('folds and FIND keep controls separate from visible text', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      await _pump(
        tester,
        body: '{"items":["folded value"],"next":1}',
        controller: controller,
      );
      expect(body.evaluate().single.value, contains('folded value'));
      controller.collapseChunk(1, 3);
      expect(controller.codeLines[1].chunkParent, isTrue);
      await tester.pump();
      expect(body.evaluate().single.value, isNot(contains('folded value')));
      expect(body.evaluate().single.value, contains('next'));
      await tester.tap(find.byKey(const ValueKey('response_find_button')));
      await tester.pump();
      final field = find.descendant(
        of: find.byType(CodeFindPanel),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, 'needle');
      await tester.pump();
      expect(find.semantics.byValue('needle'), findsOneWidget);
      expect(body.evaluate().single.value, isNot(contains('needle')));
      expect(
        tester.widget<TextField>(field).focusNode!.hasPrimaryFocus,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('body_toggle_TREE')));
      await _settleResponseWork(tester);
      expect(editor, findsNothing);
      expect(body, findsNothing);
    });

    testWidgets('scrolling exposes only a bounded window of editor lines', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final text = List.generate(2000, (i) => 'reading line [$i]').join('\n');
      await _pump(tester, body: text, controller: controller);
      String value() => body.evaluate().single.value;
      expect(value(), contains('reading line [0]'));
      expect(value(), isNot(contains('reading line [1999]')));
      final scroll = find.descendant(
        of: editor,
        matching: find.byType(Scrollable),
      );
      final vertical = tester.state<ScrollableState>(scroll).position;
      vertical.jumpTo(vertical.maxScrollExtent);
      await tester.pump();
      expect(value(), contains('reading line [1999]'));
      expect(value(), isNot(contains('reading line [0]')));
      expect(value().length, lessThanOrEqualTo(kResponseTextChunkChars));
    });

    testWidgets('horizontal scrolling follows unwrapped text', (tester) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final text = 'start ${'abc' * 1000} end';
      await _pump(tester, body: text, controller: controller);
      await tester.tap(find.byKey(const ValueKey('word_wrap_toggle_button')));
      await tester.pump();
      String value() => body.evaluate().single.value;
      expect(value(), startsWith('start'));
      expect(value(), isNot(contains('end')));
      final scroll = find.descendant(
        of: editor,
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
        ),
      );
      final horizontal = tester.state<ScrollableState>(scroll).position;
      horizontal.jumpTo(horizontal.maxScrollExtent);
      await tester.pump();
      expect(value(), endsWith('end'));
      expect(value(), isNot(contains('start')));
      final visible = value();
      controller.selection = CodeLineSelection(
        baseIndex: 0,
        baseOffset: 0,
        extentIndex: 0,
        extentOffset: text.length,
      );
      await tester.pump();
      expect(value(), visible);
    });

    testWidgets('a wide viewport keeps the bound between UTF-16 pairs', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1900, 1300));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final prefix = 'x' * (kResponseTextChunkChars - 1);
      await _pump(tester, body: '$prefix🐦more', controller: controller);
      expect(body.evaluate().single.value, prefix);
    });

    testWidgets('wrapped lines exclude distant text and the truncated suffix', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final text = 'begin  ${'🐦a' * 10000} concealed';
      await _pump(tester, body: text, controller: controller);
      String value() => body.evaluate().single.value;
      expect(value(), startsWith('begin '));
      expect(value().length, lessThanOrEqualTo(kResponseTextChunkChars));
      expect(utf8.decode(utf8.encode(value())), value());
      final scroll = find.descendant(
        of: editor,
        matching: find.byType(Scrollable),
      );
      final vertical = tester.state<ScrollableState>(scroll).position;
      vertical.jumpTo(vertical.maxScrollExtent);
      await tester.pump();
      expect(value(), isNotEmpty);
      expect(value(), isNot(contains('begin ')));
      expect(value(), isNot(contains('concealed')));
      expect(utf8.decode(utf8.encode(value())), value());
    });

    testWidgets('resizing to a wrap boundary hides the entire next line', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      final text = 'q' * 3200;
      await _pump(tester, body: text, controller: controller);
      final gutter = tester.widget<DefaultCodeLineNumber>(
        find.byType(DefaultCodeLineNumber),
      );
      final row = gutter.notifier.value!.paragraphs.first;
      final lastEdge = row.preferredLineHeight * 8;
      final next = row.getPosition(
        Offset(0, lastEdge + row.preferredLineHeight / 2),
      );
      final size = tester.getSize(find.byType(Scaffold));
      final other = size.height - tester.getSize(editor).height;
      await tester.binding.setSurfaceSize(
        Size(size.width, other + row.top + lastEdge),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pump();
      expect(body.evaluate().single.value.length, next.offset);
    });
  });
}

void main() {
  _testResponseSemantics();
  _testLargeBodyLabels();
  _testResponseCopy();
  _testDocumentReuse();
  _testRestoredTreePreparation();
  _testReadOnlyHistory();
  _testResponseReplacement();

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

    testWidgets('same-frame reopen restarts a dismissed window search', (
      tester,
    ) async {
      final controller = createJsonCodeController();
      addTearDown(controller.dispose);
      await _pump(tester, controller: controller, body: large);
      await tester.tap(findButton);
      await tester.pump();
      await tester.enterText(window, 'token');
      await tester.tap(find.byKey(const ValueKey('large_find_close')));
      await tester.tap(findButton);
      await tester.pump(const Duration(milliseconds: 220));
      for (var i = 0; i < 80 && find.text('1/1').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(tester.widget<TextField>(window).controller!.text, 'token');
      expect(find.text('1/1').hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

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
        expect(find.byType(CircularProgressIndicator), findsNothing);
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
      // Let the response listener run and paint the new Copy button.
      // Its first click must work even before the new formatting completes.
      await tester.pump(Duration.zero);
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

    for (final marker in [
      kResponseBodyTooLargePlaceholder,
      kHistoryBodyNotKeptPlaceholder,
    ]) {
      testWidgets(
        'a size notice avoids replay and releases copy when a body arrives '
        '($marker)',
        (tester) async {
          final controller = CodeLineEditingController();
          addTearDown(controller.dispose);
          final hidden = ValueNotifier(false);
          addTearDown(hidden.dispose);
          final harness = await _pump(
            tester,
            body: 'earlier body',
            controller: controller,
            offstage: hidden,
          );
          final previous = tester.widget<ResponseBodyControls>(
            find.byType(ResponseBodyControls),
          );
          hidden.value = true;
          await tester.pump();
          harness.tabs.push(TabsState(tabs: [_tabWith(marker)]));
          await tester.pump();
          hidden.value = false;
          await tester.pump();
          expect(previous.getCopyableText(), isEmpty);
          expect(
            controller.text,
            contains(
              marker == kResponseBodyTooLargePlaceholder ? '1 MB' : 'history',
            ),
          );
          expect(controller.text, isNot(contains('re-send')));
          expect(
            find.ancestor(
              of: find.byKey(const ValueKey('body_toggle_TREE')),
              matching: find.byType(Tooltip),
            ),
            findsOneWidget,
          );
          await tester.tap(find.byKey(const ValueKey('body_toggle_RAW')));
          await tester.pump();
          expect(find.byTooltip('Copy response'), findsNothing);
          for (final action in [
            'Copy response',
            'Save response to file',
            'More actions',
          ]) {
            expect(
              find.byTooltip('$action\n${controller.text}'),
              findsOneWidget,
            );
          }
          final clips = _mockClipboard(tester);
          harness.tabs.push(TabsState(tabs: [_tabWith('actual body')]));
          await tester.pump();
          await tester.tap(find.byTooltip('Copy response'));
          await tester.pump();
          expect(clips, ['actual body']);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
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
      expect(find.textContaining('— FORMATTED'), findsOneWidget);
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
      expect(
        find.text(english.largeFormatted(formatBytes(body.length))),
        findsOneWidget,
      );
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
      expect(controllerB.text, '{\n    "a": 1\n}');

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
