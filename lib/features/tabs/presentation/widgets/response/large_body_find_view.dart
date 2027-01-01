// Windowed find for large plain-text response bodies (C1 "find everywhere"):
// match offsets are scanned OFF the UI isolate (compute over the verbatim
// large-body cache) and only a kPlainTextFindWindowChars slice around the
// current match is rendered with highlight spans, so highlight cost is
// independent of body size — no extra size cap needed. While the query is
// empty or has no matches the caller-supplied [fallback] (the normal
// preview/SHOW FULL SelectableText) renders instead. Enter/Shift+Enter step
// matches via a raw KeyEvent handler (TextField.onSubmitted unfocuses on
// desktop after the first Enter — same gotcha as code_find_panel.dart).
// Highlight colors come from AppPalette.findMatchHighlight/-ActiveHighlight.
import 'dart:async';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/rendering.dart' show RenderEditable;
import 'package:flutter/services.dart';
import 'package:getman/core/processing/engine.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/plain_text_find.dart';
import 'package:getman/features/tabs/presentation/widgets/code_find_index.dart';
import 'package:getman/features/tabs/presentation/widgets/code_find_panel.dart'
    show findMatchStep, kFindDebounce;
import 'package:getman/features/tabs/presentation/widgets/find_bar.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_find_controller.dart';

/// Find bar + windowed snippet view over a large plain-text [body].
///
/// The scan runs via `compute` ([findMatchOffsets]); the snippet is a
/// [kPlainTextFindWindowChars] window centered on the current match
/// ([buildPlainTextFindWindow] / [buildPlainTextFindSpans]).
class LargeBodyFindView extends StatefulWidget {
  const new({
    required this.body,
    required this.fallback,
    required this.onClose,
    this.initialQuery = '',
    this.finder,
    super.key,
  });

  /// The verbatim large-body cache (the same text Copy uses).
  final String body;

  /// Optional selected text when entering search. Read only on first mount.
  final String initialQuery;

  /// Optional shared input for transitions to or from a code editor.
  final IndexedCodeFindController? finder;

  /// Shown below the bar while the query is empty or matchless — the caller
  /// passes its normal plain-text view so behavior is unchanged until a
  /// match exists.
  final Widget fallback;

  /// Called when the user closes the find bar; the caller restores the
  /// normal (bar-less) view.
  final VoidCallback onClose;

  @override
  State<LargeBodyFindView> createState() => _LargeBodyFindViewState();
}

class _LargeBodyFindViewState extends State<LargeBodyFindView> {
  late final TextEditingController _query;
  Timer? _debounce;
  final _scroll = ScrollController(keepScrollOffset: false);
  final GlobalKey _window = GlobalKey();
  bool _needsReveal = false;

  // Scan results. _matchLength is captured when the scan lands (the query
  // may have changed since); _scanGen discards stale isolate results.
  List<int> _offsets = const [];
  int _current = 0;
  double? _resumeTop;
  int _matchLength = 0;
  int _scanGen = 0;
  bool _scanning = false;
  bool _restartOnReopen = false;

  @override
  void initState() {
    super.initState();
    _query =
        widget.finder?.draft ??
        TextEditingController(text: widget.initialQuery);
    _query.addListener(_onQueryChanged);
    if (widget.body.isNotEmpty) {
      final reading = widget.finder?.takeReading(_query.text);
      _current = reading?.index ?? 0;
      _resumeTop = reading?.windowTop;
    }
    if (_query.text.isNotEmpty) {
      // A prefilled query is ready. Debounce only new keystrokes.
      _lastScheduledText = _query.text;
      unawaited(_scan());
    }
  }

  @override
  void deactivate() {
    if (widget.body.isNotEmpty) {
      final top = _offsets.isNotEmpty && _scroll.hasClients
          ? _scroll.offset
          : _resumeTop;
      widget.finder?.rememberWindow(_current, top);
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.dispose();
    _query.removeListener(_onQueryChanged);
    if (widget.finder == null) _query.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LargeBodyFindView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Usually close removes this widget. A close and reopen before the
    // next frame can keep it alive with the same draft and no active scan.
    if (oldWidget.body != widget.body || _restartOnReopen) {
      _restartOnReopen = false;
      // New response body: the old offsets point into a body that no
      // longer exists. Clear them synchronously — mirroring _scan's
      // empty-query branch — BEFORE kicking off the rescan, so this
      // frame's build() falls back to [widget.fallback] instead of
      // momentarily slicing a highlight window at stale match positions
      // out of the new text (bounds-clamped, so no crash — just wrong
      // highlighted content until the fresh offsets land).
      _debounce?.cancel();
      // Keep only the user's ordinal. No offset survives a body replacement.
      _resumeTop = null;
      _offsets = const [];
      _matchLength = 0;
      unawaited(_scan());
    }
  }

  /// Last text a scan was scheduled for — a TextEditingController also
  /// notifies on SELECTION-only changes (clicking into the field, arrow-key
  /// caret moves); rescanning identical text reset the current match to 1/N
  /// mid-stepping. Same guard as CodeFindPanel._onQueryChanged.
  String? _lastScheduledText;

  void _onQueryChanged() {
    if (_query.text == _lastScheduledText) return;
    _lastScheduledText = _query.text;
    _restartOnReopen = false;
    _resumeTop = null;
    _debounce?.cancel();
    // A previous isolate can finish inside this debounce interval.
    _scanGen++;
    setState(() {
      _offsets = const [];
      _current = 0;
      _matchLength = 0;
      _scanning = _query.text.isNotEmpty;
    });
    if (_scanning) _debounce = Timer(kFindDebounce, () => unawaited(_scan()));
  }

  Future<void> _scan() async {
    final gen = ++_scanGen;
    final q = _query.text;
    if (q.isEmpty || widget.body.isEmpty) {
      setState(() {
        _offsets = const [];
        _current = 0;
        _matchLength = 0;
        _scanning = false;
      });
      return;
    }
    setState(() => _scanning = true);
    // Off the UI isolate: the body here is >512 KiB by definition.
    final body = widget.body;
    bool current() => mounted && gen == _scanGen;
    final offsets = await resolveFindOffsets(
      browserIndex(DocumentTask.find, body, q),
      isCurrent: current,
      fallback: () => compute(
        findMatchOffsets,
        PlainTextFindArgs(haystack: body, query: q),
      ),
    );
    if (!current()) return;
    setState(() {
      _offsets = offsets;
      _needsReveal = offsets.isNotEmpty;
      _current = offsets.isEmpty ? 0 : _current.clamp(0, offsets.length - 1);
      _matchLength = q.length;
      _scanning = false;
    });
  }

  void _step(int delta) {
    final n = _offsets.length;
    if (n == 0) return;
    setState(() {
      _resumeTop = null;
      _current = (_current + delta + n) % n;
      _needsReveal = true;
    });
  }

  // Closing can precede the frame that removes this view.
  void _close() {
    _debounce?.cancel();
    _scanGen++;
    _restartOnReopen = _scanning;
    widget.onClose();
  }

  /// Enter → next, Shift+Enter → previous (raw key handler; see header).
  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _close();
      return KeyEventResult.handled;
    }
    final step = findMatchStep(event);
    if (step == null) return KeyEventResult.ignored;
    _step(step);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, pane) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FindBar(
          metrics: context.appLayout.findBarMetrics(
            pane,
            MediaQuery.textScalerOf(context),
          ),
          windowed: true,
          query: _query,
          focus: widget.finder?.findInputFocusNode,
          autofocus: widget.finder?.findInputFocusNode.hasFocus ?? true,
          onKey: _handleKeyEvent,
          busy: _scanning,
          current: _current,
          total: _offsets.length,
          previous: () => _step(-1),
          next: () => _step(1),
          close: _close,
        ),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Keep the virtual list and its reading position between
              // queries. Hidden text cannot receive focus or selections.
              Visibility(
                visible: _offsets.isEmpty,
                maintainState: true,
                child: widget.fallback,
              ),
              if (_offsets.isNotEmpty) _buildWindow(context),
            ],
          ),
        ),
      ],
    ),
  );

  // Centering the text slice does not center the painted match. Wrapped
  // lines and line breaks can put it several screens below the top. Use
  // the actual selection boxes after layout, without moving the user's
  // selection, taking focus or scrolling an enclosing panel.
  void _revealMatch(TextRange match) {
    final generation = _scanGen;
    final index = _current;
    final savedTop = _resumeTop;
    _resumeTop = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          generation != _scanGen ||
          index != _current ||
          !_scroll.hasClients) {
        return;
      }
      if (savedTop != null) {
        final position = _scroll.position;
        if (position.pixels == 0) {
          position.jumpTo(
            savedTop.clamp(position.minScrollExtent, position.maxScrollExtent),
          );
        }
        return;
      }
      final viewport = _window.currentContext?.findRenderObject();
      if (viewport is! RenderBox || !viewport.hasSize) return;
      final editable = _findEditable(viewport);
      if (editable == null || !editable.hasSize) return;
      final boxes = editable.getBoxesForSelection(
        TextSelection(baseOffset: match.start, extentOffset: match.end),
      );
      final first = boxes.isNotEmpty
          ? boxes.first.toRect()
          : editable.getLocalRectForCaret(TextPosition(offset: match.start));
      var area = first;
      for (final box in boxes.skip(1)) {
        area = area.expandToInclude(box.toRect());
      }
      final position = _scroll.position;
      final height = position.viewportDimension;
      if (height <= 0) return;
      if (area.height > height) area = first;
      final top = editable.localToGlobal(area.topLeft, ancestor: viewport).dy;
      if (top >= 0 && top + area.height <= height) return;
      final target = position.pixels + top + (area.height - height) / 2;
      position.jumpTo(
        target.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    });
  }

  // SelectableText owns its EditableText key. Limit the walk to the
  // snippet so the query field and other panels can never be targets.
  static RenderEditable? _findEditable(RenderObject root) {
    if (root is RenderEditable) return root;
    RenderEditable? result;
    root.visitChildren((child) => result ??= _findEditable(child));
    return result;
  }

  Widget _buildWindow(BuildContext context) {
    final palette = context.appPalette;
    final layout = context.appLayout;
    final typography = context.appTypography;
    final theme = Theme.of(context);

    final window = buildPlainTextFindWindow(
      haystack: widget.body,
      offsets: _offsets,
      currentMatch: _current,
      matchLength: _matchLength,
    );
    final baseStyle = TextStyle(
      fontFamily: typography.codeFontFamily,
      fontSize: layout.fontSizeCode,
      color: theme.colorScheme.onSurface,
    );
    final spans = buildPlainTextFindSpans(
      window,
      baseStyle: baseStyle,
      matchColor: palette.findMatchHighlight,
      activeMatchColor: palette.findMatchActiveHighlight,
    );

    const prefix = '…\n';
    if (_needsReveal) {
      _needsReveal = false;
      final offset = window.clippedStart ? prefix.length : 0;
      final hit = window.highlights[window.activeHighlight];
      _revealMatch(TextRange(start: hit.start + offset, end: hit.end + offset));
    }
    return ColoredBox(
      key: _window,
      color: palette.codeBackground,
      child: SingleChildScrollView(
        key: ValueKey('large_find_scroll_${window.windowStart}'),
        controller: _scroll,
        padding: EdgeInsets.all(layout.pagePadding),
        child: SelectableText.rich(
          TextSpan(
            children: [
              if (window.clippedStart) TextSpan(text: prefix, style: baseStyle),
              ...spans,
              if (window.clippedEnd) TextSpan(text: '\n…', style: baseStyle),
            ],
          ),
          key: const ValueKey('large_find_window_text'),
        ),
      ),
    );
  }
}
