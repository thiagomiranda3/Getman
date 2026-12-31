import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:integration_test/integration_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

import '../support/actions.dart';
import '../support/app_harness.dart';
import '../support/mock_server.dart';

/// Exercise the same HTTP request with every registered theme. This catches
/// in-flight mount, disposal and overflow errors on both quiet and animated
/// surfaces. Enter the URL on the boot theme before any continuous animation.
void _expectAppAlive(PatrolTester $) {
  expect(
    $(find.byKey(const ValueKey('url_field')).hitTestable()),
    findsOneWidget,
    reason: 'App must still render the request UI after a themed send.',
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final descriptor in appThemes.values) {
    final theme = descriptor.displayName;
    patrolWidgetTest('$theme: send under in-flight motion renders 200', (
      $,
    ) async {
      final server = await MockServer.start(json: {'theme': theme});
      addTearDown(server.close);

      await bootGetman($);
      await enterUrl($, server.url('/motion'));
      if (descriptor.id != defaultThemeId) await setTheme($, theme);

      await tapSend($);
      await waitForStatus($, 200);
      _expectAppAlive($);
      expect(server.received, hasLength(1));
    });
  }
}
