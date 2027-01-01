// Keep android editor bindings isolated from the other boot suites.
import 'package:flutter/foundation.dart';

import 'main_screen_boot_test.dart' show checkCodeClipboard;

void main() => checkCodeClipboard(TargetPlatform.android);
