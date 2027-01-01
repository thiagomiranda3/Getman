// JSON-highlighting code editor: wraps re_editor's CodeEditor with the
// synchronous per-line jsonHighlightSpanBuilder highlighter, app-shortcut
// pass-through, and a find panel. createJsonCodeController() is the required
// way to build controllers fed to this widget so highlighting (and optional
// {{var}} recoloring via variableAwareJsonSpan) is wired up.
//
// Gotchas: colors come ONLY from jsonHighlightSpanBuilder via the
// controller's spanBuilder — never set CodeEditorStyle.codeTheme, re_editor's
// isolate highlighter never delivers colored results here and it silently
// reverts to single-colour. AppCodeShortcutsActivatorsBuilder strips four
// chords: `save` (so Cmd/Ctrl+S fires), `lineSelect` (so Cmd/Ctrl+L focuses
// the URL bar), the Cmd/Ctrl+Enter AND Cmd/Ctrl+NumpadEnter chords from
// `newLine` (so SendRequestIntent fires), and Cmd/Ctrl+/ from
// `singleLineComment` (so ShowShortcutsIntent fires) while this editor has
// focus. The editor is keyed by GlobalObjectKey(controller) so a theme
// switch changing the panel wrapper reparents the element instead of
// disposing/remounting it (remounting while the old element is still
// subscribed crashes re_editor). The local Focus passes plain and shifted
// delete events to CodeEditHistoryController before they lose repeat state.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/developer_toolbox/presentation/contextual_toolbox.dart';
import 'package:getman/features/tabs/presentation/widgets/code_edit_redo.dart';
import 'package:getman/features/tabs/presentation/widgets/code_find_panel.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_find_controller.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart';
import 'package:getman/features/tabs/presentation/widgets/large_line_find_guard.dart';
import 'package:getman/features/tabs/presentation/widgets/read_only_code_semantics.dart';
import 'package:getman/features/tabs/presentation/widgets/variable_json_span_builder.dart';
import 'package:re_editor/re_editor.dart';
import 'package:re_highlight/languages/json.dart';
import 'package:re_highlight/re_highlight.dart';
import 'package:re_highlight/styles/atom-one-dark.dart';
import 'package:re_highlight/styles/atom-one-light.dart';

export 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart'
    show maxRenderedLineChars;

/// Adapts re_editor's default shortcut map so four chords the editor would
/// otherwise *consume* bubble up to the app's global shortcuts instead:
///
/// * **Cmd/Ctrl+S** — re_editor binds it to a no-op `save` action and swallows
///   the key, so the app's own `SaveRequestIntent` never fired (on macOS Cmd+S
///   did nothing; only the leaked Ctrl+S saved). We drop the `save` activator
///   entirely.
/// * **Cmd/Ctrl+L** — re_editor binds it to `lineSelect`, so while any code
///   editor held focus (the body editor autofocuses!) the app's
///   `FocusUrlIntent` never fired — and jumping from the body to the URL bar
///   is that shortcut's primary use. Line-select is not a supported editing
///   affordance in Getman's editors, so we drop the activator entirely — same
///   treatment as `save`.
/// * **Cmd/Ctrl+Enter and Cmd/Ctrl+NumpadEnter** — re_editor lists both under
///   `newLine`, so while the body editor held focus the app's
///   `SendRequestIntent` never fired (the chord just inserted a newline). We
///   strip those activators from `newLine` while keeping plain / Shift-ed
///   Enter and numpad-Enter for normal newlines.
/// * **Cmd/Ctrl+/** — re_editor binds it to `singleLineComment`, but
///   comment-toggle is not a supported editing affordance in any of
///   Getman's editors (JSON, RAW, GraphQL bodies, the response viewer,
///   conflict dialogs); the app-level shortcuts-cheat-sheet chord
///   (`ShowShortcutsIntent`) wins instead. We drop the activator entirely.
@visibleForTesting
class AppCodeShortcutsActivatorsBuilder extends CodeShortcutsActivatorsBuilder {
  const new({this.localDelete = false});

  final bool localDelete;

  static const _defaults = DefaultCodeShortcutsActivatorsBuilder();

  @override
  List<ShortcutActivator>? build(CodeShortcutType type) {
    if (type == CodeShortcutType.save) return null;
    // Cmd/Ctrl+L is bound to lineSelect, but the app binds the chord to
    // focusing the URL bar (FocusUrlIntent) — jumping from the (autofocused)
    // body editor to the URL field is that shortcut's primary use, and
    // line-select is not a supported editing affordance in Getman's editors,
    // so drop the activator entirely — same treatment as `save`.
    if (type == CodeShortcutType.lineSelect) return null;
    // Cmd/Ctrl+/ is bound to singleLineComment, but comment-toggle is not a
    // supported editing affordance in any of Getman's editors (JSON, RAW,
    // GraphQL bodies, the response viewer, conflict dialogs); the app binds
    // the chord to the shortcuts cheat sheet (ShowShortcutsIntent) instead,
    // so drop the activator entirely — same treatment as `save`.
    // Cmd/Ctrl+Shift+/ (multiLineComment) is not an app shortcut and is left
    // alone.
    if (type == CodeShortcutType.singleLineComment) return null;
    // Only the Focus handler can tell physical repeats from separate presses.
    // Leave word and line deletion shortcuts with the package.
    if (localDelete &&
        (type == CodeShortcutType.delete ||
            type == CodeShortcutType.backspace)) {
      return null;
    }
    final activators = _defaults.build(type);
    if (type == CodeShortcutType.newLine && activators != null) {
      return activators.where((a) => !_isSendRequestChord(a)).toList();
    }
    return activators;
  }

  /// The app binds Cmd+Enter (macOS) / Ctrl+Enter (elsewhere) to sending the
  /// request, and the numpad Enter key must behave identically — re_editor's
  /// `newLine` activators list both `enter` and `numpadEnter` with the
  /// primary modifier. Matches exactly those chords so they are removed from
  /// `newLine`; Shift/Alt variants and unmodified (numpad-)Enter are left
  /// alone.
  static bool _isSendRequestChord(ShortcutActivator activator) {
    if (activator is! SingleActivator) return false;
    if (activator.trigger != LogicalKeyboardKey.enter &&
        activator.trigger != LogicalKeyboardKey.numpadEnter) {
      return false;
    }
    if (activator.shift || activator.alt) return false;
    return activator.meta || activator.control;
  }
}

/// Shared highlighter — `langJson` is registered once and reused for every
/// line. The engine is pure (no mutable per-call state) so a single instance
/// is safe to share across editors.
final Highlight _jsonHighlight = Highlight()
  ..registerLanguage('json', langJson);

/// Long minified lines can keep re_highlight busy for minutes. Preserve their
/// complete editable text while bounding optional syntax/variable decoration.
const maxHighlightedLineChars = 8192;

bool _splitsPair(String text) =>
    text.length > maxRenderedLineChars &&
    TextPainter.isHighSurrogate(text.codeUnitAt(maxRenderedLineChars - 1)) &&
    TextPainter.isLowSurrogate(text.codeUnitAt(maxRenderedLineChars));

/// re_editor 0.10 truncates spans with substring(0, limit). When that
/// would split a pair, use two invisible word joiners for the preview.
/// One keeps the offsets intact, the other triggers the editor's ellipsis.
TextSpan codeLinePaintSpan(CodeLine line, TextSpan original) {
  final text = line.text;
  if (!_splitsPair(text)) return original;
  final prefix = text.substring(0, maxRenderedLineChars - 1);
  return TextSpan(style: original.style, text: '$prefix\u2060\u2060');
}

/// Tapping the ellipsis can put the caret inside the hidden pair. A vertical
/// cursor move sets the selection internally, bypassing controller delegates.
/// Register before editor listeners and only inspect lines at that exact cut.
CodeLineEditingController createBoundedCodeController({
  required CodeLineSpanBuilder spanBuilder,
}) {
  final controller = CodeEditHistoryController(
    spanBuilder: spanBuilder,
    owner: (controller) {
      // Resolve only for explicit clipboard actions. The mounted editor
      // identifies its request, even when another split pane has focus.
      final context = GlobalObjectKey(controller).currentContext;
      final editor = context?.findAncestorWidgetOfExactType<JsonCodeEditor>();
      if (context == null || editor == null) return null;
      return (context: context, tabId: editor.tabId, readOnly: editor.readOnly);
    },
  );
  const limit = maxRenderedLineChars;
  int safe(int index, int offset) {
    if (offset != limit) return offset;
    final lines = controller.codeLines;
    if (index < 0 || index >= lines.length) return offset;
    return _splitsPair(lines[index].text) ? offset - 1 : offset;
  }

  controller.addListener(() {
    final selection = controller.selection;
    if (selection.baseOffset != limit && selection.extentOffset != limit) {
      return;
    }
    if (controller.isComposing) return;
    final base = safe(selection.baseIndex, selection.baseOffset);
    final extent = selection.isCollapsed
        ? base
        : safe(selection.extentIndex, selection.extentOffset);
    if (base == selection.baseOffset && extent == selection.extentOffset) {
      return;
    }
    controller.selection = selection.copyWith(
      baseOffset: base,
      extentOffset: extent,
    );
  });
  return controller;
}

/// Synchronous, per-line JSON syntax highlighter used as a controller's
/// [CodeLineSpanBuilder].
///
/// re_editor's built-in highlighting runs in a background isolate
/// (`isolate_manager`) whose results never reach the paint path in this app —
/// every token fell back to the base text colour ("single colour"). We colour
/// each visible line on the UI thread instead: it is viewport-bound (re_editor
/// only builds spans for on-screen lines), with a per-line length budget.
/// Pretty-printed JSON keeps
/// every token on a single line (JSON strings cannot contain raw newlines), so
/// per-line parsing is accurate; non-JSON or partial lines degrade gracefully
/// to the base colour.
TextSpan jsonHighlightSpanBuilder({
  required BuildContext context,
  required int index,
  required CodeLine codeLine,
  required TextSpan textSpan,
  required TextStyle style,
}) {
  final text = codeLine.text;
  if (text.length > maxHighlightedLineChars) {
    return codeLinePaintSpan(codeLine, textSpan);
  }
  if (text.isEmpty) return textSpan;

  final tokenTheme = Theme.of(context).brightness == Brightness.dark
      ? atomOneDarkTheme
      : atomOneLightTheme;
  if (codeLine is IndexedCodeLine) {
    const scopes = ['', 'attr', 'string', 'number', 'literal', 'punctuation'];
    var start = 0;
    final spans = <InlineSpan>[];
    for (final token in codeLine.tokens) {
      final end = token >> 3;
      spans.add(
        TextSpan(
          text: text.substring(start, end),
          style: tokenTheme[scopes[token & 7]] ?? style,
        ),
      );
      start = end;
    }
    return TextSpan(style: style, children: spans);
  }
  final renderer = TextSpanRenderer(style, tokenTheme);
  try {
    _jsonHighlight.highlight(code: text, language: 'json').render(renderer);
  } on Object catch (_) {
    // `langJson` declares `illegal: \S`, so a non-JSON line throws — fall back
    // to the editor's base (unhighlighted) span rather than dropping the text.
    return textSpan;
  }
  return renderer.span ?? textSpan;
}

/// Creates a [CodeLineEditingController] pre-wired with JSON syntax
/// highlighting. Use this (not the bare constructor) for any controller fed to
/// a [JsonCodeEditor] so highlighting works without an extra setup step.
///
/// When [variablesProvider], [resolvedColor], and [unresolvedColor] are all
/// supplied, the span builder additionally recolors `{{var}}` tokens on top of
/// the JSON highlighting (resolved vs. unresolved). The providers are read at
/// span-build time — call [CodeLineEditingController.forceRepaint] after an
/// env/theme change to recolor without a text edit. When any provider is
/// omitted (e.g. the response viewer), the behavior is plain JSON highlighting.
CodeLineEditingController createJsonCodeController({
  Map<String, String> Function()? variablesProvider,
  Color Function()? resolvedColor,
  Color Function()? unresolvedColor,
}) {
  if (variablesProvider == null ||
      resolvedColor == null ||
      unresolvedColor == null) {
    return createBoundedCodeController(spanBuilder: jsonHighlightSpanBuilder);
  }
  return createBoundedCodeController(
    spanBuilder:
        ({
          required context,
          required index,
          required codeLine,
          required textSpan,
          required style,
        }) => variableAwareJsonSpan(
          context: context,
          index: index,
          codeLine: codeLine,
          textSpan: textSpan,
          style: style,
          variables: variablesProvider(),
          resolvedColor: resolvedColor(),
          unresolvedColor: unresolvedColor(),
        ),
  );
}

class JsonCodeEditor extends StatelessWidget {
  const new({
    required this.controller,
    super.key,
    this.tabId,
    this.readOnly = false,
    this.readOnlyLabel,
    this.wordWrap = true,
    this.autofocus = true,
    this.findController,
    this.focusNode,
    this.indicatorBuilder,
    this.scrollController,
  });
  final CodeLineEditingController controller;
  final String? tabId;
  final bool readOnly;

  /// Opts a read-only viewer with [scrollController] into exposing the
  /// visible text as a separate, non-editable accessibility value.
  final String? readOnlyLabel;
  final bool wordWrap;
  final bool autofocus;
  final FocusNode? focusNode;
  final CodeIndicatorBuilder? indicatorBuilder;
  final CodeScrollController? scrollController;

  /// Externally-owned find controller. Pass one when the host widget needs to
  /// observe find-mode state (e.g. the body editor's Beautify overlay moves
  /// below the open find panel). Null lets [LargeLineFindGuard] own an internal
  /// finder. An external caller retains ownership and must dispose its finder.
  final CodeFindController? findController;

  // re_editor owns Tab and Shift+Tab for indentation. Bind traversal
  // locally, once per key press. In particular, F6 can convert text
  // during Japanese composition and must reach the input method then.
  KeyEventResult _onKey(KeyEvent event, CodeFindController finder) {
    final keys = HardwareKeyboard.instance;
    final modified =
        keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed;
    final history = controller;
    if (!readOnly && history is CodeEditHistoryController) {
      if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
          (event.logicalKey == LogicalKeyboardKey.delete ||
              event.logicalKey == LogicalKeyboardKey.backspace) &&
          !modified &&
          !finder.findInputFocusNode.hasFocus &&
          !finder.replaceInputFocusNode.hasFocus) {
        return history.deleteFromKeyboard(event);
      }
      history.endDeleteGesture();
    }
    if (event is! KeyDownEvent ||
        modified ||
        (event.logicalKey != LogicalKeyboardKey.f6 &&
            (!readOnly || event.logicalKey != LogicalKeyboardKey.tab)) ||
        controller.isComposing ||
        finder.findInputFocusNode.hasFocus) {
      return KeyEventResult.ignored;
    }
    final origin = FocusManager.instance.primaryFocus;
    if (origin == null) return KeyEventResult.ignored;
    final moved = keys.isShiftPressed
        ? origin.previousFocus()
        : origin.nextFocus();
    return moved ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ColoredBox(
      color: theme.colorScheme.surface,
      child: LargeLineFindGuard(
        controller: controller,
        findController: findController,
        lineLimit: maxRenderedLineChars,
        editorBuilder: (finder) => Focus(
          canRequestFocus: false,
          includeSemantics: false,
          onKeyEvent: (_, event) => _onKey(event, finder),
          child: LayoutBuilder(
            builder: (context, pane) => CodeEditor(
              // A theme can replace the surrounding document surface.
              // Reparent this editor with its controller. Remounting would
              // notify an old listener while its render object is inactive.
              key: GlobalObjectKey(controller),
              toolbarController: ToolboxCodeMenu(
                controller,
                readOnly: readOnly,
              ),
              controller: controller,
              findController: finder,
              scrollController: scrollController,
              readOnly: readOnly,
              // re_editor delays a mobile blink after focus and can notify
              // a disposed controller when Find closes just before Tree.
              // Only the insertion caret changes. Selection still works.
              showCursorWhenReadOnly:
                  defaultTargetPlatform != TargetPlatform.android &&
                  defaultTargetPlatform != TargetPlatform.iOS,
              wordWrap: wordWrap,
              maxLengthSingleLineRendering: maxRenderedLineChars,
              autofocus: autofocus,
              focusNode: focusNode,
              // Let the app's global Cmd/Ctrl+S (save), Cmd/Ctrl+(Numpad)Enter
              // (send), Cmd/Ctrl+L (focus URL), and Cmd/Ctrl+/ (cheat sheet)
              // shortcuts fire even while this editor has focus
              // (see [AppCodeShortcutsActivatorsBuilder]).
              shortcutsActivatorsBuilder:
                  !readOnly && controller is CodeEditHistoryController
                  ? const AppCodeShortcutsActivatorsBuilder(localDelete: true)
                  : const AppCodeShortcutsActivatorsBuilder(),
              findBuilder: (context, controller, readOnly) => CodeFindPanel(
                key: ObjectKey(controller),
                metrics: context.appLayout.findBarMetrics(
                  pane,
                  MediaQuery.textScalerOf(context),
                ),
                controller: controller,
                readOnly: readOnly,
              ),
              // The controller's jsonHighlightSpanBuilder supplies token
              // colors. The isolate highlighter never reaches this paint path.
              style: CodeEditorStyle(
                fontSize: context.appLayout.fontSizeCode,
                fontFamily: context.appTypography.codeFontFamily,
                backgroundColor: context.appPalette.codeBackground,
                // In AURIS dark mode the legacy primaryColor defaults to
                // a dark surface. The scheme accent keeps the cursor visible.
                cursorColor: theme.colorScheme.primary,
                selectionColor: theme.colorScheme.primary.withValues(
                  alpha: 0.3,
                ),
                cursorLineColor: theme.colorScheme.primary.withValues(
                  alpha: readOnly ? 0.2 : 0.1,
                ),
              ),
              indicatorBuilder:
                  (context, controller, chunkController, notifier) {
                    if (finder is IndexedCodeFindController) {
                      finder.observeViewport(notifier);
                    }
                    final custom = indicatorBuilder;
                    if (custom != null) {
                      return custom(
                        context,
                        controller,
                        chunkController,
                        notifier,
                      );
                    }
                    // Line numbers + JSON fold markers. re_editor's
                    // DefaultCodeChunkAnalyzer (on by default) detects {}/[] regions; the
                    // chunk indicator paints the collapse/expand chevrons in the gutter
                    // and toggles them on tap.
                    final gutter = Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        DefaultCodeLineNumber(
                          controller: controller,
                          notifier: notifier,
                        ),
                        DefaultCodeChunkIndicator(
                          width: context.appLayout.foldGutterWidth,
                          controller: chunkController,
                          notifier: notifier,
                        ),
                      ],
                    );
                    final label = readOnlyLabel;
                    final horizontal = scrollController?.horizontalScroller;
                    if (!readOnly || label == null || horizontal == null) {
                      return gutter;
                    }
                    return ReadOnlyCodeSemantics(
                      label: label,
                      controller: controller,
                      viewport: notifier,
                      horizontal: horizontal,
                      width: pane.maxWidth,
                      top: finder.value == null
                          ? 0
                          : context.appLayout
                                .findBarMetrics(
                                  pane,
                                  MediaQuery.textScalerOf(context),
                                )
                                .height,
                      child: gutter,
                    );
                  },
            ),
          ),
        ),
      ),
    );
  }
}
