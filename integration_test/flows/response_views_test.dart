import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/ui/widgets/splitter.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_summary.dart';
import 'package:integration_test/integration_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

import '../support/actions.dart';
import '../support/app_harness.dart';
import '../support/mock_server.dart';

/// Flow: after a send, the response pane shows the status/time/size metadata,
/// the pretty/raw body toggle, and the response headers.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  patrolWidgetTest('shows metadata, body toggle, and headers', ($) async {
    final server = await MockServer.start(json: {'hello': 'world'});
    addTearDown(server.close);

    await bootGetman($);
    await sendTo($, server.url('/data'));
    await waitForStatus($, 200);

    // Verify the values in the split view even when there is only room
    // for compact badges. The synthetic JSON response is exactly 17 bytes.
    final summary = find.byType(ResponseSummary);
    Finder metric(Pattern value) => find
        .descendant(of: summary, matching: find.textContaining(value))
        .hitTestable();
    void expectValues() {
      expect(metric(RegExp(r'^200$')), findsOneWidget);
      expect(metric(RegExp(r'^\d+ ms$')), findsOneWidget);
      expect(metric(RegExp(r'^17 B$')), findsOneWidget);
    }

    expectValues();
    final divider = find
        .byWidgetPredicate(
          (widget) =>
              widget is Splitter &&
              widget.semanticLabel == 'Resize request pane',
        )
        .hitTestable();
    final initialWidth = $.tester.getSize(summary).width;
    await $.tester.drag(divider, const Offset(-250, 0));
    await $.pumpAndSettle();
    expect($.tester.getSize(summary).width, greaterThan(initialWidth));
    expectValues();
    for (final label in ['STATUS', 'TIME', 'SIZE']) {
      expect(metric(label), findsOneWidget);
    }
    expect(server.received, hasLength(1));

    // Body view pretty/raw toggle — exercise both segments.
    expect($(const ValueKey('body_toggle_PRETTY')), findsOneWidget);
    await $(const ValueKey('body_toggle_RAW')).tap();
    await $(const ValueKey('body_toggle_PRETTY')).tap();

    // Headers tab lists response headers (keys are upper-cased).
    await openResponseTab($, 'HEADERS');
    expect($(find.textContaining('CONTENT-TYPE')), findsWidgets);
  });
}
