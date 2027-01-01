// Find panel for the JSON body/response code editors: a debounced
// (kFindDebounce) search box over re_editor's CodeFindController, decoupled
// from the finder's own controller so typing stays responsive on large docs.
//
// Gotchas: _query is separate from controller.findInputController — only
// _flush() (after the debounce fires or Enter is pressed) pushes text into
// the finder, which is what actually triggers a scan. Enter/Shift+Enter
// navigate matches via a raw KeyEvent handler, not TextField.onSubmitted
// (which fires once then unfocuses on desktop, dropping the second Enter).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/find_bar.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_find_controller.dart';
import 'package:re_editor/re_editor.dart';

/// How long the find box waits after the last keystroke before actually running
/// a search. The default re_editor finder is O(matches × lines), and even the
/// indexed finder scans the text once per query. A prefix like
/// `r` can match tens of thousands of times in a large
/// response, and without this gate every keystroke (`r`, `ra`, `rai`, …) kicks
/// off one of those expensive scans — and they queue on the finder's single
/// isolate. Debouncing means only the query the user actually paused on runs,
/// which is what makes the search feel instant (the final `raio` is a handful
/// of matches). 180 ms is below the threshold of "feels laggy" while still
/// collapsing a burst of typing into one search.
const Duration kFindDebounce = Duration(milliseconds: 180);

/// Enter and Shift+Enter navigate search results. Modified Enter must still
/// reach the workspace send shortcut, including on the numeric keypad.
int? findMatchStep(KeyEvent event) {
  final key = event.logicalKey;
  if (event is! KeyDownEvent ||
      (key != LogicalKeyboardKey.enter &&
          key != LogicalKeyboardKey.numpadEnter)) {
    return null;
  }
  final keyboard = HardwareKeyboard.instance;
  if (keyboard.isMetaPressed ||
      keyboard.isControlPressed ||
      keyboard.isAltPressed) {
    return null;
  }
  return keyboard.isShiftPressed ? -1 : 1;
}

/// Height of the open find panel. re_editor overlays the panel on the
/// editor's top edge (padding the content down by this amount), so any
/// control floated over that corner (e.g. the body editor's Beautify button)
/// must offset itself by this height while find mode is active.
const double kFindPanelHeight = AppLayout.findRowMinHeight;

class CodeFindPanel extends StatefulWidget implements PreferredSizeWidget {
  const new({
    required this.controller,
    required this.readOnly,
    this.metrics,
    super.key,
  });
  final FindBarMetrics? metrics;
  final CodeFindController controller;
  final bool readOnly;

  @override
  State<CodeFindPanel> createState() => _CodeFindPanelState();

  @override
  Size get preferredSize => controller.value == null
      ? Size.zero
      : Size.fromHeight(metrics?.height ?? kFindPanelHeight);
}

class _CodeFindPanelState extends State<CodeFindPanel> {
  // The visible text field is decoupled from the finder's own
  // `findInputController` so typing stays snappy while the actual search is
  // debounced. `_query` drives the field; we copy it into the finder (which is
  // what triggers a search) only after [kFindDebounce] of quiet.
  late final TextEditingController _query;
  Timer? _debounce;

  // The last value we synced *to* the finder. Lets both listeners tell our own
  // echo apart from an external change (e.g. the finder auto-filling the
  // selected text when find mode opens) and avoid a feedback loop.
  String _lastSynced = '';

  @override
  void initState() {
    super.initState();
    _lastSynced = widget.controller.findInputController.text;
    final finder = widget.controller;
    _query = finder is IndexedCodeFindController
        ? finder.draft
        : (TextEditingController(text: _lastSynced)
            ..selection = TextSelection(
              baseOffset: 0,
              extentOffset: _lastSynced.length,
            ));
    _query.addListener(_onQueryChanged);
    widget.controller.addListener(_update);
    widget.controller.findInputController.addListener(_onFinderTextChanged);
    // A trip through Tree can unmount this panel mid-debounce. The draft
    // belongs to the editor and survives. Resume its search without focus.
    if (finder.value != null && _query.text != _lastSynced) {
      _debounce = Timer(kFindDebounce, _flush);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.controller.findInputController.removeListener(_onFinderTextChanged);
    widget.controller.removeListener(_update);
    _query.removeListener(_onQueryChanged);
    if (widget.controller is! IndexedCodeFindController) _query.dispose();
    super.dispose();
  }

  void _update() {
    if (mounted) setState(() {});
  }

  /// The user typed in the visible field → (re)arm the debounce. We do NOT
  /// touch the finder yet; that is what keeps intermediate, high-match prefixes
  /// from running.
  void _onQueryChanged() {
    if (_query.text == _lastSynced) {
      // Typing back to the committed query needs no new scan or spinner.
      if (_debounce != null) {
        _debounce!.cancel();
        setState(() => _debounce = null);
      }
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(kFindDebounce, _flush);
    setState(() {}); // reflect the "searching" (pending) state immediately
  }

  /// Debounce fired (or Enter pressed): push the current query into the finder,
  /// which runs the actual search.
  void _flush() {
    _debounce?.cancel();
    _debounce = null;
    if (_query.text == _lastSynced) {
      if (mounted) setState(() {});
      return;
    }
    _lastSynced = _query.text;
    widget.controller.findInputController.text = _query.text;
    if (mounted) setState(() {});
  }

  /// The finder's own controller changed from the outside (e.g. find mode
  /// auto-filled the selected text). Mirror it into the visible field without
  /// re-arming the debounce. The mirrored text is fully SELECTED — matching
  /// findMode's own select-all of the finder controller — so a reflexive
  /// Cmd/Ctrl+V of the same selection replaces it instead of appending a
  /// duplicate.
  void _onFinderTextChanged() {
    final finderText = widget.controller.findInputController.text;
    if (finderText == _lastSynced) return; // echo of our own [_flush] write
    _lastSynced = finderText;
    // Reattaching a shared draft during response replacement can publish the
    // pending query before this panel unmounts. Keep the user's selection.
    if (widget.controller is IndexedCodeFindController &&
        _query.text == finderText) {
      return;
    }
    _query.value = TextEditingValue(
      text: finderText,
      selection: TextSelection(baseOffset: 0, extentOffset: finderText.length),
    );
  }

  /// Enter → next match, Shift+Enter → previous match — handled on the raw key
  /// event rather than via `TextField.onSubmitted`, which (on desktop) fires
  /// once and then unfocuses the field, so the second Enter was silently
  /// dropped. Intercepting here keeps focus, so the keys repeat.
  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    // re_editor mounts Find next to its shortcuts, outside their scope.
    // Return focus to the opener before the field leaves the focus tree.
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (!_query.value.composing.isCollapsed) {
        return KeyEventResult.skipRemainingHandlers;
      }
      if (event is KeyDownEvent) {
        widget.controller.findInputFocusNode.unfocus(
          disposition: UnfocusDisposition.previouslyFocusedChild,
        );
        widget.controller.close();
      }
      return KeyEventResult.handled;
    }
    final step = findMatchStep(event);
    if (step == null) return KeyEventResult.ignored;
    _navigate(step);
    return KeyEventResult.handled;
  }

  // Both buttons and Enter submit any pending text before stepping. Never
  // move the editor selection to a result belonging to the previous query.
  void _navigate(int step) {
    if (_debounce?.isActive ?? false) {
      _flush();
      return;
    }
    if (widget.controller.value?.searching ?? false) return;
    if (step < 0) {
      widget.controller.previousMatch();
    } else {
      widget.controller.nextMatch();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.controller.value == null) {
      return const SizedBox.shrink();
    }

    final result = widget.controller.value?.result;
    final busy =
        (_debounce?.isActive ?? false) ||
        (widget.controller.value?.searching ?? false);
    final node = widget.controller.findInputFocusNode;

    return FindBar(
      metrics:
          widget.metrics ??
          context.appLayout.findBarMetrics(
            BoxConstraints.tightFor(
              width: MediaQuery.sizeOf(context).width,
              height: kFindPanelHeight,
            ),
            MediaQuery.textScalerOf(context),
          ),
      query: _query,
      focus: node,
      // The indexed finder requests focus on explicit open. Remounting
      // after an incoming result keeps the user's current input focused.
      autofocus:
          widget.controller is! IndexedCodeFindController || node.hasFocus,
      onKey: _handleKeyEvent,
      busy: busy,
      current: result?.index ?? 0,
      total: result?.matches.length ?? 0,
      previous: () => _navigate(-1),
      next: () => _navigate(1),
      close: widget.controller.close,
    );
  }
}
