import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:integration_test/integration_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

import '../support/actions.dart';
import '../support/app_harness.dart';
import '../support/mock_server.dart';

/// Select the boot theme last so a pass never starts with the selected
/// dropdown label. Derive both passes from the full registry.
final List<String> _themeOrder = [
  for (final theme in appThemes.values)
    if (theme.id != defaultThemeId) theme.displayName,
  appThemes[defaultThemeId]!.displayName,
];

void _expectAppAlive(PatrolTester $) {
  expect(
    $(find.byKey(const ValueKey('url_field')).hitTestable()),
    findsOneWidget,
    reason: 'App must still render the request UI after a theme/mode change.',
  );
}

/// Stress the theming + visual-mode toggles: every theme in light + dark,
/// rapid back-and-forth switching, and compact mode. The helpers use bounded
/// pumps because some themes animate continuously. Any unhandled exception
/// fails the test.
///
/// (The old "REDUCE VISUAL EFFECTS toggled repeatedly" guard was dropped when
/// that setting was removed from the app — `reduceEffects` is now a fixed
/// `false`, so there is no user-facing toggle to exercise.)
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  patrolWidgetTest('every theme renders in light and dark', ($) async {
    await bootGetman($); // starts on CLASSIC, light

    for (final name in _themeOrder) {
      await setTheme($, name);
      _expectAppAlive($);
    }

    await toggleSettingRow($, 'DARK MODE'); // now dark
    for (final name in _themeOrder) {
      await setTheme($, name);
      _expectAppAlive($);
    }
  });

  patrolWidgetTest('rapid glass<->flat theme switching is stable', ($) async {
    final server = await MockServer.start(json: {'glass': true});
    addTearDown(server.close);

    await bootGetman($);
    // Enter the URL on the static default theme (enterText pumpAndSettles,
    // which would hang under an animated theme), then switch to glass + send.
    await enterUrl($, server.url('/glassy'));

    await setTheme($, 'LIQUID GLASS');
    await setTheme($, 'BRUTALIST');
    await setTheme($, 'LIQUID GLASS');
    await setTheme($, 'DRACULA');
    await setTheme($, 'LIQUID GLASS');
    _expectAppAlive($);

    // A request still sends + renders under the glass theme.
    await tapSend($);
    await waitForStatus($, 200);
  });

  patrolWidgetTest('compact + dark + theme renders and sends', ($) async {
    final server = await MockServer.start(json: {'ok': true});
    addTearDown(server.close);

    await bootGetman($);
    await setTheme($, 'EDITORIAL');
    await toggleSettingRow($, 'DARK MODE');
    await toggleSettingRow($, 'COMPACT MODE');
    _expectAppAlive($);

    await enterUrl($, server.url('/compact'));
    await tapSend($);
    await waitForStatus($, 200);
    expect(server.received, hasLength(1));
  });
}
