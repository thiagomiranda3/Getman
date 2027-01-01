// `{{variable}}` autocomplete overlay wrapping a TextField: typing `{{` (or
// Option+Space on macOS / Ctrl+Space elsewhere) opens a suggestion menu from
// suggestionsFor; accepting inserts the closing `}}` and reports the new
// text via onAccepted, since a programmatic controller write never fires
// TextField.onChanged the way a real keystroke does. Optional
// urlSuggestionsFor (B4) adds a URL mode: whenever the caret is NOT inside
// a {{ token, whole-URL rows are offered and accepting one replaces the
// ENTIRE field text (variable mode always wins inside a {{ token).
import 'dart:math' as math;

import 'package:flutter/rendering.dart'
    show MatrixUtils, RenderAbstractViewport;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/suggestion_menu.dart';
import 'package:getman/core/utils/variable_autocomplete_query.dart';
import 'package:getman/core/utils/variable_resolution_helper.dart';
import 'package:getman/core/utils/variable_suggestions.dart';
import 'package:getman/l10n/l10n.dart';

typedef VariableSuggestionsProvider = List<VariableSuggestion> Function(
  String query,
);

class _NextSuggestionIntent extends Intent {
  const new();
}

class _PrevSuggestionIntent extends Intent {
  const new();
}

class _AcceptSuggestionIntent extends Intent {
  const new();
}

// FIX I4: Enter has its own intent, distinct from Tab's _AcceptSuggestionIntent
// — in URL-suggestion mode, Enter only accepts once the user has actively
// arrow-navigated the popup (see _EnterAcceptIntent's _GatedAction below);
// otherwise it falls through to send. Tab always accepts when the menu is
// open, in both modes. Variable mode is unaffected: Enter always accepts
// there, same as before.
class _EnterAcceptIntent extends Intent {
  const new();
}

class _DismissSuggestionIntent extends Intent {
  const new();
}

class _OpenSuggestionIntent extends Intent {
  const new();
}

/// An [Action] whose enablement is read live from [isEnabledCallback] at
/// key-event time. When disabled, the key event is not consumed and falls
/// through to the default text-editing shortcuts.
class _GatedAction extends Action<Intent> {
  new({required this.isEnabledCallback, required this.onInvoke});
  final bool Function() isEnabledCallback;
  final VoidCallback onInvoke;

  @override
  bool isEnabled(Intent intent) => isEnabledCallback();

  @override
  Object? invoke(Intent intent) {
    onInvoke();
    return null;
  }
}

/// Wraps a [TextField] ([child]) with a `{{variable}}` autocomplete menu.
/// Typing `{{` (or Option+Space on macOS / Ctrl+Space elsewhere) opens an overlay
/// from [suggestionsFor]; accepting inserts `name}}`.
///
/// When [urlSuggestionsFor] is also wired, the same overlay gains a second,
/// URL-suggestion mode (B4): whenever the caret is NOT inside an in-progress
/// `{{` token, whole-URL rows are offered and accepting one replaces the
/// entire field text. Variable mode always wins while the caret is inside a
/// `{{` token.
///
/// [onAccepted] is called with the controller's full text after a suggestion
/// is accepted (keyboard or tap). Use it to notify listeners that would
/// otherwise only see programmatic controller mutations via
/// [TextField.onChanged].
class VariableAutocomplete extends StatefulWidget {
  const new({
    required this.controller,
    required this.focusNode,
    required this.suggestionsFor,
    required this.child,
    this.onAccepted,
    this.urlSuggestionsFor,
    super.key,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VariableSuggestionsProvider suggestionsFor;
  final ValueChanged<String>? onAccepted;

  /// When non-null, enables the URL-suggestion mode (B4): whenever the caret
  /// is NOT inside an in-progress `{{` token, the FULL field text is passed
  /// here and each returned URL is offered as a whole-field replacement.
  /// Variable mode always wins while the caret is inside a `{{` token. Null
  /// (the default — VariableTextField and the KV-editor value fields) keeps
  /// the variable-only behavior.
  final List<String> Function(String text)? urlSuggestionsFor;
  final Widget child;

  @override
  State<VariableAutocomplete> createState() => _VariableAutocompleteState();
}

class _VariableAutocompleteState extends State<VariableAutocomplete> {
  final _portal = OverlayPortalController();
  SuggestionScrollController? _menuScroll;
  SuggestionScrollController get _scroll =>
      _menuScroll ??= SuggestionScrollController(
        itemCount: () => _menuLength,
        selected: () => _selected,
      );
  bool _updateScheduled = false;
  List<VariableSuggestion> _suggestions = const [];
  int _selected = 0;
  ActiveVariableQuery? _activeQuery;
  bool _dismissed = false; // Esc latch; cleared on the next text change.
  String _lastText = '';
  List<String> _urlSuggestions = const [];
  bool _urlMode = false;

  // FIX I4: whether the user has pressed ↓/↑ at least once for the
  // CURRENT url-suggestion set. Reset whenever that set changes (a keystroke
  // re-queries the provider) or the menu closes; set on every _moveSelection
  // call. Gates Enter-accept in URL mode only — Tab and variable-mode Enter
  // are unaffected.
  bool _urlModeNavigated = false;

  int get _menuLength =>
      _urlMode ? _urlSuggestions.length : _suggestions.length;

  bool get _isOpen => _menuLength != 0;

  @override
  void initState() {
    super.initState();
    _lastText = widget.controller.text;
    widget.controller.addListener(_onControllerChanged);
    widget.focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(VariableAutocomplete oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The parent can rebuild this (un-keyed) element with a DIFFERENT
    // controller/focusNode instance — e.g. the AUTH tab swapping bearer→basic
    // reuses the element with another field's controller, and FormDataEditor
    // external resets (REVERT CHANGES, curl -F paste) hand rows brand-new
    // controllers. Without re-subscribing here the listeners stay on the old
    // instances: autocomplete goes dead and dispose() would unhook the wrong
    // object. removeListener on an already-disposed ChangeNotifier is a
    // supported no-op, which covers FormDataEditor disposing the old row
    // controllers before this rebuild lands.
    final controllerSwapped = !identical(
      oldWidget.controller,
      widget.controller,
    );
    final focusNodeSwapped = !identical(oldWidget.focusNode, widget.focusNode);
    if (controllerSwapped) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _lastText = widget.controller.text;
      _dismissed = false;
    }
    if (focusNodeSwapped) {
      oldWidget.focusNode.removeListener(_onFocusChanged);
      widget.focusNode.addListener(_onFocusChanged);
    }
    // An open menu belongs to the old field's text/caret state — close it
    // rather than let it accept into the new controller.
    if (controllerSwapped || focusNodeSwapped) _close();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.focusNode.removeListener(_onFocusChanged);
    _menuScroll?.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!widget.focusNode.hasFocus) _close();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final text = widget.controller.text;
    if (text != _lastText) {
      _dismissed = false;
      _lastText = text;
    }
    _refresh();
  }

  void _refresh() {
    if (_dismissed || !widget.focusNode.hasFocus) return _close();
    final sel = widget.controller.selection;
    if (!sel.isCollapsed || sel.baseOffset < 0) return _close();
    final query = detectActiveVariableQuery(
      widget.controller.text,
      sel.baseOffset,
    );
    // Variable mode always wins while the caret is inside a {{ token; URL
    // mode (B4) covers everything else when a provider is wired.
    if (query == null) return _refreshUrlMode();
    final suggestions = widget.suggestionsFor(query.query);
    if (suggestions.isEmpty) return _close();
    _urlMode = false;
    _urlSuggestions = const [];
    _activeQuery = query;
    _suggestions = suggestions;
    _selected = _selected.clamp(0, suggestions.length - 1);
    _updatePortal();
  }

  void _refreshUrlMode() {
    final provider = widget.urlSuggestionsFor;
    if (provider == null) return _close();
    final urls = provider(widget.controller.text);
    if (urls.isEmpty) return _close();
    _urlMode = true;
    _activeQuery = null;
    _suggestions = const [];
    _urlSuggestions = urls;
    _selected = _selected.clamp(0, urls.length - 1);
    // FIX I4: a new query (keystroke) means a new suggestion set — the user
    // must arrow-navigate THIS set before Enter will accept from it.
    _urlModeNavigated = false;
    _updatePortal();
  }

  void _updatePortal() {
    // A host can replace controllers during build. Clear the old choices
    // synchronously, but only ask Flutter to show or hide outside build.
    final binding = WidgetsBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      if (_updateScheduled) return;
      _updateScheduled = true;
      binding.addPostFrameCallback((_) {
        _updateScheduled = false;
        if (mounted) _updatePortal();
      });
      return;
    }
    if (_isOpen) {
      _portal.show();
    } else if (_portal.isShowing) {
      _portal.hide();
    }
  }

  void _close() {
    if (!_isOpen) return;
    _activeQuery = null;
    _suggestions = const [];
    _urlSuggestions = const [];
    _urlMode = false;
    _selected = 0;
    _urlModeNavigated = false;
    _updatePortal();
  }

  void _moveSelection(int delta) {
    final length = _menuLength;
    if (length == 0) return;
    _selected = (_selected + delta) % length;
    // FIX I4: explicit ↓/↑ engagement — from here on Enter may accept.
    _urlModeNavigated = true;
    _scroll.revealSelected();
    _updatePortal();
  }

  /// Scrolling with the pointer is independent of keyboard navigation. If a
  /// wheel gesture hid the entire highlight, the first key reveals it and a
  /// deliberate second press accepts it. A visible row can always be tapped.
  void _acceptSelected() {
    if (_scroll.ensureVisibleForAcceptance()) _acceptAt(_selected);
  }

  /// Variable-mode accept. The latch bookkeeping is pre-synced BEFORE the
  /// programmatic write (mirrors [_acceptUrlAt]) because the controller
  /// listener fires synchronously on assignment — without it, a dual-mode
  /// field (both [VariableAutocomplete.suggestionsFor] and
  /// [VariableAutocomplete.urlSuggestionsFor] wired) can instantly reopen the
  /// URL overlay when the post-accept text happens to match a history/
  /// collection URL (realistic: URLs can themselves contain `{{var}}`
  /// templates).
  void _acceptAt(int index) {
    if (_urlMode) return _acceptUrlAt(index);
    final query = _activeQuery;
    if (query == null || index < 0 || index >= _suggestions.length) return;
    final name = _suggestions[index].name;
    final text = widget.controller.text;
    final before = text.substring(0, query.replaceStart);
    final after = text.substring(query.replaceEnd);
    final insert = query.hasClosingBraces ? name : '$name}}';
    final caret =
        before.length + insert.length + (query.hasClosingBraces ? 2 : 0);
    final newText = '$before$insert$after';
    _close();
    _lastText = newText;
    _dismissed = true;
    widget.controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: caret),
    );
    widget.onAccepted?.call(widget.controller.text);
  }

  /// URL-mode accept: the suggestion replaces the ENTIRE field text. The
  /// latch bookkeeping is pre-synced BEFORE the programmatic write because
  /// the controller listener fires synchronously on assignment — without it
  /// the menu instantly reopens over the just-accepted URL (other candidates
  /// can still contain it as a substring).
  void _acceptUrlAt(int index) {
    if (index < 0 || index >= _urlSuggestions.length) return;
    final url = _urlSuggestions[index];
    _close();
    _lastText = url;
    _dismissed = true;
    widget.controller.value = TextEditingValue(
      text: url,
      selection: TextSelection.collapsed(offset: url.length),
    );
    widget.onAccepted?.call(widget.controller.text);
  }

  void _dismiss() {
    if (!_isOpen) return;
    _dismissed = true;
    _close();
  }

  void _openViaShortcut() {
    _dismissed = false;
    if (!widget.focusNode.hasFocus) widget.focusNode.requestFocus();
    final sel = widget.controller.selection;
    final text = widget.controller.text;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : start;
    final query = sel.isValid ? detectActiveVariableQuery(text, start) : null;
    if (sel.isCollapsed && query != null) {
      _refresh();
      return;
    }
    // Keep any existing opening braces before the selection and closing
    // braces after it. An unfinished variable only needs the missing pair.
    final opening = query == null ? '{{' : '';
    final closing =
        query != null && query.hasClosingBraces && end <= query.replaceEnd
        ? ''
        : '}}';
    widget.controller.value = TextEditingValue(
      text: text.replaceRange(start, end, '$opening$closing'),
      selection: TextSelection.collapsed(offset: start + opening.length),
    );
    // The programmatic write above never fires TextField.onChanged (unlike a
    // real keystroke), so tell the owner directly — mirrors _acceptAt.
    widget.onAccepted?.call(widget.controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayChildBuilder: (context, info) => SuggestionMenuViewport(
        builder: (context) => _buildMenu(context, info),
      ),
      child: Shortcuts(
        shortcuts: <ShortcutActivator, Intent>{
          const SingleActivator(LogicalKeyboardKey.arrowDown):
              const _NextSuggestionIntent(),
          const SingleActivator(LogicalKeyboardKey.arrowUp):
              const _PrevSuggestionIntent(),
          const SingleActivator(LogicalKeyboardKey.enter):
              const _EnterAcceptIntent(),
          const SingleActivator(LogicalKeyboardKey.numpadEnter):
              const _EnterAcceptIntent(),
          const SingleActivator(LogicalKeyboardKey.tab):
              const _AcceptSuggestionIntent(),
          const SingleActivator(LogicalKeyboardKey.escape):
              const _DismissSuggestionIntent(),
          SingleActivator(
            LogicalKeyboardKey.space,
            alt: useMetaShortcuts,
            control: !useMetaShortcuts,
          ): const _OpenSuggestionIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            _NextSuggestionIntent: _GatedAction(
              isEnabledCallback: () => _isOpen,
              onInvoke: () => _moveSelection(1),
            ),
            _PrevSuggestionIntent: _GatedAction(
              isEnabledCallback: () => _isOpen,
              onInvoke: () => _moveSelection(-1),
            ),
            _AcceptSuggestionIntent: _GatedAction(
              isEnabledCallback: () => _isOpen,
              onInvoke: _acceptSelected,
            ),
            // FIX I4: in URL mode, Enter only accepts once the user has
            // arrow-navigated the current suggestion set; otherwise it's
            // left unconsumed so it falls through to the field's own
            // onSubmitted (Enter-to-send). Variable mode (_urlMode false)
            // behaves exactly like _AcceptSuggestionIntent above.
            _EnterAcceptIntent: _GatedAction(
              isEnabledCallback: () =>
                  _isOpen && (!_urlMode || _urlModeNavigated),
              onInvoke: _acceptSelected,
            ),
            _DismissSuggestionIntent: _GatedAction(
              isEnabledCallback: () => _isOpen,
              onInvoke: _dismiss,
            ),
            _OpenSuggestionIntent: _GatedAction(
              isEnabledCallback: () => true,
              onInvoke: _openViaShortcut,
            ),
          },
          child: Focus(
            canRequestFocus: false,
            includeSemantics: false,
            onKeyEvent: (_, event) {
              if (!_isOpen || event is! KeyRepeatEvent) {
                return KeyEventResult.ignored;
              }
              return switch (event.logicalKey) {
                LogicalKeyboardKey.tab ||
                LogicalKeyboardKey.enter ||
                LogicalKeyboardKey.numpadEnter => KeyEventResult.handled,
                _ => KeyEventResult.ignored,
              };
            },
            child: widget.child,
          ),
        ),
      ),
    );
  }

  // A field can scroll behind a pane boundary while still being on screen.
  bool _inViewport() {
    final target = context.findRenderObject();
    final viewport = RenderAbstractViewport.maybeOf(target);
    if (target == null || viewport == null) return true;
    final rect = MatrixUtils.transformRect(
      target.getTransformTo(viewport),
      target.paintBounds,
    );
    return rect.overlaps(viewport.paintBounds);
  }

  Widget _buildMenu(BuildContext context, OverlayChildLayoutInfo info) {
    if (!_isOpen ||
        !TickerMode.valuesOf(context).enabled ||
        info.childPaintTransform.determinant() == 0 ||
        !_inViewport()) {
      return const SizedBox.shrink();
    }
    final field = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    final bounds = MediaQuery.paddingOf(context).deflateRect(
      MediaQuery.viewInsetsOf(context)
          .deflateRect(Offset.zero & info.overlaySize),
    );
    if (bounds.isEmpty || field.isEmpty || !field.overlaps(bounds)) {
      return const SizedBox.shrink();
    }
    final layout = context.appLayout;
    // Android's insertion handle lives in its own overlay above this menu.
    // Leave it room so the first row stays tappable at a short caret.
    final handle = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.fuchsia =>
        materialTextSelectionHandleControls
            .getHandleSize(layout.fontSizeNormal)
            .height,
      _ => 0.0,
    };
    final gap = layout.panelMenuGap;
    final lowerGap = math.max(gap, handle - layout.inputPaddingVertical);
    final below = bounds.bottom - field.bottom - lowerGap;
    final above = field.top - bounds.top - gap;
    final cap = layout.controlHeight * 6;
    final opensUp = below < cap && above > below;
    final height = math.min(cap, opensUp ? above : below);
    if (height <= 0) return const SizedBox.shrink();
    final width = math.min(
      math.max(field.width, layout.panelMenuWidth),
      bounds.width,
    );
    final left = math.max(
      bounds.left,
      math.min(field.left, bounds.right - width),
    );
    return Stack(
      children: [
        Positioned(
          left: left,
          width: width,
          top: opensUp ? null : field.bottom + lowerGap,
          bottom: opensUp ? info.overlaySize.height - field.top + gap : null,
          // The menu shares the field's tap region. A desktop pointer down
          // must not unfocus the editor before the row receives its tap.
          child: TextFieldTapRegion(
            child: Material(
              type: MaterialType.transparency,
              child: Container(
                constraints: BoxConstraints(maxHeight: height),
                decoration: context.appDecoration.panelBox(context),
                clipBehavior: Clip.antiAlias,
                child: ListView.builder(
                  controller: _scroll,
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  prototypeItem: Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: layout.inputPaddingVertical,
                    ),
                    child: Text(
                      ' ',
                      style: TextStyle(
                        fontSize: layout.fontSizeNormal,
                        fontWeight: context.appTypography.titleWeight,
                      ),
                    ),
                  ),
                  itemCount: _menuLength,
                  itemBuilder: _option,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _label(int index) =>
      _urlMode ? _urlSuggestions[index] : _suggestions[index].name;

  Widget _option(BuildContext context, int index) {
    final url = _urlMode;
    final label = _label(index);
    final layout = context.appLayout;
    final theme = Theme.of(context);
    final selected = index == _selected;
    return Semantics(
      // Retire a held tap if filtering replaces the result under the pointer.
      key: ValueKey((url, index, label)),
      selected: selected,
      child: InkWell(
        canRequestFocus: false,
        onTap: () {
          if (url == _urlMode &&
              index < _menuLength &&
              _label(index) == label) {
            _acceptAt(index);
          }
        },
        child: Container(
          color: selected
              ? theme.colorScheme.primary.withValues(alpha: 0.12)
              : null,
          padding: EdgeInsets.symmetric(
            horizontal: layout.controlSpacing,
            vertical: layout.inputPaddingVertical,
          ),
          child: url
              ? Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: layout.fontSizeNormal,
                    fontWeight: context.appTypography.titleWeight,
                    color: theme.colorScheme.onSurface,
                  ),
                )
              : _variableRow(context, _suggestions[index]),
        ),
      ),
    );
  }

  Widget _variableRow(BuildContext context, VariableSuggestion s) {
    final theme = Theme.of(context);
    final palette = context.appPalette;
    final layout = context.appLayout;
    final c = s.classification;
    final isSecret = c.kind == VariableValueKind.secret;
    final isDynamic = c.kind == VariableValueKind.dynamicValue;
    final preview = isSecret ? '••••' : (c.value ?? '');
    final source = isDynamic
        ? context.l10n.dynamicValue
        : (c.environmentName ?? '');
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);

    return Row(
      children: [
        Flexible(
          flex: 2,
          child: Text(
            s.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: layout.fontSizeNormal,
              fontWeight: context.appTypography.titleWeight,
              color: isDynamic
                  ? palette.variableResolved
                  : theme.colorScheme.onSurface,
            ),
          ),
        ),
        if (source.isNotEmpty) ...[
          SizedBox(width: layout.tabSpacing),
          Flexible(
            child: Text(
              source,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: layout.fontSizeNormal, color: muted),
            ),
          ),
        ],
        if (preview.isNotEmpty) ...[
          SizedBox(width: layout.controlSpacing),
          Flexible(
            child: Text(
              preview,
              maxLines: 1,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: layout.fontSizeNormal,
                color: muted,
                fontStyle: isDynamic ? FontStyle.italic : FontStyle.normal,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
