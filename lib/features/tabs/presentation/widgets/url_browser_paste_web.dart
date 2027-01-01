// Browser paste reaches Flutter as an already flattened text edit. Listen
// only inside this FlutterView's input hosts while its URL owns focus. The
// engine DOM can change with Flutter upgrades. Leave unknown layouts native.
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

void Function()? watchBrowserUrlPaste({
  required int viewId,
  required TextEditingValue? Function() currentEditor,
  required bool Function(String text) onPaste,
}) {
  final host = ui_web.views.getHostElement(viewId) as web.Element?;
  final view = host?.querySelector('flutter-view[flt-view-id="$viewId"]');
  if (view == null) return null;
  final editing = view.querySelector(':scope > flt-text-editing-host');
  final semantics = view.querySelector(':scope > flt-semantics-host');

  void handle(web.Event event) {
    final target = event.target;
    if (!event.cancelable ||
        event.defaultPrevented ||
        !event.isA<web.ClipboardEvent>() ||
        target == null ||
        !target.isA<web.HTMLInputElement>()) {
      return;
    }
    final input = target as web.HTMLInputElement;
    // The standard engine editor is type=text, even for a desktop URL.
    // With accessibility enabled each field has its own semantic input.
    final isEditor = event.currentTarget == editing
        ? input.type == 'text' && input.classList.contains('flt-text-editing')
        : input.matches('input[type=url][data-semantics-role=text-field]');
    if (!isEditor ||
        input.ownerDocument?.activeElement != input ||
        input.readOnly ||
        input.disabled) {
      return;
    }
    final value = currentEditor();
    if (value == null ||
        !value.selection.isValid ||
        !value.composing.isCollapsed ||
        input.value != value.text ||
        input.selectionStart != value.selection.start ||
        input.selectionEnd != value.selection.end) {
      return;
    }
    final String? text;
    try {
      text = (event as web.ClipboardEvent).clipboardData?.getData('text/plain');
    } on Object {
      // A restricted event must still reach the browser's native editor.
      return;
    }
    if (text != null && text.isNotEmpty && onPaste(text)) {
      event.preventDefault();
    }
  }

  final listener = handle.toJS;
  editing?.addEventListener('paste', listener);
  semantics?.addEventListener('paste', listener);
  return () {
    editing?.removeEventListener('paste', listener);
    semantics?.removeEventListener('paste', listener);
  };
}
