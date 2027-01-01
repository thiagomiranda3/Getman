// Native URL paste uses Flutter's PasteTextIntent and selection toolbar.
import 'package:flutter/services.dart';

void Function()? watchBrowserUrlPaste({
  required int viewId,
  required TextEditingValue? Function() currentEditor,
  required bool Function(String text) onPaste,
}) => null;
