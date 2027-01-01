// re_editor 0.10 records selection changes after Undo and groups typing by
// the previous line number even across paste or document replacement. Keep
// one history of CodeLineEditingValue references. Identify new revisions by
// CodeLines identity without joining text or copying the unchanged pages.
// JsonCodeEditor passes local Backspace/Delete events through the native
// action so only a held key can group successive same-line deletions.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:getman/features/tabs/presentation/widgets/code_clipboard.dart';
import 'package:re_editor/re_editor.dart';

enum _Operation { replay, fold, input }

class CodeEditHistoryController extends CodeLineEditingControllerDelegate {
  new({
    required CodeLineSpanBuilder spanBuilder,
    required CodeClipboardOwner? Function(CodeLineEditingController) owner,
  }) : super(delegate: CodeLineEditingController(spanBuilder: spanBuilder)) {
    _clipboard = CodeClipboard(this, owner);
    _current = value;
    delegate.addListener(_changed);
  }

  late final CodeClipboard _clipboard;

  @override
  Future<void> copy() => _clipboard.run(copy: super.copy);

  @override
  void cut() => unawaited(_clipboard.run(copy: super.copy, cut: true));

  @override
  void paste() => unawaited(_clipboard.run());

  final _past = <CodeLineEditingValue>[];
  final _future = <CodeLineEditingValue>[];
  late CodeLineEditingValue _current;
  _Operation? _operation;
  int? _typingLine;
  // Null outside runRevocableOp. Its first edit captures the entire batch.
  bool? _batchRecorded;

  // A hold ends on key up, focus transfer or another edit. Bound its life
  // even if a window loses a key up or stops delivering repeats.
  KeyEvent? _deleteKey;
  LogicalKeyboardKey? _heldDelete;
  FocusNode? _origin;
  Timer? _expiry;

  void endDeleteGesture() {
    if (_heldDelete == null) return;
    _expiry?.cancel();
    _expiry = null;
    _origin?.removeListener(_focusChanged);
    _origin = null;
    _heldDelete = null;
  }

  void _focusChanged() {
    if (_origin?.hasPrimaryFocus != true) endDeleteGesture();
  }

  // Dispatch re_editor's original action (including input notifications).
  // Shortcut intents alone cannot distinguish presses from repeats.
  KeyEventResult deleteFromKeyboard(KeyEvent event) {
    final context = primaryFocus?.context;
    if (context == null) return KeyEventResult.ignored;
    final intent = event.logicalKey == LogicalKeyboardKey.delete
        ? const CodeShortcutDeleteIntent(true)
        : const CodeShortcutDeleteIntent(false);
    final action = Actions.maybeFind<Intent>(context, intent: intent);
    if (action == null) return KeyEventResult.ignored;
    _deleteKey = event;
    try {
      final (enabled, result) = Actions.of(context)
          .invokeActionIfEnabled(action, intent, context);
      return enabled
          ? action.toKeyEventResult(intent, result)
          : KeyEventResult.ignored;
    } finally {
      _deleteKey = null;
    }
  }

  bool _continuesDelete(KeyEvent? event, CodeLineEditingValue previous) {
    final before = previous.selection;
    // At a line boundary Delete can join two lines without moving the
    // caret. Keep that join independent, including next to folded text.
    if (event == null ||
        _batchRecorded != null ||
        !before.isCollapsed ||
        !selection.isCollapsed ||
        isComposing ||
        before.extentIndex != selection.extentIndex ||
        (event.logicalKey == LogicalKeyboardKey.backspace
            ? before.extentOffset == 0
            : before.extentOffset ==
                  previous.codeLines[before.extentIndex].length)) {
      endDeleteGesture();
      return false;
    }
    final continues =
        event is KeyRepeatEvent && _heldDelete == event.logicalKey;
    _heldDelete = event.logicalKey;
    _origin ??= primaryFocus?..addListener(_focusChanged);
    _expiry?.cancel();
    _expiry = Timer(const Duration(seconds: 2), endDeleteGesture);
    return continues;
  }

  void _changed() {
    // Consume the operation before other listeners can make another edit.
    final operation = _operation;
    _operation = null;
    final deleteKey = _deleteKey;
    _deleteKey = null;
    final previous = _current;
    _current = value;
    if (identical(previous.codeLines, codeLines)) {
      if (previous.selection != selection || previous.composing != composing) {
        endDeleteGesture();
      }
      // Cursor keys, pointer taps and platform selection updates separate
      // two runs of typing even on one line. An input method can move its
      // own selection throughout the composition, including its last step.
      if (previous.selection != selection &&
          !previous.composing.isValid &&
          !isComposing) {
        _typingLine = null;
      }
      return;
    }

    // Keep the package's private cache at the live revision. Merely moving
    // the cursor can otherwise sever its forward branch and add a fake step.
    super.clearHistory();
    // For input over a multiline selection, composition continues on its
    // first line. A multiline paste ends on another line and stands alone.
    final line = previous.selection.startIndex;
    final typing =
        operation == _Operation.input &&
        _batchRecorded == null &&
        selection.extentIndex == line;
    final continues =
        typing && previous.selection.isSameLine && _typingLine == line;
    _typingLine = typing ? line : null;
    final deleting = _continuesDelete(deleteKey, previous);
    if (operation == _Operation.replay || operation == _Operation.fold) return;
    if (!continues && !deleting && _batchRecorded != true) _past.add(previous);
    if (_batchRecorded != null) _batchRecorded = true;
    _future.clear();
  }

  @override
  void runRevocableOp(VoidCallback op) {
    if (_batchRecorded != null) return super.runRevocableOp(op);
    _batchRecorded = false;
    try {
      super.runRevocableOp(op);
    } finally {
      _batchRecorded = null;
    }
  }

  void _perform(_Operation operation, VoidCallback change) {
    _operation = operation;
    try {
      change();
    } finally {
      _operation = null;
    }
  }

  @override
  void edit(TextEditingValue newValue) =>
      _perform(_Operation.input, () => super.edit(newValue));

  // Folding or revealing a Find result changes CodeLines without editing it.
  @override
  void collapseChunk(int index, int end) =>
      _perform(_Operation.fold, () => super.collapseChunk(index, end));

  @override
  void expandChunk(int index) =>
      _perform(_Operation.fold, () => super.expandChunk(index));

  @override
  bool get canUndo => _past.isNotEmpty;

  @override
  bool get canRedo => _future.isNotEmpty;

  @override
  void undo() => _restore(_past, _future);

  @override
  void redo() => _restore(_future, _past);

  void _restore(
    List<CodeLineEditingValue> from,
    List<CodeLineEditingValue> to,
  ) {
    if (from.isEmpty) return;
    final target = from.removeLast();
    to.add(value);
    // A past composition no longer belongs to the active input method.
    _perform(_Operation.replay, () {
      delegate.value = target.composing.isValid
          ? target.copyWith(composing: TextRange.empty)
          : target;
    });
  }

  @override
  void clearHistory() {
    endDeleteGesture();
    _past.clear();
    _future.clear();
    _typingLine = null;
    super.clearHistory();
  }

  @override
  void dispose() {
    _clipboard.cancel();
    endDeleteGesture();
    _past.clear();
    _future.clear();
    delegate.removeListener(_changed);
    super.dispose();
  }
}
