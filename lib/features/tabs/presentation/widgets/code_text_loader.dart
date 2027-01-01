// Prepares large editor documents off the UI isolate. Revisions reject stale
// completions after newer model values, user edits or disposal. The controller
// and its undo history always stay on the UI isolate.
import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:getman/core/utils/json_utils.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart';
import 'package:re_editor/re_editor.dart';

/// Applies a replacement only while its originating editor is current.
/// User edits such as Beautify keep undo. Read-only response loads discard
/// it so the editor cannot retain a second, unbounded response history.
Future<bool> replaceCodeText(
  CodeLineEditingController controller,
  String text, {
  required bool Function() isCurrent,
  bool recordUndo = true,
  Future<CodeLines> Function(String) prepare = indexCodeLines,
}) async {
  if (!isCurrent()) return false;
  final lines = text.length < 64 * 1024 ? text.codeLines : await prepare(text);
  if (!isCurrent()) return false;
  final value = CodeLineEditingValue(codeLines: lines);
  if (recordUndo) {
    controller.runRevocableOp(() => controller.value = value);
  } else {
    controller
      ..value = value
      ..clearHistory();
  }
  return true;
}

enum BeautifyResult { applied, unchanged, obsolete }

/// The toolbar and keyboard shortcut share the same document snapshot.
/// A different revision wins even when the user undid back to identical text.
Future<BeautifyResult> beautifyCodeText(
  CodeLineEditingController controller, {
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) return BeautifyResult.obsolete;
  final lines = controller.codeLines;
  final source = currentDocumentText(controller);
  // Undo can restore the identical CodeLines instance. Remember intervening
  // edits so the pending replacement cannot truncate the user's redo stack.
  var edited = false;
  void observe() {
    if (!identical(lines, controller.codeLines)) edited = true;
  }

  bool current() =>
      !edited && isCurrent() && identical(lines, controller.codeLines);
  controller.addListener(observe);
  try {
    final pretty = await JsonUtils.prettify(source);
    if (!current()) return BeautifyResult.obsolete;
    if (pretty == source) return BeautifyResult.unchanged;
    final applied = await replaceCodeText(
      controller,
      pretty,
      isCurrent: current,
    );
    return applied ? BeautifyResult.applied : BeautifyResult.obsolete;
  } finally {
    controller.removeListener(observe);
  }
}

class CodeTextLoader {
  new(this.controller, this.onReady, {this.prepare = _prepare})
    : _lines = controller.codeLines;

  final CodeLineEditingController controller;
  final VoidCallback onReady;
  final Future<CodeLines> Function(String) prepare;
  CodeLines _lines;
  // RequestView can publish several edits before the first of their BLoC
  // notifications arrives. Consume those in order for this input only.
  // A restore or a change to the other input must take effect immediately.
  final _pending = Queue<String>();
  String? _modelText;
  int _revision = 0;
  bool _disposed = false;
  bool _applying = false;
  bool loading = false;
  Object? error;

  static Future<CodeLines> _prepare(String text) => indexCodeLines(text);

  void load(String text) {
    if (_disposed || text == _modelText) return;
    _modelText = text;
    if (_pending.isNotEmpty) {
      if (_pending.removeFirst() == text) return;
      _pending.clear();
    }
    error = null;
    final revision = ++_revision;
    if (text.length < 64 * 1024) {
      _apply(text.codeLines);
    } else {
      loading = true;
      unawaited(_load(text, revision));
    }
  }

  Future<void> _load(String text, int revision) async {
    try {
      final lines = await prepare(text);
      if (_disposed || revision != _revision) return;
      _apply(lines);
    } on Object catch (failure) {
      if (_disposed || revision != _revision) return;
      error = failure;
      loading = false;
    }
    if (!_disposed && revision == _revision) onReady();
  }

  void _apply(CodeLines lines) {
    _applying = true;
    try {
      controller.runRevocableOp(() {
        controller.value = CodeLineEditingValue(codeLines: lines);
      });
      _lines = controller.codeLines;
      loading = false;
    } finally {
      _applying = false;
    }
  }

  /// Selection-only notifications do not join all document lines again.
  String? takeEdit() {
    if (_applying || identical(_lines, controller.codeLines)) return null;
    _lines = controller.codeLines;
    _revision++;
    loading = false;
    error = null;
    final text = currentDocumentText(controller);
    if (text == (_pending.isEmpty ? _modelText : _pending.last)) return null;
    _pending.addLast(text);
    return text;
  }

  void dispose() {
    _disposed = true;
    _revision++;
  }
}
