// Functional journeys on a disposable profile. The native runner drives the
// real window and HTTP stack. Bounded pumps wait for specific UI states on
// both static and continuously animated themes. Timing belongs in AOT runs.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_ids.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/home/presentation/widgets/tab_content_stack.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/screens/request_view.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_tree_view.dart';
import 'package:integration_test/integration_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

import '../support/actions.dart';
import '../support/app_harness.dart';
import '../support/mock_server.dart';
import '../support/test_clipboard.dart';

Finder _visible(String key) => find.byKey(ValueKey(key)).hitTestable();

EditableText _input(PatrolTester $, String key) =>
    $.tester.widget<EditableText>(
      find.descendant(of: _visible(key), matching: find.byType(EditableText)),
    );

Finder _row(String text) =>
    find.descendant(of: find.byType(JsonTreeView), matching: find.text(text));

Future<void> _until(
  PatrolTester $,
  bool Function() ready,
  String reason,
) async {
  for (var i = 0; i < 300 && !ready(); i++) {
    await $.tester.pump(const Duration(milliseconds: 16));
  }
  expect(ready(), isTrue, reason: reason);
}

Future<void> _command(PatrolTester $, LogicalKeyboardKey key) =>
    sendShortcut($, key, meta: true, settle: false);

Map<String, Object> _orders(int revision) => {
  'account': {
    'orders': [
      {'orderId': 'receipt-$revision', 'status': 'shipped'},
    ],
  },
  'audit': {'trace': revision},
};

Future<void> _copyTen(
  PatrolTester $,
  TestClipboard clipboard,
  int revision,
) async {
  final copy = find.byTooltip('Copy response').hitTestable();
  final position = $.tester.getRect(copy);
  final check = find.descendant(of: copy, matching: find.byIcon(Icons.check));
  for (var i = 1; i <= 10; i++) {
    // Keep tapping the same pixel while the acknowledgement is visible.
    await $.tester.tapAt(position.center);
    await $.tester.pump();
    expect(clipboard.writes, hasLength(i));
    expect(jsonDecode(clipboard.writes.last), _orders(revision));
    expect($.tester.getRect(copy), position);
    expect(check, findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  }
  await _until(
    $,
    () => check.evaluate().isEmpty,
    'Copy acknowledgement did not clear',
  );
  expect($.tester.getRect(copy), position);
  expect(clipboard.writes, hasLength(10));
  expect(find.byType(SnackBar), findsNothing);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  patrolWidgetTest(
    '30 repeat sends preserve JSON investigation and ten quiet copies',
    ($) async {
      final clipboard = TestClipboard.install();
      var serial = -1;
      final server = await MockServer.start(
        responder: (request) {
          request.response
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(_orders(++serial)));
        },
      );
      addTearDown(server.close);
      await bootGetman($);
      final context = $.tester.element(_visible('url_field'));
      final tabs = context.read<TabsBloc>();
      final settings = context.read<SettingsBloc>();
      expect(settings.state.settings.themeId, kClassicThemeId);
      final original = tabs.state.activeTab!.tabId;
      final url = server.url('/orders');
      await enterUrl($, url);

      Future<void> send(int revision) async {
        final previous = tabs.state.activeTab!.response;
        expect(tabs.state.activeTab!.config.url, url);
        if (revision == 0) {
          await tapSend($);
        } else {
          await _command($, LogicalKeyboardKey.enter);
        }
        // A previous 200 remains visible during resend. Require a new
        // server receipt and a new completed response before inspecting it.
        await _until($, () {
          final tab = tabs.state.activeTab!;
          return server.received.length > revision &&
              !tab.isSending &&
              tab.response != null &&
              !identical(tab.response, previous);
        }, 'Missing response after send $revision');
        final tab = tabs.state.activeTab!;
        expect(server.received, hasLength(revision + 1));
        expect(server.received.last.uri.path, '/orders');
        expect(server.received.last.method, 'GET');
        expect(tab.tabId, original);
        expect(jsonDecode(tab.response!.body), _orders(revision));
        expect(find.text('200').hitTestable(), findsOneWidget);
        expect(
          tab.responseHistory.map((entry) => jsonDecode(entry.response.body)),
          List.generate(
            revision + 1,
            _orders,
          ).reversed.take(settings.state.settings.responseHistoryLimit),
        );
      }

      await send(0);
      await $.tester.tap(_visible('body_toggle_TREE'));
      await $.tester.pump();
      for (final label in ['orders', '[0]', 'audit']) {
        await $.tester.tap(_row(label).hitTestable());
        await $.tester.pump();
      }
      expect(_row('"receipt-0"').hitTestable(), findsOneWidget);
      expect(_row('trace'), findsNothing);
      const query = 'orderId';
      const selection = TextSelection(baseOffset: 1, extentOffset: 5);
      await $.tester.enterText(_visible('tree_filter_field'), query);
      await $.tester.pump();
      final filter = _input($, 'tree_filter_field');
      filter.controller.selection = selection;
      await $.tester.pump();
      expect(_row('status'), findsNothing);

      for (var i = 1; i <= 30; i++) {
        if (i == 16) {
          await setTheme($, 'MATRIX');
          expect(settings.state.settings.themeId, kMatrixThemeId);
          expect(find.byType(JsonTreeView), findsOneWidget);
          expect(_row('"receipt-15"').hitTestable(), findsOneWidget);
          expect(
            _input($, 'tree_filter_field').controller.selection,
            selection,
          );
          expect(_input($, 'tree_filter_field').focusNode.hasFocus, isTrue);
        }
        await send(i);
        expect(_row('"receipt-$i"').hitTestable(), findsOneWidget);
        expect(_row('"receipt-${i - 1}"'), findsNothing);
        expect(_row('status'), findsNothing);
        final current = _input($, 'tree_filter_field');
        expect(current.controller.text, query);
        expect(current.controller.selection, selection);
        expect(current.focusNode.hasFocus, isTrue);
      }

      await sendShortcut($, LogicalKeyboardKey.escape, settle: false);
      expect(_input($, 'tree_filter_field').controller.text, isEmpty);
      expect(_row('status').hitTestable(), findsOneWidget);
      expect(_row('"receipt-30"').hitTestable(), findsOneWidget);
      expect(_row('trace'), findsNothing);
      await _copyTen($, clipboard, 30);
      expect(server.received, hasLength(31));
      expect($.tester.takeException(), isNull);
    },
  );

  patrolWidgetTest('navigate between body, scripts and Help without sending', (
    $,
  ) async {
    final server = await MockServer.start();
    addTearDown(server.close);
    // sendKeyEvent produces a Flutter key, without the AppKit text
    // selector that follows an unhandled Tab. Register the test input
    // client so editable text receives the same insertTab: command.
    final input = $.tester.testTextInput;
    if (!input.isRegistered) {
      input.register();
      addTearDown(input.unregister);
    }
    await bootGetman($);
    // Patrol's enterText unregisters the client immediately afterwards.
    await $.tester.enterText(_visible('url_field'), server.baseUrl);
    expect(input.isRegistered, isTrue);
    await $.tester.pump();
    final tabs = $.tester.element(_visible('url_field')).read<TabsBloc>();
    final original = tabs.state.activeTab!;
    expect(original.config.url, server.baseUrl);
    bool focused(Finder finder) =>
        finder.evaluate().length == 1 &&
        Focus.of($.tester.element(finder)).hasPrimaryFocus;
    bool editing() =>
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<JsonCodeEditor>() !=
        null;
    Future<void> stepUntil(bool Function() ready, String label) async {
      for (var i = 0; i < 24 && !ready(); i++) {
        expect(editing(), isFalse, reason: 'Unexpected editor before $label');
        await sendShortcut($, LogicalKeyboardKey.tab, settle: false);
      }
      expect(ready(), isTrue, reason: 'Could not reach $label by keyboard');
    }

    Future<void> selectSection(String name) async {
      await _command($, LogicalKeyboardKey.keyL);
      final tab = find.byKey(ValueKey('reqtab_tab_$name'));
      await stepUntil(() => focused(tab), name);
      await sendShortcut($, LogicalKeyboardKey.enter);
      await _command($, LogicalKeyboardKey.keyL);
      await stepUntil(editing, '$name editor');
    }

    Future<void> leaveBackwards() =>
        sendShortcut($, LogicalKeyboardKey.f6, shift: true);

    await selectSection('BODY');
    await leaveBackwards();
    expect(focused(find.text('GRAPHQL').hitTestable()), isTrue);
    await sendShortcut($, LogicalKeyboardKey.tab);
    expect(editing(), isTrue);
    await sendShortcut($, LogicalKeyboardKey.f6);
    expect(editing(), isFalse);

    await selectSection('SCRIPTS');
    await leaveBackwards();
    final help = find.text('HELP').hitTestable();
    expect(focused(help), isTrue);
    await sendShortcut($, LogicalKeyboardKey.enter);
    expect(find.text('SCRIPT HELP'), findsOneWidget);
    await sendShortcut($, LogicalKeyboardKey.escape);
    expect(find.text('SCRIPT HELP'), findsNothing);
    expect(focused(help), isTrue);

    expect(tabs.state.activeTab!.config, original.config);
    expect(tabs.state.activeTab!.tabId, original.tabId);
    expect(server.received, isEmpty);
  });

  patrolWidgetTest(
    '20 tabs preserve URL selections across search, keyboard and rapid resize',
    ($) async {
      final server = await MockServer.start();
      addTearDown(server.close);
      await bootGetman($);
      final context = $.tester.element(_visible('url_field'));
      final tabs = context.read<TabsBloc>();
      final settings = context.read<SettingsBloc>();
      final ids = <String>[];
      String url(int n) => server.url('/draft/${n.toString().padLeft(2, '0')}');
      TextSelection selection(int n) => TextSelection(
        baseOffset: 8 + n % 4,
        extentOffset: url(n).length - n % 3,
      );

      void expectDraft(int n) {
        expect(tabs.state.activeTab!.tabId, ids[n - 1]);
        final input = _input($, 'url_field');
        expect(input.controller.text, url(n));
        final view = $.tester.view;
        final width = view.physicalSize.width / view.devicePixelRatio;
        expect(
          input.controller.selection,
          selection(n),
          reason: 'Draft $n at width $width',
        );
        expect(tabs.state.activeTab!.config.url, url(n));
      }

      for (var i = 1; i <= 20; i++) {
        if (i == 11) {
          await setTheme($, 'MATRIX');
          expect(settings.state.settings.themeId, kMatrixThemeId);
          expectDraft(10);
        }
        if (i > 1) await _command($, LogicalKeyboardKey.keyN);
        expect(tabs.state.tabs, hasLength(i));
        ids.add(tabs.state.activeTab!.tabId);
        await $.tester.enterText(_visible('url_field'), url(i));
        await $.tester.pump();
        _input($, 'url_field').controller.selection = selection(i);
        await $.tester.pump();
        expectDraft(i);
      }
      expect(ids.toSet(), hasLength(20));
      // Count the actual mounted editors. The horizontal sliver deliberately
      // builds only visible chips and its cache even with 20 open tabs.
      expect(
        find.byType(RequestView, skipOffstage: false),
        findsNWidgets(kMaxLiveTabViews),
      );
      expect(
        find.byKey(ValueKey('view_${ids.first}'), skipOffstage: false),
        findsNothing,
      );

      // Reactivate evicted views and repeat a selection without settling.
      await _command($, LogicalKeyboardKey.digit1);
      expectDraft(1);
      await _command($, LogicalKeyboardKey.digit1);
      expectDraft(1);
      await _command($, LogicalKeyboardKey.digit9);
      expectDraft(9);

      await $.tester.tap(_visible('open_tabs_button'));
      await $.tester.pump();
      await $.tester.enterText(_visible('open_tabs_search_field'), '/draft/20');
      await $.tester.pump();
      await $.tester.tap(_visible('open_tabs_row_${ids.last}'));
      await $.tester.pump();
      expectDraft(20);

      await _command($, LogicalKeyboardKey.keyL);
      final editor = _input($, 'url_field');
      expect(editor.focusNode.hasFocus, isTrue);
      expect(
        editor.controller.selection,
        TextSelection(baseOffset: 0, extentOffset: url(20).length),
      );
      editor.controller.selection = selection(20);
      await $.tester.pump();
      await $.tester.tap(_visible('open_tabs_button'));
      await $.tester.pump();
      await $.tester.enterText(_visible('open_tabs_search_field'), '/draft/01');
      await $.tester.pump();
      for (final size in [const Size(860, 900), kE2eWindowSize]) {
        await resizeWindow($, size);
        final search = _input($, 'open_tabs_search_field');
        expect(search.controller.text, '/draft/01');
        expect(search.focusNode.hasFocus, isTrue);
        expect(_visible('open_tabs_row_${ids.first}'), findsOneWidget);
      }
      await sendShortcut($, LogicalKeyboardKey.escape, settle: false);
      expect(_visible('open_tabs_search_field'), findsNothing);
      await $.tester.pump();
      expectDraft(20);
      expect(editor.focusNode.hasFocus, isTrue);

      for (final size in [
        const Size(960, 900),
        const Size(880, 900),
        const Size(660, 900),
        const Size(460, 860),
        const Size(860, 900),
        kE2eWindowSize,
      ]) {
        await resizeWindow($, size);
        expectDraft(20);
        expect(_input($, 'url_field').focusNode.hasFocus, isTrue);
      }
      await setTheme($, 'CLASSIC');
      expect(settings.state.settings.themeId, kClassicThemeId);
      expectDraft(20);
      expect(tabs.state.tabs.map((tab) => tab.tabId), ids);
      expect(tabs.state.tabs.map((tab) => tab.config.url), [
        for (var i = 1; i <= 20; i++) url(i),
      ]);
      expect(server.received, isEmpty);
      expect($.tester.takeException(), isNull);
    },
  );
}
