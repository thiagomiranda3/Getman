// Run the Control map in a fresh suite, including when compiled for the web.
import 'package:flutter/foundation.dart';

import '../../support/editor_shortcut_checks.dart';

void main() => checkEditorShortcuts(TargetPlatform.windows);
