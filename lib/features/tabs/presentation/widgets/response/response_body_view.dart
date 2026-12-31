// BODY tab: local failures bypass the editor and media detection. Dispatches
// media responses to ResponseMediaPanel and textual
// responses to a PRETTY/RAW/TREE toggle (keys body_toggle_*) over the JSON
// editor / JsonTreeView. TREE is only offered for a JSON object/array under
// kLargeResponseViewerChars; its decode is lazy (only on first TREE select)
// and cached in _decoded. JsonTreeView stays mounted through asynchronous
// replacements so it can reconcile paths. Bodies over the threshold
// fall back to a plain-text large-body view unless
// alwaysPrettifyLargeResponses opts in (or the user taps PRETTIFY ANYWAY);
// the kResponseBodyTooLargePlaceholder sentinel always stays plain text.
// Large plain/pretty bodies use bounded, virtualized chunks; formatting is
// available above the editor highlight cap and Copy/Find use the displayed text.
// Response values can be copied from the tree; script captures use gm.response.
//
// C1 find-everywhere: ResponseBodyControls' magnifier calls
// `_onFindPressed()`, which dispatches per body mode — large plain-text
// toggles the windowed LargeBodyFindView, TREE focuses the C2 filter field
// (_treeFilterFocusNode), and PRETTY/RAW/opted-in-large open the editor's
// CodeFindPanel via the caller-owned `_editorFindController`
// (CodeFindController — this widget creates/disposes it, matching
// JsonCodeEditor's caller-owned findController contract). A continuing
// large-body search discards offsets and rescans on each replacement.
// Word-wrap is a per-tab session override (_wordWrapOverride) layered over
// the mode default.
import 'dart:async';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/utils/json_path.dart';
import 'package:getman/core/utils/json_utils.dart';
import 'package:getman/core/utils/response_media.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/code_text_loader.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_tree_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/large_body_find_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/large_response_text_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_controls.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_failure_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_feedback.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_large_body_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/response_media_panel.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

/// How the response body is displayed in the sub-threshold path.
enum _BodyMode { pretty, raw, tree }

/// BODY tab: thin dispatcher. Routes non-textual responses to
/// [ResponseMediaPanel] and textual responses to [_TextualResponseBody].
class ResponseBodyView extends StatelessWidget {
  const new({required this.tabId, required this.responseController, super.key});
  final String tabId;
  final CodeLineEditingController responseController;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<TabsBloc, TabsState>(
      buildWhen: (prev, next) {
        final before = prev.tabs.byId(tabId);
        final after = next.tabs.byId(tabId);
        final p = before?.response;
        final n = after?.response;
        if (p?.statusCode == 0 || n?.statusCode == 0) {
          return !identical(p, n) ||
              before?.networkFailure != after?.networkFailure ||
              before?.viewedHistoryEntryId != after?.viewedHistoryEntryId;
        }
        // Identity, not length: for media, `body` is a placeholder derived
        // from content-type + size, so a re-sent response with different
        // bytes of the same length would otherwise never rebuild. Every send
        // produces a fresh Uint8List.
        return p?.body != n?.body ||
            !identical(p?.bodyBytes, n?.bodyBytes) ||
            contentTypeOf(p?.headers ?? const {}) !=
                contentTypeOf(n?.headers ?? const {});
      },
      builder: (context, state) {
        final tab = state.tabs.byId(tabId);
        if (tab?.displayedFailure case final type?) {
          return ResponseFailureView(tabId: tabId, type: type);
        }
        final resp = tab?.response;
        final kind = classifyResponseMedia(
          contentType: contentTypeOf(resp?.headers ?? const {}),
          url: tab?.config.url,
          sniffBytes: resp?.bodyBytes,
        );
        if (resp != null && kind != ResponseMediaKind.textual) {
          return ResponseMediaPanel(tabId: tabId);
        }
        return _TextualResponseBody(
          key: ValueKey(tabId),
          tabId: tabId,
          responseController: responseController,
        );
      },
    );
  }
}

/// BODY tab: renders the response body for textual responses. Sub-threshold
/// bodies go through a Pretty/Raw/Tree toggle (the JSON editor or a collapsible
/// tree); bodies over [kLargeResponseViewerChars] fall back to a plain-text
/// viewer (unless the user opts into highlighting). TREE is only offered for
/// JSON object/array bodies under the large threshold.
class _TextualResponseBody extends StatefulWidget {
  const new({required this.tabId, required this.responseController, super.key});
  final String tabId;
  final CodeLineEditingController responseController;

  @override
  State<_TextualResponseBody> createState() => _TextualResponseBodyState();
}

class _TextualResponseBodyState extends State<_TextualResponseBody> {
  int _pendingSyncId = 0;

  // Copy/Save must use the current response while its formatting isolate runs,
  // not the empty editor or the formatted contents of a previous response.
  String? _pendingCopyBody;

  // Pretty (prettified JSON) / Raw (verbatim) / Tree (collapsible). Applies to
  // the normal, sub-threshold path; the large-response banner has its own
  // controls.
  _BodyMode _mode = _BodyMode.pretty;

  // The previous tree can supply expansion choices while a new one decodes.
  // Its values are hidden until the current body is ready.
  Object? _decoded;
  String? _treeSource;
  bool _treeAvailable = false;

  // True while a background (or inline) decode for the tree is in flight.
  bool _treeDecoding = false;

  // Large-mode state: non-null when the current body exceeds the threshold.
  String? _largeBody;
  String? _formattedLargeBody;
  bool _formatting = false;
  bool _showFullPreview = false;
  bool _highlightingOptedIn = false;

  // C4: per-tab session word-wrap override. null = mode default (wrap ON for
  // normal responses, OFF for the opted-in large editor — today's forced
  // behavior). Session-only: never persisted, survives re-sends while this
  // tab's view state is alive.
  bool? _wordWrapOverride;

  bool get _effectiveWordWrap => _wordWrapOverride ?? !_highlightingOptedIn;

  void _toggleWordWrap() {
    setState(() => _wordWrapOverride = !_effectiveWordWrap);
  }

  // C1 find-everywhere state. _editorFindController drives the editor's
  // CodeFindPanel (PRETTY/RAW/opted-in large; caller-owned per
  // JsonCodeEditor's contract — dispose it here). _treeFilterFocusNode is
  // handed to JsonTreeView so the find button can focus the C2 filter.
  // _findActive toggles the windowed large-body find.
  late CodeFindController _editorFindController;
  final FocusNode _treeFilterFocusNode = FocusNode();
  bool _findActive = false;

  @override
  void initState() {
    super.initState();
    _editorFindController = CodeFindController(widget.responseController);
  }

  AppLocalizations? _strings;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final strings = context.l10n;
    if (identical(_strings, strings)) return;
    final firstBuild = _strings == null;
    _strings = strings;
    final tab = context.read<TabsBloc>().state.tabs.byId(widget.tabId);
    final body = tab?.response?.body;
    // Locale changes only affect the two persisted metadata markers.
    if (firstBuild || isResponseBodyPlaceholder(body)) {
      unawaited(_syncBody(body));
    }
  }

  @override
  void didUpdateWidget(covariant _TextualResponseBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.responseController != widget.responseController) {
      _editorFindController.dispose();
      _editorFindController = CodeFindController(widget.responseController);
    }
  }

  @override
  void dispose() {
    _editorFindController.dispose();
    _treeFilterFocusNode.dispose();
    super.dispose();
  }

  Future<void> _syncBody(String? rawBody) async {
    final syncId = ++_pendingSyncId;
    _pendingCopyBody = rawBody ?? '';

    if (rawBody != null && rawBody.length > kLargeResponseViewerChars) {
      // Even the first frame uses bounded text layout for a large response.
      // Do not mutate the outgoing editor's controller during its teardown:
      // re_editor schedules a cursor blink on controller notifications.
      setState(() {
        _largeBody = rawBody;
        _formattedLargeBody = null;
        _formatting = false;
        _showFullPreview = false;
        _highlightingOptedIn = false;
        _clearTreeState();
      });
      // The large-body path already exposes its current raw/formatted cache.
      _pendingCopyBody = null;
      if (context
              .read<SettingsBloc>()
              .state
              .settings
              .alwaysPrettifyLargeResponses &&
          !isResponseBodyPlaceholder(rawBody)) {
        await _formatLargeBody(rawBody, syncId);
      }
      return;
    }

    // Normal path — prettify (or pass through verbatim in raw mode), then load
    // into the editor. The over-1-MB sentinel is known non-JSON, so render it
    // as plain text rather than spawning an isolate to fail-parse it.
    final treeMaybe =
        _looksLikeJson(rawBody) && !isResponseBodyPlaceholder(rawBody);
    if (_mode == _BodyMode.tree && treeMaybe) {
      // Refresh the visible tree independently of PRETTY's background work.
      // Small responses update on the first frame. Larger ones keep the
      // filter mounted while decoding and hide the obsolete rows.
      unawaited(_decodeForTree(rawBody));
    } else if (_mode != _BodyMode.tree) {
      // Lazy until the user chooses TREE. Invalidate any previous decode
      // before the toggle can be pressed during formatting.
      _clearTreeState();
      _treeAvailable = treeMaybe;
    }
    final text = switch (rawBody) {
      kResponseBodyTooLargePlaceholder => _strings!.bodyNotSaved,
      kHistoryBodyNotKeptPlaceholder => _strings!.bodyNotInHistory,
      _ when _mode == _BodyMode.raw => rawBody ?? '',
      _ => await JsonUtils.prettify(rawBody),
    };
    // Only apply if no newer sync was started and we're still mounted.
    if (!mounted || syncId != _pendingSyncId) return;
    // Formatting can expand a compact response beyond the editor's budget.
    // Apply the cap to the OUTPUT too, not only to the incoming body.
    if (!canHighlightBody(text.length)) {
      setState(() {
        _largeBody = rawBody;
        _formattedLargeBody = text;
        _formatting = false;
        _showFullPreview = true;
        _highlightingOptedIn = false;
        _clearTreeState();
      });
      _pendingCopyBody = null;
      return;
    }
    await replaceCodeText(
      widget.responseController,
      text,
      isCurrent: () => mounted && syncId == _pendingSyncId,
    );
    if (!mounted || syncId != _pendingSyncId) return;
    _pendingCopyBody = null;
    // re_editor rescans on line replacement, but leaves old results in
    // place until its worker returns. Avoid navigating into the old body.
    final find = _editorFindController.value;
    if (find != null &&
        find.result != null &&
        !find.result!.codeLines.equals(widget.responseController.codeLines)) {
      _editorFindController.value = find.copyWith(
        result: null,
        searching: true,
      );
    }
    setState(() {
      _largeBody = null;
      _formattedLargeBody = null;
      _formatting = false;
      _showFullPreview = false;
      _highlightingOptedIn = false;
      _findActive = false;
      if (!treeMaybe) _clearTreeState();
    });
  }

  /// Cheap shape probe — a JSON object/array body starts with `{`/`[`. Used to
  /// enable TREE optimistically without paying a full decode on arrival.
  static bool _looksLikeJson(String? body) {
    if (body == null) return false;
    final t = body.trimLeft();
    return t.startsWith('{') || t.startsWith('[');
  }

  /// Decodes the current body for the tree, lazily and off the UI isolate for
  /// large bodies. On a parse miss (or a JSON scalar), disables TREE and falls
  /// back to PRETTY. Guarded by [_pendingSyncId] so a newer body wins.
  Future<void> _decodeForTree(String? body) async {
    if (body == null || isResponseBodyPlaceholder(body)) {
      setState(_clearTreeState);
      return;
    }
    final syncId = _pendingSyncId;
    setState(() => _treeDecoding = true);
    final decoded = body.length > kTreeInlineDecodeLimit
        ? await compute(JsonPath.tryDecode, body)
        : JsonPath.tryDecode(body);
    if (!mounted || syncId != _pendingSyncId || _mode != _BodyMode.tree) return;
    final treeOk = decoded is Map || decoded is List;
    setState(() {
      _treeDecoding = false;
      if (treeOk) {
        _decoded = decoded;
        _treeSource = body;
      } else {
        _clearTreeState();
      }
    });
    if (!treeOk) showAppSnackBar(context, context.l10n.invalidTree);
  }

  /// Resets tree state (large mode has no tree).
  void _clearTreeState() {
    _decoded = null;
    _treeSource = null;
    _treeAvailable = false;
    _treeDecoding = false;
    if (_mode == _BodyMode.tree) _mode = _BodyMode.pretty;
  }

  void _setMode(_BodyMode mode) {
    if (_mode == mode) return;
    setState(() => _mode = mode);
    final body = context
        .read<TabsBloc>()
        .state
        .tabs
        .byId(widget.tabId)
        ?.response
        ?.body;
    if (mode == _BodyMode.tree) {
      // Lazy: decode only now, and only if not already decoded/in-flight.
      if (_decoded == null && !_treeDecoding) unawaited(_decodeForTree(body));
    } else {
      // Switching the editor's pretty/raw rendering needs a re-sync.
      unawaited(_syncBody(body));
    }
  }

  Future<void> _prettifyAndOptIn() async {
    final body = _largeBody;
    if (body == null || _formatting) return;
    await _formatLargeBody(body, ++_pendingSyncId);
  }

  Future<void> _formatLargeBody(String body, int syncId) async {
    setState(() => _formatting = true);
    final prettified = await JsonUtils.prettify(body);
    if (!mounted || syncId != _pendingSyncId) return;
    final useEditor = canHighlightBody(prettified.length);
    if (useEditor) {
      await replaceCodeText(
        widget.responseController,
        prettified,
        isCurrent: () => mounted && syncId == _pendingSyncId,
      );
      if (!mounted || syncId != _pendingSyncId) return;
    }
    setState(() {
      _formatting = false;
      _highlightingOptedIn = useEditor;
      _formattedLargeBody = useEditor ? null : prettified;
      _showFullPreview = true;
      if (useEditor) _findActive = false;
    });
  }

  /// C1 dispatch: routes the toolbar find button to the affordance matching
  /// the current view — the windowed large-body find, the TREE filter box,
  /// or the editor's CodeFindPanel (PRETTY/RAW/opted-in large).
  void _onFindPressed() {
    if (_largeBody != null && !_highlightingOptedIn) {
      setState(() => _findActive = true);
      return;
    }
    if (_mode == _BodyMode.tree) {
      _treeFilterFocusNode.requestFocus();
      return;
    }
    _editorFindController.findMode();
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocListener(
      listeners: [
        BlocListener<TabsBloc, TabsState>(
          listenWhen: (prev, next) {
            final prevTab = prev.tabs.byId(widget.tabId);
            final nextTab = next.tabs.byId(widget.tabId);
            return nextTab?.response?.statusCode != 0 &&
                prevTab?.response?.body != nextTab?.response?.body;
          },
          listener: (context, state) {
            final tab = state.tabs.byId(widget.tabId);
            unawaited(_syncBody(tab?.response?.body));
          },
        ),
        // Re-render the current body when the user flips the prettify-large
        // setting, so the change is visible without re-sending.
        BlocListener<SettingsBloc, SettingsState>(
          listenWhen: (prev, next) =>
              prev.settings.alwaysPrettifyLargeResponses !=
              next.settings.alwaysPrettifyLargeResponses,
          listener: (context, state) {
            final body = context
                .read<TabsBloc>()
                .state
                .tabs
                .byId(widget.tabId)
                ?.response
                ?.body;
            unawaited(_syncBody(body));
          },
        ),
      ],
      child: _largeBody != null ? _buildLargeMode() : _buildSmallMode(),
    );
  }

  /// Full displayed text for Copy/Save: raw before prettify, formatted after,
  /// independent of the shortened preview and syntax-highlighting mode.
  String _copyableText() =>
      _pendingCopyBody ??
      (_largeBody != null && !_highlightingOptedIn
          ? (_formattedLargeBody ?? _largeBody!)
          : widget.responseController.text);

  /// Sub-threshold view: a Pretty/Raw/Tree toggle (+ copy) above the body.
  Widget _buildSmallMode() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // PRETTY/RAW/TREE toggle (left) + the copy/save/compare cluster
        // (right). A Wrap keeps them side by side while the pane is wide
        // enough, and drops the cluster onto a second line the moment the two
        // would collide — so dragging the splitter narrow degrades gracefully
        // instead of throwing a RenderFlex overflow. spaceBetween pins the
        // toggle left and the cluster right on the one-line layout; both
        // children also reflow internally (see _BodyModeToggle and
        // ResponseBodyControls) so neither overflows in an extremely narrow
        // pane.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _BodyModeToggle(
              mode: _mode,
              treeEnabled: _treeAvailable,
              onChanged: _setMode,
            ),
            ResponseBodyControls(
              tabId: widget.tabId,
              getCopyableText: _copyableText,
              onFind: _onFindPressed,
              // Text modes only — TREE has no wrapping concept.
              wordWrap: _mode == _BodyMode.tree ? null : _effectiveWordWrap,
              onToggleWordWrap: _mode == _BodyMode.tree
                  ? null
                  : _toggleWordWrap,
            ),
          ],
        ),
        Expanded(
          child: _mode == _BodyMode.tree
              ? (_decoded != null
                    ? JsonTreeView(
                        data: _decoded,
                        source: _treeSource,
                        pending:
                            _treeDecoding ||
                            (_pendingCopyBody != null &&
                                !identical(_pendingCopyBody, _treeSource)),
                        filterFocusNode: _treeFilterFocusNode,
                      )
                    : const Center(child: CircularProgressIndicator()))
              : _buildEditorMode(),
        ),
      ],
    );
  }

  Widget _buildEditorMode() {
    return SizedBox(
      width: double.infinity,
      child: JsonCodeEditor(
        controller: widget.responseController,
        readOnly: true,
        wordWrap: _effectiveWordWrap,
        findController: _editorFindController,
      ),
    );
  }

  Widget _buildLargeMode() {
    final body = _formattedLargeBody ?? _largeBody!;
    final displayText = _showFullPreview
        ? body
        : body.substring(0, body.length.clamp(0, kLargeResponsePreviewChars));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ResponseLargeBodyView(
          body: body,
          showFullPreview: _showFullPreview,
          highlightingOptedIn: _highlightingOptedIn,
          formatted: _formattedLargeBody != null,
          formatting: _formatting,
          onPrettifyAndOptIn: _prettifyAndOptIn,
          onShowFull: () => setState(() => _showFullPreview = true),
          controls: ResponseBodyControls(
            tabId: widget.tabId,
            getCopyableText: _copyableText,
            onFind: _onFindPressed,
            wordWrap: _highlightingOptedIn ? _effectiveWordWrap : null,
            onToggleWordWrap: _highlightingOptedIn ? _toggleWordWrap : null,
          ),
        ),
        // Body — editor when opted-in, plain text otherwise. Kept here so the
        // editor widget occupies the same Column.children[1] position in both
        // small and large mode, preventing re_editor state teardown on switch.
        Expanded(
          child: _highlightingOptedIn
              ? _buildEditorMode()
              : (_findActive
                    ? LargeBodyFindView(
                        body: body,
                        fallback: _buildPlainTextView(displayText),
                        onClose: () => setState(() => _findActive = false),
                      )
                    : _buildPlainTextView(displayText)),
        ),
      ],
    );
  }

  /// The normal large-mode plain-text view (preview or SHOW FULL). Also the
  /// windowed find's fallback while the query is empty/matchless.
  Widget _buildPlainTextView(String displayText) =>
      LargeResponseTextView(text: displayText);
}

class _BodyModeToggle extends StatelessWidget {
  const new({
    required this.mode,
    required this.treeEnabled,
    required this.onChanged,
  });
  final _BodyMode mode;
  final bool treeEnabled;
  final ValueChanged<_BodyMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: layout.controlSpacing,
        vertical: layout.inputPaddingVertical,
      ),
      child: Material(
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(context.appShape.buttonRadius),
        child: Padding(
          padding: EdgeInsets.all(layout.tabSpacing / 2),
          // Segments reflow when the response pane is very narrow.
          child: Wrap(
            spacing: layout.tabSpacing / 2,
            runSpacing: layout.tabSpacing / 2,
            children: [
              _seg(context, _BodyMode.pretty, context.l10n.pretty),
              _seg(context, _BodyMode.raw, context.l10n.raw),
              _seg(context, _BodyMode.tree, context.l10n.tree),
            ],
          ),
        ),
      ),
    );
  }

  Widget _seg(BuildContext context, _BodyMode target, String label) {
    final active = target == mode;
    final enabled = target != _BodyMode.tree || treeEnabled;
    final colors = Theme.of(context).colorScheme;
    final layout = context.appLayout;
    final segment = Semantics(
      selected: active,
      child: TextButton(
        key: ValueKey('body_toggle_${target.name.toUpperCase()}'),
        onPressed: enabled ? () => onChanged(target) : null,
        style: TextButton.styleFrom(
          textStyle: Theme.of(context).textTheme.bodyMedium,
          minimumSize: Size.square(context.touchTargetMin),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
          backgroundColor: active ? colors.primary : Colors.transparent,
          foregroundColor: active ? colors.onPrimary : colors.onSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(context.appShape.buttonRadius),
          ),
          padding: EdgeInsets.symmetric(horizontal: layout.tabSpacing),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: layout.fontSizeSmall,
            fontWeight: context.appTypography.titleWeight,
          ),
        ),
      ),
    );
    return enabled
        ? segment
        : Tooltip(message: context.l10n.treeHint, child: segment);
  }
}
