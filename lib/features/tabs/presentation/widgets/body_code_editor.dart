// Request-only editor assistance: learned fields and caret-anchored variable
// suggestions. Option+Space on macOS / Ctrl+Space elsewhere opens completion;
// replacing a full token keeps
// suffixes/paired delimiters intact. Restored bodies seed the learning baseline.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart'
    show MatrixUtils, RenderAbstractViewport;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/suggestion_menu.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/core/utils/variable_resolution_helper.dart';
import 'package:getman/core/utils/variable_suggestions.dart';
import 'package:getman/features/tabs/domain/logic/body_completion.dart';
import 'package:getman/features/tabs/domain/logic/graphql_completion.dart';
import 'package:getman/features/tabs/presentation/bloc/body_field_dictionary_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/body_field_learning.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_find_controller.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/request_editor_positions.dart';
import 'package:getman/features/tabs/presentation/widgets/request_input_scroll.dart';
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
  final GlobalKey _editorKey = GlobalKey();
  final GlobalKey _gutterKey = GlobalKey();
  final _portal = OverlayPortalController();
  GlobalKey? _choicesKey;
  late final _scroll = SuggestionScrollController(
    itemCount: () => _suggestions.length,
    selected: () => _selected,
  );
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
  Rect? _documentCaret;
  BodyFieldLearning? _learning;
  late String _text;
  late CodeLines _lines;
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
      verticalScroller: RequestInputScrollController(
        caret: () => _focus.hasPrimaryFocus ? _localCaret() : null,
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
    _resetLearning();
    widget.controller.addListener(_onChanged);
  }

  void _resetLearning() {
    _learning?.cancel();
    final dictionary = widget.dictionary;
    _learning =
        widget.fieldsEnabled && dictionary != null && !dictionary.isClosed
        ? BodyFieldLearning(dictionary, _text)
        : null;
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
      _retireMenu();
      _attach();
    } else if (oldWidget.fieldsEnabled != widget.fieldsEnabled ||
        oldWidget.dictionary != widget.dictionary) {
      _resetLearning();
      _retireMenu();
    }
    if (oldWidget.graph != widget.graph) {
      _diagnostic = widget.graph?.analyze(_text);
      _retireMenu();
    }
    if (oldWidget.variableContext != widget.variableContext &&
        (_target != null || _pending != null)) {
      _target = null;
      _scheduleRefresh();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) _retireMenu();
  }

  void _onFocus() {
    if (!_focus.hasFocus) _retireMenu();
  }

  // Invalidate synchronously, even during build. Retire the portal
  // outside the build phase unless another real edit has arrived.
  void _retireMenu() {
    _target = null;
    _pending = null;
    _explicit = false;
    if (_refreshScheduled || _portal.isShowing || _diagnosticChanged) {
      _scheduleRefresh(show: false);
    }
  }

  void _onChanged() {
    final lines = widget.controller.codeLines;
    final text = identical(_lines, lines)
        ? _text
        : currentDocumentText(widget.controller);
    _lines = lines;
    // Restoring the same text can still move the caret, including before a
    // key press or a held pointer is delivered to the outgoing menu.
    if (text == _text) {
      _retireMenu();
      return;
    }
    _target = null;
    _text = text;
    final diagnostic = widget.graph?.analyze(text);
    _diagnosticChanged |=
        diagnostic?.unknown != _diagnostic?.unknown ||
        diagnostic?.missing != _diagnostic?.missing;
    _diagnostic = diagnostic;
    _learning?.edit(text);
    _scheduleRefresh();
  }

  void _scheduleRefresh({bool show = true}) {
    _pending = null;
    _showOnRefresh = show;
    if (_refreshScheduled) return;
    _refreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_refreshScheduled) return;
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
      _choicesKey = GlobalKey();
      _selected = 0;
    });
    _documentCaret = null;
    _captureCaret();
    _portal.show();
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
    if (_portal.isShowing) _portal.hide();
    setState(() {
      _diagnosticChanged = false;
      _target = null;
      _choicesKey = null;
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
      _refreshScheduled = false;
      if (_canSuggest && _localCaret() == null) {
        widget.controller.makeCursorVisible();
      }
      _explicit = true;
      _refresh();
      return KeyEventResult.handled;
    }
    if ((_pending != null ||
            (_refreshScheduled && _showOnRefresh && _canSuggest)) &&
        event.logicalKey == LogicalKeyboardKey.escape) {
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
    } else if (_choicesKey?.currentContext != null && !_scroll.ready) {
      // Geometry has settled but the menu cannot fit or its caret has
      // left the viewport. A physical key belongs to the document now.
      _dismiss();
      return KeyEventResult.ignored;
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      setState(
        () => _selected =
            (_selected + (key == LogicalKeyboardKey.arrowDown ? 1 : -1)) %
            _suggestions.length,
      );
      _scroll.revealSelected();
    } else if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab) {
      if (event is! KeyRepeatEvent &&
          _choicesKey?.currentContext != null &&
          _scroll.ensureVisibleForAcceptance()) {
        _accept(_selected);
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _accept(int index) {
    final target = _target;
    if (target == null || !_canSuggest || _menuCaret() == null) return;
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
      _indicator?.removeListener(_captureCaret);
      _indicator = notifier..addListener(_captureCaret);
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

  // A scroll can position the overlay before re_editor reports the new
  // visible paragraphs. Cache just the caret in document coordinates.
  void _captureCaret() {
    final vertical = _documentScroll.verticalScroller;
    if (_target == null || !vertical.hasClients) return;
    final local = _localCaret(forMenu: _documentCaret == null);
    if (local == null) return;
    final next = local.shift(Offset(0, vertical.offset));
    if (_documentCaret == next) return;
    _documentCaret = next;
    // A just-unfolded line can acquire its real text metrics only after
    // the overlay's first layout. Re-anchor once those metrics arrive.
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _target != null && _documentCaret == next) {
          setState(() {});
        }
      });
    }
  }

  Rect? _localCaret({bool forMenu = false}) {
    final selection = widget.controller.selection;
    for (final paragraph
        in _indicator?.value?.paragraphs ?? <CodeLineRenderParagraph>[]) {
      if (paragraph.index != selection.extentIndex) continue;
      if (selection.extentOffset > paragraph.length) {
        // A visible line can still be the previous folded paragraph or
        // have an ellipsis instead of the tail of a long line.
        if (forMenu) {
          return Rect.fromLTWH(
            0,
            paragraph.chunkLongText ? 0 : paragraph.top,
            0,
            paragraph.preferredLineHeight,
          );
        }
        return null;
      }
      final offset = paragraph.getOffset(
        TextPosition(offset: selection.extentOffset),
      );
      if (offset == null) return null;
      final point = paragraph.offset + offset;
      return Rect.fromLTWH(
        point.dx,
        point.dy,
        0,
        paragraph.preferredLineHeight,
      );
    }
    return null;
  }

  @override
  void dispose() {
    _learning?.flush();
    widget.controller.removeListener(_onChanged);
    _indicator?.removeListener(_captureCaret);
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

  Widget _editor() => ListenableBuilder(
    listenable: Listenable.merge([
      if (_target != null) _documentScroll.verticalScroller,
    ]),
    builder: (context, child) => OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      // Distinguish an unpainted new query from one with no room. Also
      // cancel any held gesture when the proposal under it changes.
      overlayChildBuilder: (context, info) => SuggestionMenuViewport(
        key: _choicesKey,
        builder: (context) => _buildMenu(context, info),
      ),
      child: child,
    ),
    child: JsonCodeEditor(
      key: _editorKey,
      tabId: widget.tabId,
      scrollController: _documentScroll,
      controller: widget.controller,
      findController: _finder,
      focusNode: _focus,
      indicatorBuilder: _indicatorBuilder,
    ),
  );

  // Read the current paragraphs after editor layout. A GraphQL editor can
  // itself be scrolled out of a second, stacked viewport.
  ({Rect caret, Rect pane})? _menuCaret() {
    final editor = _editorKey.currentContext?.findRenderObject();
    final gutter = _gutterKey.currentContext?.findRenderObject();
    final vertical = _documentScroll.verticalScroller;
    if (!vertical.hasClients) return null;
    final local = _documentCaret?.shift(Offset(0, -vertical.offset));
    if (editor is! RenderBox ||
        gutter is! RenderBox ||
        !editor.hasSize ||
        !gutter.hasSize ||
        local == null) {
      return null;
    }
    final origin = gutter.localToGlobal(
      Offset(gutter.size.width, 0),
      ancestor: editor,
    );
    final caret = local.shift(origin);
    var pane = editor.paintBounds;
    final viewport = RenderAbstractViewport.maybeOf(editor);
    if (viewport != null) {
      pane = pane.intersect(
        MatrixUtils.transformRect(
          viewport.getTransformTo(editor),
          viewport.paintBounds,
        ),
      );
    }
    return pane.contains(caret.center) ? (caret: caret, pane: pane) : null;
  }

  Widget _buildMenu(BuildContext context, OverlayChildLayoutInfo info) {
    if (_target == null || !_canSuggest) return const SizedBox.shrink();
    final local = _menuCaret();
    if (local == null || info.childPaintTransform.determinant() == 0) {
      return const SizedBox.shrink();
    }
    final caret = MatrixUtils.transformRect(
      info.childPaintTransform,
      local.caret,
    );
    final layout = context.appLayout;
    final bounds = MediaQuery.paddingOf(context).deflateRect(
      MediaQuery.viewInsetsOf(context)
          .deflateRect(Offset.zero & info.overlaySize),
    );
    if (!bounds.contains(caret.center)) return const SizedBox.shrink();
    final pane = MatrixUtils.transformRect(
      info.childPaintTransform,
      local.pane,
    ).intersect(bounds);
    // Stay in this pane whenever one readable option fits. A thin split
    // may have less space than a line of text on both sides of the caret.
    final gap = layout.panelMenuGap;
    final line = MediaQuery.textScalerOf(context).scale(layout.fontSizeNormal);
    final option = math.max(
      layout.treeRowExtent,
      line * 2 + layout.inputPaddingVertical * 2,
    );
    var below = pane.bottom - caret.bottom - gap;
    var above = caret.top - pane.top - gap;
    if (math.max(above, below) < option) {
      below = bounds.bottom - caret.bottom - gap;
      above = caret.top - bounds.top - gap;
    }
    final opensUp =
        below <
            math.min(layout.quickListMaxHeight, _suggestions.length * option) &&
        above > below;
    final height = math.min(layout.quickListMaxHeight, opensUp ? above : below);
    if (height < option) return const SizedBox.shrink();
    final horizontal = pane.width >= layout.panelMenuWidth ? pane : bounds;
    final width = math.min(layout.sideMenuWidth, horizontal.width);
    return Stack(
      children: [
        Positioned(
          left: math.max(
            horizontal.left,
            math.min(caret.left, horizontal.right - width),
          ),
          width: width,
          top: opensUp ? null : caret.bottom + gap,
          bottom: opensUp ? info.overlaySize.height - caret.top + gap : null,
          child: CodeEditorTapRegion(
            child: Material(
              color: Theme.of(context).colorScheme.surface,
              child: Container(
                decoration: context.appDecoration.panelBox(context),
                clipBehavior: Clip.antiAlias,
                constraints: BoxConstraints(maxHeight: height),
                child: _buildChoices(context),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildChoices(BuildContext context) {
    final layout = context.appLayout;
    final rows = _suggestions;
    final style = TextStyle(
      fontSize: layout.fontSizeNormal,
      fontWeight: context.appTypography.titleWeight,
    );
    return ListView.builder(
      controller: _scroll,
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      prototypeItem: ConstrainedBox(
        constraints: BoxConstraints(minHeight: layout.treeRowExtent),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: layout.inputPaddingVertical),
          child: Text(' ', style: style),
        ),
      ),
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        final selected = index == _selected;
        return Semantics(
          selected: selected,
          child: InkWell(
            canRequestFocus: false,
            onTap: () {
              if (identical(rows, _suggestions)) _accept(index);
            },
            child: Container(
              color: selected
                  ? Theme.of(context).colorScheme.primaryContainer
                  : null,
              padding: EdgeInsets.symmetric(horizontal: layout.inputPadding),
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: Text(
                      row.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
                  ),
                  SizedBox(width: layout.tabSpacing),
                  Flexible(
                    child: Text(
                      row.detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: layout.fontSizeSmall),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
