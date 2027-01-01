// Request-only editor assistance: learned fields and caret-anchored variable
// suggestions. Option+Space on macOS / Ctrl+Space elsewhere opens completion;
// replacing a full token keeps
// suffixes/paired delimiters intact. Restored bodies seed the learning baseline.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/core/utils/variable_resolution_helper.dart';
import 'package:getman/core/utils/variable_suggestions.dart';
import 'package:getman/features/tabs/domain/logic/body_completion.dart';
import 'package:getman/features/tabs/domain/logic/graphql_completion.dart';
import 'package:getman/features/tabs/domain/logic/json_field_extractor.dart';
import 'package:getman/features/tabs/presentation/bloc/body_field_dictionary_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_find_controller.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/request_editor_positions.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

// Keep only the source and caret in the isolate message. Learned entries,
// environment values and the GraphQL schema stay on the UI isolate.
typedef _CompletionQuery = ({
  String text,
  String separator,
  int line,
  int column,
  bool explicit,
});
typedef _CompletionResult = ({int caret, BodyCompletionTarget? target});

int _skipLines(_CompletionQuery query, int start, int count) {
  var offset = start;
  for (var i = 0; i < count; i++) {
    final end = query.text.indexOf(query.separator, offset);
    if (end < 0) break;
    offset = end + query.separator.length;
  }
  return offset;
}

int _absoluteCaret(_CompletionQuery query) =>
    _skipLines(query, 0, query.line) + query.column;

_CompletionResult _scanCompletion(_CompletionQuery query) {
  final caret = _absoluteCaret(query);
  return (
    caret: caret,
    target: detectBodyCompletion(query.text, caret, explicit: query.explicit),
  );
}

class BodyCodeEditor extends StatefulWidget {
  const new({
    required this.controller,
    required this.variableContext,
    this.tabId,
    this.graphqlVariables = false,
    this.dictionary,
    this.graph,
    this.findController,
    this.fieldsEnabled = true,
    super.key,
  });
  final CodeLineEditingController controller;
  final LayeredVariableContext variableContext;
  final String? tabId;
  final bool graphqlVariables;
  final GraphIndex? graph;
  final BodyFieldDictionaryCubit? dictionary;
  final CodeFindController? findController;
  final bool fieldsEnabled;
  @override
  State<BodyCodeEditor> createState() => _BodyCodeEditorState();
}

class _BodyCodeEditorState extends State<BodyCodeEditor> {
  final GlobalKey _stackKey = GlobalKey();
  final GlobalKey _gutterKey = GlobalKey();
  final _scroll = ScrollController();
  late final TabsBloc? _tabs;
  late final CodeScrollController _documentScroll;
  double _top = 0;

  RequestEditorPositions? get _positions {
    final id = widget.tabId;
    final tab = id == null ? null : _tabs?.state.findTab(id);
    if (tab == null) return null;
    final text = widget.graphqlVariables
        ? tab.config.graphqlVariables
        : tab.config.body;
    return text == _text ? RequestEditorPositions.of(tab) : null;
  }

  late final FocusNode _focus;
  late CodeFindController _finder;
  CodeIndicatorValueNotifier? _indicator;
  Timer? _learnTimer;
  late String _text;
  late CodeLines _lines;
  late FutureOr<Map<String, int>> _counts;
  int _revision = 0;
  int _learnedRevision = 0;
  BodyCompletionTarget? _target;
  int _targetCaret = 0;
  _CompletionQuery? _pending;
  bool _scanning = false;
  bool _diagnosticChanged = false;
  List<({String name, String detail})> _suggestions = [];
  int _selected = 0;
  bool _explicit = false;
  bool _refreshScheduled = false;
  bool _showOnRefresh = true;
  Rect? _caret;
  GraphAnalysis? _diagnostic;

  @override
  void initState() {
    super.initState();
    _focus = FocusNode(onKeyEvent: _onKey)..addListener(_onFocus);
    _tabs = context.read<TabsBloc?>();
    _finder =
        widget.findController ?? IndexedCodeFindController(widget.controller);
    _attach();
    final positions = _positions;
    final saved = widget.graphqlVariables
        ? positions?.variables
        : positions?.body;
    if (saved != null) {
      _top = saved.top;
      final controller = widget.controller;
      // An existing controller (e.g. after changing sections) owns its
      // selection and folds. A fresh editor always starts at the origin.
      const origin = CodeLineSelection.collapsed(index: 0, offset: 0);
      if (controller.selection == origin &&
          controller.codeLines.length == controller.lineCount) {
        controller.selection = saved.selection;
      }
    }
    _documentScroll = CodeScrollController(
      verticalScroller: ScrollController(
        initialScrollOffset: _top,
        keepScrollOffset: false,
        onDetach: (p) {
          if (p.hasPixels) _top = math.max(0, p.pixels);
        },
      ),
    );
  }

  void _attach() {
    _text = currentDocumentText(widget.controller);
    _diagnostic = widget.graph?.analyze(_text);
    _lines = widget.controller.codeLines;
    _counts = _fieldCounts(_text);
    _learnedRevision = _revision;
    widget.controller.addListener(_onChanged);
  }

  FutureOr<Map<String, int>> _fieldCounts(String text) {
    if (!widget.fieldsEnabled || text.length > 1024 * 1024) {
      return <String, int>{};
    }
    if (text.length > 64 * 1024) return compute(extractJsonFieldCounts, text);
    return extractJsonFieldCounts(text);
  }

  @override
  void didUpdateWidget(BodyCodeEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.findController != widget.findController) {
      if (oldWidget.findController == null) _finder.dispose();
      _finder =
          widget.findController ?? IndexedCodeFindController(widget.controller);
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChanged);
      _learnTimer?.cancel();
      _revision++;
      _target = null;
      _pending = null;
      _attach();
    } else if (oldWidget.fieldsEnabled != widget.fieldsEnabled) {
      _learnTimer?.cancel();
      _revision++;
      _counts = _fieldCounts(_text);
      _target = null;
      _pending = null;
    }
    if (oldWidget.graph != widget.graph) {
      _diagnostic = widget.graph?.analyze(_text);
      _target = null;
      _pending = null;
    }
    if (oldWidget.variableContext != widget.variableContext) {
      _target = null;
      _scheduleRefresh();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) {
      _pending = null;
      _target = null;
      _explicit = false;
    }
  }

  void _onFocus() {
    if (!_focus.hasFocus) {
      _explicit = false;
      _scheduleRefresh(show: false);
    }
  }

  void _onChanged() {
    if (identical(_lines, widget.controller.codeLines)) {
      _target = null;
      _explicit = false;
      _scheduleRefresh(show: false);
      return;
    }
    _lines = widget.controller.codeLines;
    _pending = null;
    final text = currentDocumentText(widget.controller);
    if (text == _text) return;
    _target = null;
    _text = text;
    final diagnostic = widget.graph?.analyze(text);
    _diagnosticChanged |=
        diagnostic?.unknown != _diagnostic?.unknown ||
        diagnostic?.missing != _diagnostic?.missing;
    _diagnostic = diagnostic;
    _revision++;
    _learnTimer?.cancel();
    _learnTimer = Timer(const Duration(milliseconds: 200), _learn);
    _scheduleRefresh();
  }

  Future<void> _learn({bool closing = false}) async {
    final dictionary = widget.dictionary;
    if (!widget.fieldsEnabled || dictionary == null) return;
    final revision = _revision;
    // Seed and edit scans may finish out of order. Keep the original baseline
    // even when the user types before the first scan has completed.
    final baseline = _counts;
    final scan = _fieldCounts(_text);
    final counts = baseline is Map<String, int> ? baseline : await baseline;
    final next = scan is Map<String, int> ? scan : await scan;
    if ((!mounted && !closing) ||
        revision != _revision ||
        dictionary.isClosed) {
      return;
    }
    final additions = _newOccurrences(counts, next);
    _learnedRevision = revision;
    if (additions.isNotEmpty) await dictionary.recordUsage(additions);
  }

  Map<String, int> _newOccurrences(
    Map<String, int> counts,
    Map<String, int> next,
  ) {
    final additions = <String, int>{
      for (final entry in next.entries)
        if (entry.value > (counts[entry.key] ?? 0))
          entry.key: entry.value - (counts[entry.key] ?? 0),
    };
    // A temporary syntax error can hide later keys from the tolerant scanner.
    // Retain each session's high-water counts so fixing it (or undoing) does
    // not record those same occurrences again.
    for (final entry in next.entries) {
      counts[entry.key] = math.max(counts[entry.key] ?? 0, entry.value);
    }
    return additions;
  }

  void _scheduleRefresh({bool show = true}) {
    _pending = null;
    _showOnRefresh = show;
    if (_refreshScheduled) return;
    _refreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshScheduled = false;
      if (!mounted) return;
      if (_showOnRefresh) {
        _refresh();
      } else {
        _dismiss();
      }
    });
  }

  _CompletionQuery get _query {
    final selection = widget.controller.lineCount == _lines.length
        ? widget.controller.selection
        : widget.controller.unfoldLineSelection;
    return (
      text: _text,
      separator: widget.controller.options.lineBreak.value,
      line: selection.extentIndex,
      column: selection.extentOffset,
      explicit: _explicit,
    );
  }

  bool get _canSuggest =>
      _text.length <= 1024 * 1024 &&
      _focus.hasFocus &&
      TickerMode.valuesOf(context).enabled &&
      !widget.controller.isComposing &&
      widget.controller.selection.isCollapsed;

  void _refresh() {
    if (!_canSuggest) {
      _dismiss();
      return;
    }
    if (widget.fieldsEnabled && _text.length > 64 * 1024) {
      _clearSuggestions();
      _pending = _query;
      if (!_scanning) unawaited(_scanLatest());
      return;
    }
    final caret = _absoluteCaret(_query);
    _suggest(
      caret,
      detectBodyCompletion(
        _text,
        caret,
        explicit: _explicit,
        fieldsEnabled: widget.fieldsEnabled,
      ),
    );
  }

  // A burst of edits needs at most one running scan and the latest snapshot.
  // Caret moves, losing focus, switching tabs and closing invalidate it too.
  Future<void> _scanLatest() async {
    _scanning = true;
    try {
      while (mounted && _pending != null) {
        final query = _pending!;
        final result = kIsWeb
            ? await _scanInFrames(query)
            : await compute(_scanCompletion, query);
        if (!mounted || _pending != query || result == null) continue;
        _pending = null;
        if (_canSuggest) _suggest(result.caret, result.target);
      }
    } finally {
      _scanning = false;
    }
  }

  // On web compute shares the input thread. Let a frame paint before
  // locating the caret, then give the browser another turn between slices.
  // The unit cap also bounds work when the clock has coarse resolution.
  Future<_CompletionResult?> _scanInFrames(_CompletionQuery query) async {
    const units = 4096;
    const sliceBudget = Duration(milliseconds: 3);
    final binding = WidgetsBinding.instance;
    var line = 0;
    var offset = 0;
    BodyCompletionScan? scan;
    while (true) {
      // An automatic suggestion can start from a post-frame callback.
      binding.ensureVisualUpdate();
      await binding.endOfFrame;
      if (!mounted || _pending != query) return null;
      final watch = Stopwatch()..start();
      for (var step = 0; step < 32; step++) {
        if (line < query.line) {
          final count = math.min(units, query.line - line);
          offset = _skipLines(query, offset, count);
          line += count;
        } else {
          final caret = offset + query.column;
          scan ??= BodyCompletionScan(
            query.text,
            caret,
            explicit: query.explicit,
          );
          if (scan.advance(units)) return (caret: caret, target: scan.result);
        }
        if (watch.elapsedMicroseconds >= sliceBudget.inMicroseconds) break;
      }
    }
  }

  void _suggest(int caret, BodyCompletionTarget? candidate) {
    var target = candidate;
    final rows = <({String name, String detail})>[];
    final graph = widget.graph;
    final analysis =
        graph != null && (target == null || target.replaceStart == caret)
        ? graph.analyze(_text, caret: caret, explicit: _explicit)
        : null;
    if (analysis != null && analysis.suggestions.isNotEmpty) {
      target = analysis.target;
      rows.addAll(
        analysis.suggestions.map((f) => (name: f.name, detail: f.type)),
      );
    } else if (target?.kind == BodyCompletionKind.field) {
      final query = target!.query.toLowerCase();
      final entries =
          (widget.dictionary?.state.entries ?? [])
              .where((e) => e.name.toLowerCase().contains(query))
              .toList()
            ..sort((a, b) {
              final prefix = (a.name.toLowerCase().startsWith(query) ? 0 : 1)
                  .compareTo(b.name.toLowerCase().startsWith(query) ? 0 : 1);
              if (prefix != 0) return prefix;
              final frequency = b.usageCount.compareTo(a.usageCount);
              return frequency != 0 ? frequency : a.name.compareTo(b.name);
            });
      rows.addAll(
        entries
            .take(50)
            .map(
              (e) => (name: e.name, detail: context.l10n.uses(e.usageCount)),
            ),
      );
    } else if (target != null) {
      for (final suggestion in buildVariableSuggestions(
        query: target.query,
        userVariableNames: widget.variableContext.allVariables.keys,
        classify: widget.variableContext.classify,
      ).take(50)) {
        final c = suggestion.classification;
        final preview = c.kind == VariableValueKind.secret
            ? '••••'
            : c.value ?? '';
        rows.add((
          name: suggestion.name,
          detail:
              '${c.environmentName ?? context.l10n.dynamicValue} · $preview',
        ));
      }
    }
    if (rows.isEmpty) {
      _clearSuggestions();
      return;
    }
    setState(() {
      _diagnosticChanged = false;
      _target = target;
      _targetCaret = caret;
      _suggestions = rows;
      _selected = 0;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _updateCaret();
  }

  void _dismiss() {
    // A refresh queued before Escape must not restart the dismissed scan.
    _showOnRefresh = false;
    _pending = null;
    _explicit = false;
    _clearSuggestions();
  }

  void _clearSuggestions() {
    if (_suggestions.isEmpty && !_diagnosticChanged) return;
    setState(() {
      _diagnosticChanged = false;
      _target = null;
      _suggestions = [];
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final completionModifier = useMetaShortcuts
        ? keyboard.isAltPressed && !keyboard.isControlPressed
        : keyboard.isControlPressed && !keyboard.isAltPressed;
    if (event.logicalKey == LogicalKeyboardKey.space &&
        completionModifier &&
        !keyboard.isMetaPressed &&
        !keyboard.isShiftPressed) {
      _showOnRefresh = true;
      _explicit = true;
      _refresh();
      return KeyEventResult.handled;
    }
    if (_pending != null && event.logicalKey == LogicalKeyboardKey.escape) {
      _dismiss();
      return KeyEventResult.handled;
    }
    if (_target == null ||
        keyboard.isMetaPressed ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _dismiss();
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      setState(
        () => _selected =
            (_selected + (key == LogicalKeyboardKey.arrowDown ? 1 : -1)) %
            _suggestions.length,
      );
      if (_scroll.hasClients) {
        final row = context.appLayout.treeRowExtent;
        final top = _selected * row;
        final bottom = top + row;
        final position = _scroll.position;
        if (top < position.pixels) {
          _scroll.jumpTo(top);
        } else if (bottom > position.pixels + position.viewportDimension) {
          _scroll.jumpTo(
            (bottom - position.viewportDimension).clamp(
              0,
              position.maxScrollExtent,
            ),
          );
        }
      }
    } else if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab) {
      _accept(_selected);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _accept(int index) {
    final target = _target;
    if (target == null) return;
    final insertion = target.insertion(_suggestions[index].name);
    final start = _positionAt(target.replaceStart);
    final end = _positionAt(target.replaceEnd);
    _dismiss();
    widget.controller.replaceSelection(
      insertion,
      CodeLineSelection(
        baseIndex: start.index,
        baseOffset: start.offset,
        extentIndex: end.index,
        extentOffset: end.offset,
      ),
    );
    _focus.requestFocus();
    _scheduleRefresh(show: false);
  }

  CodeLinePosition _positionAt(int offset) {
    // Completion usually replaces a token on the caret line. Avoid splitting
    // the entire prefix twice, even for a key on the last line of a large body.
    final selection = widget.controller.selection;
    final column = offset - _targetCaret + selection.extentOffset;
    if (column >= 0 && column <= _lines[selection.extentIndex].length) {
      return CodeLinePosition(index: selection.extentIndex, offset: column);
    }
    final separator = widget.controller.options.lineBreak.value;
    final before = _text.substring(0, offset).split(separator);
    var position = widget.controller.lineIndex2Index(before.length - 1);
    while (position.chunkIndex != -1) {
      widget.controller.expandChunk(position.index);
      position = widget.controller.lineIndex2Index(before.length - 1);
    }
    return CodeLinePosition(index: position.index, offset: before.last.length);
  }

  Widget _indicatorBuilder(
    BuildContext context,
    CodeLineEditingController controller,
    CodeChunkController chunks,
    CodeIndicatorValueNotifier notifier,
  ) {
    if (_indicator != notifier) {
      _indicator?.removeListener(_queueCaret);
      _indicator = notifier..addListener(_queueCaret);
    }
    return Row(
      key: _gutterKey,
      mainAxisSize: MainAxisSize.min,
      children: [
        DefaultCodeLineNumber(controller: controller, notifier: notifier),
        DefaultCodeChunkIndicator(
          width: context.appLayout.foldGutterWidth,
          controller: chunks,
          notifier: notifier,
        ),
      ],
    );
  }

  void _queueCaret() {
    if (_target == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _target != null) _updateCaret();
    });
  }

  void _updateCaret() {
    final stack = _stackKey.currentContext?.findRenderObject();
    final gutter = _gutterKey.currentContext?.findRenderObject();
    if (stack is! RenderBox ||
        gutter is! RenderBox ||
        !stack.hasSize ||
        !gutter.hasSize) {
      return;
    }
    Rect? caret;
    for (final paragraph
        in _indicator?.value?.paragraphs ?? <CodeLineRenderParagraph>[]) {
      if (paragraph.index != widget.controller.selection.extentIndex) continue;
      final offset = paragraph.getOffset(
        TextPosition(offset: widget.controller.selection.extentOffset),
      );
      if (offset != null) {
        final origin = stack.globalToLocal(
          gutter.localToGlobal(Offset(gutter.size.width, 0)),
        );
        final point = origin + paragraph.offset + offset;
        caret = Rect.fromLTWH(
          point.dx,
          point.dy,
          0,
          paragraph.preferredLineHeight,
        );
      }
      break;
    }
    if (_caret != caret) setState(() => _caret = caret);
  }

  @override
  void dispose() {
    final dictionary = widget.dictionary;
    if (_learnedRevision != _revision &&
        dictionary != null &&
        !dictionary.isClosed) {
      unawaited(_learn(closing: true));
    }
    _learnTimer?.cancel();
    widget.controller.removeListener(_onChanged);
    _indicator?.removeListener(_queueCaret);
    if (widget.findController == null) _finder.dispose();
    final positions = _positions;
    if (positions != null) {
      final saved = (
        selection: widget.controller.unfoldLineSelection,
        top: _top,
      );
      if (widget.graphqlVariables) {
        positions.variables = saved;
      } else {
        positions.body = saved;
      }
    }
    _documentScroll.verticalScroller.dispose();
    _documentScroll.horizontalScroller.dispose();
    _documentScroll.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(child: _editor()),
      if (_diagnostic?.unknown != null || _diagnostic?.missing != null)
        Text(
          _diagnostic?.missing != null
              ? '${context.l10n.editorMissingInput} · ${_diagnostic!.missing}'
              : '${context.l10n.editorUnknownField} · ${_diagnostic!.unknown}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: context.appLayout.fontSizeSmall,
            color: Theme.of(context).colorScheme.error,
          ),
        ),
    ],
  );

  Widget _editor() => LayoutBuilder(
    builder: (context, constraints) {
      final layout = context.appLayout;
      final width = math.min(layout.sideMenuWidth, constraints.maxWidth);
      final height = math.min(
        layout.quickListMaxHeight,
        math.min(
          _suggestions.length * layout.treeRowExtent,
          constraints.maxHeight,
        ),
      );
      final caret =
          _caret ??
          Rect.fromLTWH(layout.foldGutterWidth, 0, 0, layout.fontSizeCode);
      final top =
          (caret.bottom + height <= constraints.maxHeight
                  ? caret.bottom
                  : caret.top - height)
              .clamp(0.0, math.max(0, constraints.maxHeight - height));
      return Stack(
        key: _stackKey,
        children: [
          Positioned.fill(
            child: JsonCodeEditor(
              scrollController: _documentScroll,
              controller: widget.controller,
              findController: _finder,
              focusNode: _focus,
              indicatorBuilder: _indicatorBuilder,
            ),
          ),
          if (_target != null)
            Positioned(
              top: top.toDouble(),
              left: caret.left.clamp(
                0.0,
                math.max(0, constraints.maxWidth - width),
              ),
              width: width,
              height: height,
              child: Material(
                color: Theme.of(context).colorScheme.surface,
                child: DecoratedBox(
                  decoration: context.appDecoration.panelBox(context),
                  child: ListView.builder(
                    controller: _scroll,
                    padding: EdgeInsets.zero,
                    itemExtent: layout.treeRowExtent,
                    itemCount: _suggestions.length,
                    itemBuilder: (context, index) => InkWell(
                      canRequestFocus: false,
                      onTap: () => _accept(index),
                      child: Container(
                        color: index == _selected
                            ? Theme.of(context).colorScheme.primaryContainer
                            : null,
                        padding: EdgeInsets.symmetric(
                          horizontal: layout.inputPadding,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _suggestions[index].name,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: layout.fontSizeNormal,
                                  fontWeight: context.appTypography.titleWeight,
                                ),
                              ),
                            ),
                            SizedBox(width: layout.tabSpacing),
                            Flexible(
                              child: Text(
                                _suggestions[index].detail,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: layout.fontSizeSmall,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}
