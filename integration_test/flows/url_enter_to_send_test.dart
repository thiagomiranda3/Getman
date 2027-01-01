import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/ui/material.dart' show TextField;
import 'package:integration_test/integration_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

import '../support/actions.dart';
import '../support/app_harness.dart';
import '../support/mock_server.dart';

/// PR #62: submitting the URL field (Enter) sends the request, and the field
/// re-focuses afterwards so a second Enter re-sends without re-clicking.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  patrolWidgetTest('Enter in the URL field sends the request', ($) async {
    var replies = 0;
    final server = await MockServer.start(
      responder: (request) {
        request.response
          ..statusCode = replies++ == 0 ? 200 : 201
          ..write('ok');
      },
    );
    addTearDown(server.close);

    await bootGetman($);
    await enterUrl($, server.url('/enter-send'));

    // patrol's enterText unfocuses the field and tears down the test IME
    // connection when it finishes — re-register the test input, then tap the
    // field so EditableText re-attaches a client the "done" action can reach.
    $.tester.testTextInput.register();
    addTearDown($.tester.testTextInput.unregister);
    await $(find.byKey(const ValueKey('url_field')).hitTestable()).tap();
    await $.tester.pump();

    // The IME "done" action is what a physical Enter produces on desktop.
    await $.tester.testTextInput.receiveAction(TextInputAction.done);
    await $.tester.pump();
    await waitForStatus($, 200);
    expect(server.received, hasLength(1));

    // The field re-focuses after submit, so a plain Enter can re-send.
    final urlField = $.tester.widget<TextField>(
      find.byKey(const ValueKey('url_field')).hitTestable(),
    );
    expect(
      urlField.focusNode!.hasFocus,
      isTrue,
      reason: 'URL field must re-focus after submit so Enter re-sends',
    );

    // A real second Enter uses the existing input client. A second tap
    // here can select text and open the native editing toolbar instead.
    // Wait for a distinct status so a stale 200 cannot satisfy the test.
    expect($.tester.testTextInput.hasAnyClients, isTrue);
    await $.tester.testTextInput.receiveAction(TextInputAction.done);
    await $.tester.pump();
    await waitForStatus($, 201);
    expect(server.received, hasLength(2));
    expect(
      server.received.map((request) => request.uri.path),
      everyElement('/enter-send'),
    );
    expect(urlField.focusNode!.hasPrimaryFocus, isTrue);
  });
}
