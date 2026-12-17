// Load the same bundled typefaces as the app before rendering a test frame.
// Late font loads can schedule layout after the test tree is disposed.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setUpAll(() async {
    // Pure Dart suites must keep their normal network and binding behavior.
    if (kIsWeb || BindingBase.debugBindingType() == null) return;
    GoogleFonts.config.allowRuntimeFetching = false;
    await GoogleFonts.pendingFonts([
      GoogleFonts.interTextTheme(),
      GoogleFonts.lexendTextTheme(),
      GoogleFonts.frauncesTextTheme(),
      GoogleFonts.spectralTextTheme(),
      GoogleFonts.jetBrainsMono(),
      GoogleFonts.cinzel(),
      GoogleFonts.cinzelDecorative(),
      GoogleFonts.ibmPlexMono(),
      GoogleFonts.firaCode(),
    ]);
  });
  await testMain();
}
