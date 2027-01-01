// Desktop browsers select an HTML mirror containing only mounted chunks.
// Keep that view small. Supply the full selection only at Copy, for the
// specific context menu that was opened on the selected response.
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:web/web.dart' as web;

void Function()? watchLargeResponseMenu({
  required int viewId,
  required String? Function() selectedText,
}) {
  final host = ui_web.views.getHostElement(viewId) as web.Element?;
  final view = host?.querySelector('flutter-view[flt-view-id="$viewId"]');
  if (view == null) return null;

  // PlatformSelectableRegionContextMenu uses Range.selectNode for the
  // mirror before displaying the browser menu. Leave other DOM selections
  // alone, including future engine layouts we do not recognize.
  bool selected(web.Element element) {
    final selection = web.window.getSelection();
    if (selection == null || selection.rangeCount != 1) return false;
    final range = selection.getRangeAt(0);
    final parent = element.parentNode;
    return parent != null &&
        range.startContainer == parent &&
        range.endContainer == parent &&
        range.endOffset == range.startOffset + 1 &&
        parent.childNodes.item(range.startOffset) == element;
  }

  web.Element? menu;
  late void Function() detach;
  final opened = (web.Event event) {
    final target = event.target;
    if (menu != null || target == null || !target.isA<web.Element>()) {
      detach();
      return;
    }
    final element = target as web.Element;
    if (!element.classList.contains('web-selectable-region-context-menu') ||
        !selected(element)) {
      detach();
      return;
    }
    menu = element;
  }.toJS;
  final copy = (web.Event event) {
    final element = menu;
    detach();
    if (element == null ||
        !view.contains(element) ||
        (event.target != view &&
            event.target != element.parentNode &&
            event.target != element) ||
        !event.cancelable ||
        event.defaultPrevented ||
        !event.isA<web.ClipboardEvent>() ||
        !selected(element)) {
      return;
    }
    final text = selectedText();
    final clipboard = (event as web.ClipboardEvent).clipboardData;
    if (text == null || clipboard == null) return;
    try {
      clipboard.setData('text/plain', text);
      event.preventDefault();
    } on Object {
      // A restricted event must still reach the browser's normal command.
    }
  }.toJS;
  final cancel = ((web.Event event) => detach()).toJS;
  detach = () {
    menu = null;
    view
      ..removeEventListener('contextmenu', opened)
      ..removeEventListener('copy', copy)
      ..removeEventListener('pointerdown', cancel, true.toJS)
      ..removeEventListener('keydown', cancel, true.toJS);
  };
  view
    ..addEventListener('contextmenu', opened)
    ..addEventListener('copy', copy)
    ..addEventListener('pointerdown', cancel, true.toJS)
    ..addEventListener('keydown', cancel, true.toJS);
  return detach;
}
