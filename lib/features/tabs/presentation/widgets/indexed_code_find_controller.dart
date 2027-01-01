// Shared re_editor find adapter. Search one immutable text revision at
// a time, coalesce further edits, and project only viewport hits for paint.
// The editor keeps its controllers, focus, folds, selection and undo stack.
import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/code_find_index.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart';
import 'package:re_editor/re_editor.dart';

class IndexedCodeFindController extends ValueNotifier<CodeFindValue?>
    implements CodeFindController {
  new(this._editor) : _lines = _editor.codeLines, super(null) {
    findInputController.addListener(_queryChanged);
    _editor.addListener(_edited);
  }

  final CodeLineEditingController _editor;
  CodeLines _lines;
  int _revision = 0;
  bool _running = false;
  bool _disposed = false;
  bool _revealing = false;
  bool _revealOnScan = false;
  bool _preserveSelection = false;
  bool _replacing = false;
  bool _afterReplacement = false;
  bool _externalPreview = false;

  // The debounced input belongs to the search session. A new response may
  // replace the entire viewer before the pending keystrokes reach the index.
  final draft = TextEditingController();
  late final _highlights = _Highlights(_visible);
  (int, int)? _range;
  CodeIndicatorValueNotifier? _indicator;

  @override
  final findInputController = TextEditingController();
  @override
  final replaceInputController = TextEditingController();
  @override
  final findInputFocusNode = FocusNode();
  @override
  final replaceInputFocusNode = FocusNode();

  @override
  void dispose() {
    _disposed = true;
    _indicator?.removeListener(_updateVisibleLines);
    _editor.removeListener(_edited);
    draft.dispose();
    findInputController.dispose();
    replaceInputController.dispose();
    findInputFocusNode.dispose();
    replaceInputFocusNode.dispose();
    super.dispose();
  }

  @override
  void close() {
    _externalPreview = false;
    _revision++;
    _highlights.invalidate();
    value = null;
  }

  @override
  void findMode() => _open(false);

  @override
  void replaceMode() => _open(true);

  void _open(bool replace) {
    final selection = _editor.selection;
    final windowed = needsWindowedFind(_editor.codeLines, maxRenderedLineChars);
    findInputController.removeListener(_queryChanged);
    if (!selection.isCollapsed && selection.isSameLine) {
      findInputController.text =
          windowed && selection.endOffset - selection.startOffset > 1024
          ? ''
          : _editor.selectedText;
    }
    _selectAll(findInputController);
    draft.value = findInputController.value;
    findInputController.addListener(_queryChanged);
    // Both re_editor shortcuts open the same Getman bar. A replace field
    // is never mounted, so focusing it would leave typing in the document.
    findInputFocusNode.requestFocus();
    final previous = value ?? const CodeFindValue.empty();
    _request(
      previous.option.copyWith(pattern: findInputController.text),
      replace: replace || previous.replaceMode,
    );
  }

  void _selectAll(TextEditingController input) {
    input.selection = TextSelection(
      baseOffset: 0,
      extentOffset: input.text.length,
    );
  }

  @override
  void focusOnFindInput() {
    findInputFocusNode.requestFocus();
    _selectAll(findInputController);
  }

  @override
  void focusOnReplaceInput() {
    replaceInputFocusNode.requestFocus();
    _selectAll(replaceInputController);
  }

  @override
  void toggleMode() {
    final previous = value;
    if (previous == null) return;
    value = previous.copyWith(
      replaceMode: !previous.replaceMode,
      result: previous.result,
    );
  }

  @override
  void toggleRegex() {
    final option = value?.option;
    if (option != null) _request(option.copyWith(regex: !option.regex));
  }

  @override
  void toggleCaseSensitive() {
    final option = value?.option;
    if (option != null) {
      _request(option.copyWith(caseSensitive: !option.caseSensitive));
    }
  }

  void _queryChanged() {
    final option = value?.option;
    if (option == null || option.pattern == findInputController.text) return;
    _request(option.copyWith(pattern: findInputController.text));
  }

  // A large, unhighlighted response has no mounted CodeEditor. Do not
  // scan the previous response or request focus on an automatic transition.
  void showPreview({required bool focus}) {
    if (value == null && !focus) return;
    _externalPreview = true;
    _revision++;
    _highlights.invalidate();
    value = const CodeFindValue.empty();
    if (focus) findInputFocusNode.requestFocus();
  }

  void resumeEditor() {
    if (!_externalPreview) return;
    _externalPreview = false;
    _resumeDraft();
  }

  void _resumeDraft() {
    final option = value?.option;
    if (option == null) return;
    findInputController.removeListener(_queryChanged);
    findInputController.value = draft.value;
    findInputController.addListener(_queryChanged);
    _request(option.copyWith(pattern: draft.text), reveal: false);
  }

  void _edited() {
    if (identical(_lines, _editor.codeLines)) return;
    final previous = _lines;
    _lines = _editor.codeLines;
    final option = value?.option;
    if (_revealing || _externalPreview || option == null) return;
    if (needsWindowedFind(previous, maxRenderedLineChars)) {
      _resumeDraft();
    } else {
      _request(option, reveal: _replacing);
    }
  }

  void _request(CodeFindOption option, {bool? replace, bool reveal = true}) {
    _revision++;
    _revealOnScan = reveal;
    _afterReplacement = _replacing;
    _highlights.invalidate();
    // LargeLineFindGuard owns find for oversized lines. Starting a second
    // invisible scan here would defeat its bounded rendering and search.
    final search =
        option.pattern.isNotEmpty &&
        !needsWindowedFind(_lines, maxRenderedLineChars);
    value = CodeFindValue(
      option: option,
      replaceMode: replace ?? value?.replaceMode ?? false,
      searching: search,
    );
    if (search && !_running) unawaited(_scan());
  }

  Future<void> _scan() async {
    _running = true;
    try {
      while (!_disposed && value?.searching == true) {
        final revision = _revision;
        final option = value!.option;
        final matches = await compute(searchCodeText, (
          text: currentDocumentText(_editor),
          separator: _editor.options.lineBreak.value,
          option: option,
        ));
        if (_disposed || revision != _revision) continue;
        if (matches.isEmpty) {
          value = value!.copyWith(result: null, searching: false);
          continue;
        }
        final selection = _folded
            ? _editor.unfoldLineSelection
            : _editor.selection;
        final index = matches.near(
          selection,
          afterReplacement: _afterReplacement,
        );
        _publish(
          CodeFindResult(
            index: index,
            matches: matches,
            option: option,
            codeLines: _lines,
            dirty: false,
          ),
          reveal: _revealOnScan,
        );
      }
    } finally {
      _running = false;
    }
  }

  bool get _folded => _lines.length != _editor.lineCount;

  void _publish(CodeFindResult result, {bool reveal = true}) {
    final match = result.currentMatch!;
    // Folding a row also publishes new CodeLines. Only an explicit search
    // or navigation should open a fold the user just closed.
    if (reveal && _folded) {
      _revealing = true;
      try {
        for (final row in {match.startIndex, match.endIndex}) {
          var position = _editor.lineIndex2Index(row);
          while (position.chunkIndex >= 0) {
            _editor.expandChunk(position.index);
            position = _editor.lineIndex2Index(row);
          }
        }
      } finally {
        _revealing = false;
      }
    }
    _highlights.invalidate();
    // re_editor reads currentMatchSelection synchronously on notification.
    // Writing even a selection to the document after Undo discards Redo.
    _preserveSelection = !reveal && _editor.canRedo;
    try {
      value = value!.copyWith(
        result: result.copyWith(codeLines: _lines),
        searching: false,
      );
    } finally {
      _preserveSelection = false;
    }
  }

  @override
  void nextMatch() => _step(true);
  @override
  void previousMatch() => _step(false);

  void _step(bool forward) {
    final result = value?.result;
    if (result == null) return;
    _publish(forward ? result.next : result.previous);
    if (result.matches.length == 1) {
      final selection = currentMatchSelection;
      if (selection != null) {
        _editor.makePositionCenterIfInvisible(selection.start);
      }
    }
  }

  @override
  void replaceMatch() => _replace(all: false);
  @override
  void replaceAllMatches() => _replace(all: true);

  void _replace({required bool all}) {
    final result = value?.result;
    if (result == null) return;
    _replacing = true;
    try {
      if (all) {
        _editor.replaceAll(result.option.regExp!, replaceInputController.text);
      } else {
        final selection = currentMatchSelection;
        if (selection == null) return;
        _editor.replaceSelection(replaceInputController.text, selection);
        if (identical(result, value?.result)) nextMatch();
      }
    } finally {
      _replacing = false;
    }
  }

  @override
  CodeLineSelection? convertMatchToSelection(CodeLineSelection match) {
    if (!_folded) return match;
    final start = _editor.lineIndex2Index(match.startIndex);
    final end = match.isSameLine
        ? start
        : _editor.lineIndex2Index(match.endIndex);
    if (start.chunkIndex >= 0 || end.chunkIndex >= 0) return null;
    return match.copyWith(baseIndex: start.index, extentIndex: end.index);
  }

  @override
  CodeLineSelection? get currentMatchSelection {
    if (_preserveSelection) return null;
    final match = value?.result?.currentMatch;
    return match == null ? null : convertMatchToSelection(match);
  }

  /// The editor can remount with a different gutter on a theme or mode change.
  void observeViewport(CodeIndicatorValueNotifier notifier) {
    if (identical(notifier, _indicator)) return;
    _indicator?.removeListener(_updateVisibleLines);
    _indicator = notifier..addListener(_updateVisibleLines);
    _range = null;
    _highlights.invalidate();
    _updateVisibleLines();
  }

  void _updateVisibleLines() {
    final paragraphs = _indicator?.value?.paragraphs;
    if (paragraphs != null && paragraphs.isNotEmpty) {
      visibleLines(paragraphs.first.index, paragraphs.last.index);
    }
  }

  /// Called by the line-number gutter during layout, before highlight paint.
  void visibleLines(int first, int last) {
    if (_range == (first, last)) return;
    _range = (first, last);
    _highlights.invalidate();
  }

  @override
  List<CodeLineSelection>? get allMatchSelections =>
      value?.result == null ? null : _highlights;

  // A short repeated token may still have thousands of hits on one line.
  // Keep the active one painted and the entire result set navigable.
  static const _paintBudget = 512;

  List<CodeLineSelection> _visible() {
    final result = value?.result;
    if (result == null || _disposed) return const [];
    final matches = result.matches as CodeFindIndex;
    final range = _range;
    if (range != null && range.$2 < _lines.length) {
      if (_folded) return _foldedHighlights(matches, range.$1, range.$2);
      final (from, to) = matches.window(range.$1, range.$2);
      // re_editor ignores an initially empty list. Retain the active hit
      // offscreen so scrolling to a sparse match still updates the painter.
      if (to - from > _paintBudget || from == to) {
        return [?currentMatchSelection];
      }
      return matches.getRange(from, to).toList(growable: false);
    }
    if (matches.length > _paintBudget) return [?currentMatchSelection];
    return [for (final match in matches) ?convertMatchToSelection(match)];
  }

  // Count only visible rows, skipping entire folded subtrees. A multiline
  // hit can intersect several rows but must be projected only once.
  List<CodeLineSelection> _foldedHighlights(
    CodeFindIndex matches,
    int first,
    int last,
  ) {
    final hits = <CodeLineSelection>[];
    var next = 0;
    for (var index = first; index <= last; index++) {
      final row = _editor.index2lineIndex(index);
      final (from, to) = matches.window(row, row);
      if (next < from) next = from;
      while (next < to) {
        final match = matches[next++];
        final hit = match.isSameLine
            ? match.copyWith(baseIndex: index, extentIndex: index)
            : convertMatchToSelection(match);
        if (hit != null) hits.add(hit);
        if (hits.length > _paintBudget) return [?currentMatchSelection];
      }
    }
    return hits.isEmpty ? [?currentMatchSelection] : hits;
  }
}

// re_editor retains the highlight list between builds. Re-evaluate its
// viewport on scroll without rebuilding the editor or reselecting a match.
class _Highlights extends ListBase<CodeLineSelection> {
  new(this._build);
  final List<CodeLineSelection> Function() _build;
  List<CodeLineSelection>? _cache;
  List<CodeLineSelection> get _list => _cache ??= _build();
  void invalidate() => _cache = null;
  @override
  int get length => _list.length;
  @override
  Iterator<CodeLineSelection> get iterator => _list.iterator;
  @override
  CodeLineSelection operator [](int index) => _list[index];
  @override
  set length(int value) => throw UnsupportedError('Immutable highlights');
  @override
  void operator []=(int index, CodeLineSelection value) =>
      throw UnsupportedError('Immutable highlights');
}
