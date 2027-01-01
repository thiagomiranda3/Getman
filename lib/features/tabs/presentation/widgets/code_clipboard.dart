// re_editor forwards keyboard and menu actions through the app's controller.
// A clipboard exchange may outlive a selection, pane or tab. Only the original
// editor can accept it, and Cut is a copy until the platform acknowledges it.
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/widgets/request_input.dart';
import 'package:getman/features/tabs/presentation/widgets/smart_paste_action.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

typedef CodeClipboardOwner = ({
  BuildContext context,
  String? tabId,
  bool readOnly,
});

class CodeClipboard {
  new(this._controller, this._owner);

  final CodeLineEditingController _controller;
  final CodeClipboardOwner? Function(CodeLineEditingController) _owner;
  VoidCallback? _cancel;

  void cancel() => _cancel?.call();

  Future<void> run({Future<void> Function()? copy, bool cut = false}) async {
    final edit = copy == null || cut;
    final owner = _owner(_controller);
    final context = owner?.context;
    if (edit && (_controller.isComposing || owner?.readOnly == true)) return;
    final route = context == null ? null : ModalRoute.of(context);
    final visibility = context == null
        ? null
        : TickerMode.getValuesNotifier(context);
    if (route?.isCurrent == false || visibility?.value.enabled == false) return;
    cancel();
    RequestClipboardEdit? request;
    if (edit && context != null && owner?.tabId != null) {
      final tabs = context.read<TabsBloc?>();
      if (tabs != null) {
        request = RequestClipboardEdit.begin(tabs, owner!.tabId!, cut: cut);
        if (request == null) return;
      }
    }

    final focus = FocusManager.instance.primaryFocus;
    var active = true;
    bool current() =>
        active &&
        request?.active != false &&
        route?.isCurrent != false &&
        (context == null || context.mounted && _owner(_controller) == owner);

    // Controllers can outlive their input widgets. A temporary listener
    // also retires edits followed immediately by Undo or reselection.
    void checkFocus() {
      final next = FocusManager.instance.primaryFocus;
      if (next != focus && isEditorFocus(next)) cancel();
    }

    void checkVisible() {
      if (visibility?.value.enabled == false) cancel();
    }

    _cancel = () {
      active = false;
      _cancel = null;
      _controller.removeListener(cancel);
      visibility?.removeListener(checkVisible);
      if (request == null) FocusManager.instance.removeListener(checkFocus);
      request?.cancel();
    };
    _controller.addListener(cancel);
    visibility?.addListener(checkVisible);
    if (request == null) FocusManager.instance.addListener(checkFocus);
    String? text;
    try {
      if (copy != null) {
        await copy();
      } else {
        text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      }
    } on Object {
      if (current() && context != null && context.mounted) {
        showAppSnackBar(
          context,
          copy == null ? context.l10n.pasteFailed : context.l10n.copyFailed,
        );
      }
      if (active) cancel();
      return;
    }
    final apply = current();
    if (active) cancel();
    if (!apply) return;
    if (cut) {
      if (!_controller.selection.isCollapsed) {
        _controller.deleteSelection();
      } else if (_controller.extentLine.chunkParent) {
        _cutFoldHeader();
      } else {
        _controller.deleteSelectionLines();
      }
    } else if (text != null && text.isNotEmpty) {
      _controller.replaceSelection(text);
    }
  }

  // With no selection re_editor copies only the visible line. Removing
  // that line as a unit would discard hidden lines that were never copied.
  // Promote them in one edit so Undo restores the exact original fold.
  void _cutFoldHeader() {
    final lines = _controller.codeLines;
    final selection = _controller.selection;
    final index = selection.extentIndex;
    final children = lines[index].chunks;
    final remaining = lines.sublines(0, index)..addAll(children);
    if (index + 1 < lines.length) remaining.addFrom(lines, index + 1);
    _controller.value = _controller.value.copyWith(
      codeLines: remaining,
      selection: CodeLineSelection.collapsed(
        index: index,
        offset: selection.extentOffset.clamp(0, children.first.length),
      ),
    );
    _controller.makeCursorCenterIfInvisible();
  }
}
