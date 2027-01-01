import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/di/injection_container.dart' as di;
import 'package:getman/core/ui/material.dart' show ListTile;
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:integration_test/integration_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

import '../support/actions.dart';
import '../support/app_harness.dart';
import '../support/mock_server.dart';

/// Cross-feature flow: a sent request lands in the HISTORY side panel, and
/// tapping it reopens the request so it can be sent again.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  patrolWidgetTest(
    'revisit a 201 by mouse and keyboard without repeating the POST',
    ($) async {
      final server = await MockServer.start(
        status: 201,
        json: {'order': 'created'},
      );
      addTearDown(server.close);
      await bootGetman($);
      await openSettings($);
      await $('SAVE RESPONSE').tap();
      await $('CLOSE').tap();
      await $.pumpAndSettle();

      final url = server.url('/history-captured-post');
      await setMethod($, 'POST');
      await sendTo($, url);
      await waitForStatus($, 201);
      await newTab($);
      await openSideMenuTab($, 'HISTORY');
      await $(find.text(url).hitTestable()).first.tap();
      await waitForStatus($, 201);
      expect($(const ValueKey('response_context')), findsOneWidget);
      expect(server.received.single.method, 'POST');
      final tabs = di.sl<TabsBloc>();
      final mousePreview = tabs.state.activeTab!;
      expect(mousePreview.viewedHistoryEntryId, isNotNull);
      expect(mousePreview.collectionNodeId, isNull);

      await newTab($);
      await sendShortcut($, LogicalKeyboardKey.keyK, meta: true);
      // Patrol's default hides the keyboard and unfocuses the field.
      await $(const ValueKey('palette_search_field'))
          .enterText('history-captured-post', hideKeyboard: false);
      final result = find.byKey(const ValueKey('palette_result_0'));
      await $(find.descendant(of: result, matching: find.text(url)))
          .waitUntilVisible();
      expect(
        find.descendant(of: result, matching: find.text('History')),
        findsOneWidget,
      );
      final editor = $.tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const ValueKey('palette_search_field')),
          matching: find.byType(EditableText),
        ),
      );
      expect(editor.focusNode.hasFocus, isTrue);
      await sendShortcut($, LogicalKeyboardKey.enter);
      expect(find.byKey(const ValueKey('palette_search_field')), findsNothing);
      expect(activeUrl($), url);
      await waitForStatus($, 201);
      expect($(const ValueKey('response_context')), findsOneWidget);
      // The tab strip may only mount a subset of the five tabs.
      expect(tabs.state.tabs, hasLength(5));
      final keyboardPreview = tabs.state.activeTab!;
      expect(keyboardPreview.tabId, isNot(mousePreview.tabId));
      expect(keyboardPreview.config.id, isNot(mousePreview.config.id));
      expect(keyboardPreview.collectionNodeId, isNull);
      expect(
        keyboardPreview.viewedHistoryEntryId,
        mousePreview.viewedHistoryEntryId,
      );
      expect(keyboardPreview.response?.body, contains('created'));
      expect(server.received, hasLength(1));
    },
  );

  patrolWidgetTest('records a send in history and re-sends it', ($) async {
    final server = await MockServer.start(json: {'ok': true});
    addTearDown(server.close);

    await bootGetman($);

    final url = server.url('/ping');
    await sendTo($, url);
    await waitForStatus($, 200);
    expect(server.received, hasLength(1));

    // The send shows up in the HISTORY tab of the side menu.
    await openSideMenuTab($, 'HISTORY');
    final historyTile = find.ancestor(
      of: find.text(url),
      matching: find.byType(ListTile),
    );
    expect($(historyTile), findsOneWidget);

    // Re-open it from history (opens a new tab) and send again.
    await $(historyTile).tap();
    await $('No response was saved with this history entry.')
        .waitUntilVisible();
    expect(server.received, hasLength(1));
    await tapSend($);
    await waitForStatus($, 200);

    expect(server.received, hasLength(2));
    expect(server.received.every((r) => r.uri.path == '/ping'), isTrue);
  });
}
