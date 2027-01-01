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
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/utils/json_path.dart';
import 'package:getman/core/utils/json_utils.dart';
import 'package:getman/core/utils/large_response_text.dart';
import 'package:getman/core/utils/response_media.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/code_text_loader.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_find_controller.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_lines.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/live_tabs_builder.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_tree_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/large_body_find_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/large_response_text_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_action_target.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_controls.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_failure_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_feedback.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_large_body_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_reading_position.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/response_media_panel.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

/// How the response body is displayed in the sub-threshold path.
enum _BodyMode { pretty, raw, tree }

// One sub-threshold response per mounted viewer. The lazy futures also
// share work already in flight when switching modes. Keep original lexemes
// for PRETTY and RAW, never round-trip them through the decoded tree.
class _ResponseDocument {
  new(this.source);

  final String source;
  late final Future<String> pretty = JsonUtils.prettify(source);
  late final Future<Object?> tree = compute(JsonPath.tryDecode, source);
  Future<CodeLines>? _rawLines;
  Future<CodeLines>? _prettyLines;

  // re_editor folds are copy-on-write. Cache the immutable input pages,
  // never the controller's selection or its folded view.
  Future<CodeLines> index(String text) {
    if (identical(text, source)) return _rawLines ??= indexCodeLines(text);
    return _prettyLines ??= indexCodeLines(text);
  }
}

bool _showsMedia(HttpRequestTabEntity? tab) {
  final response = tab?.response;
  return response != null &&
      response.mediaForDisplay(fallbackUrl: tab?.config.url).kind !=
          ResponseMediaKind.textual;
}

/// BODY tab: thin dispatcher. Routes non-textual responses to
/// [ResponseMediaPanel] and textual responses to [_TextualResponseBody].
class ResponseBodyView extends StatelessWidget {
  const new({required this.tabId, required this.responseController, super.key});
  final String tabId;
  final CodeLineEditingController responseController;

  @override
  Widget build(BuildContext context) {
    return LiveTabsBuilder(
      buildWhen: (prev, next) {
        final before = prev.tabs.byId(tabId);
        final after = next.tabs.byId(tabId);
        // Even text-identical results have different reading positions.
        // The sync listener below still shares work for unchanged text.
        return prev.openings[tabId] != next.openings[tabId] ||
            !identical(before?.response, after?.response) ||
            before?.viewedHistoryEntryId != after?.viewedHistoryEntryId ||
            (after?.response?.statusCode == 0 &&
                before?.networkFailure != after?.networkFailure);
      },
      builder: (context, state) {
        final tab = state.tabs.byId(tabId);
        if (tab?.displayedFailure case final type?) {
          return _WithoutEditor(
            controller: responseController,
            child: ResponseFailureView(tabId: tabId, type: type),
          );
        }
        if (_showsMedia(tab)) {
          return _WithoutEditor(
            controller: responseController,
            child: ResponseMediaPanel(tabId: tabId),
          );
        }
        final target = responseActionTarget(state, tabId);
        return _TextualResponseBody(
          key: ValueKey((tabId, target.opening)),
          reading: ResponseReadingPosition.of(target),
          tabId: tabId,
          response: tab?.response,
          responseController: responseController,
        );
      },
    );
  }
}

/// The tab owns its editor controller even while showing a different viewer.
/// Drop the old lines only after re_editor detaches its cursor listeners.
class _WithoutEditor extends StatefulWidget {
  new({required this.controller, required this.child})
    : super(key: ObjectKey(controller));

  final CodeLineEditingController controller;
  final Widget child;

  @override
  State<_WithoutEditor> createState() => _WithoutEditorState();
}

class _WithoutEditorState extends State<_WithoutEditor> {
  @override
  void initState() {
    super.initState();
    final controller = widget.controller;
    final pages = controller.codeLines;
    if (pages.length == 1 && pages[0].length == 0 && !pages[0].chunkParent) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(controller.codeLines, pages)) return;
      installReadOnlyDocument(
        controller,
        CodeLineEditingValue(codeLines: ''.codeLines),
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// BODY tab: renders the response body for textual responses. Sub-threshold
/// bodies go through a Pretty/Raw/Tree toggle (the JSON editor or a collapsible
/// tree); bodies over [kLargeResponseViewerChars] fall back to a plain-text
/// viewer (unless the user opts into highlighting). TREE is only offered for
/// JSON object/array bodies under the large threshold.
class _TextualResponseBody extends StatefulWidget {
  const new({
    required this.tabId,
    required this.response,
    required this.reading,
    required this.responseController,
    super.key,
  });
  final String tabId;
  final HttpResponseEntity? response;
  final ResponseReadingPosition? reading;
  final CodeLineEditingController responseController;

  @override
  State<_TextualResponseBody> createState() => _TextualResponseBodyState();
}

class _TextualResponseBodyState extends State<_TextualResponseBody> {
  int _pendingSyncId = 0;
  _ResponseDocument? _document;

  // Copy/Save must use the current response while its formatting isolate runs,
  // not the empty editor or the formatted contents of a previous response.
  String? _pendingCopyBody;
  String? _bodyNotice;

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
  // The virtualized viewer and a freshly restored tree can provide toolbar
  // text without an editor. Unchanged large results reuse the source for
  // exact CRLF. Changed highlighted results live only in the editor.
  String? _viewerOutput;
  // Reparent the same virtualized list when search opens or closes. Use a
  // fresh key for a new body even if its truncated prefix is identical.
  late GlobalKey _previewKey;
  bool _formatting = false;
  String? _shortPreview;
  LargeBodyMode _largeMode = LargeBodyMode.plain;
  bool get _highlightingOptedIn => _largeMode == LargeBodyMode.highlighted;

  // C4: per-tab session word-wrap override. null = mode default (wrap ON for
  // normal responses, OFF for the opted-in large editor — today's forced
  // behavior). A mounted viewer keeps this choice on resend. On remount,
  // only the original response may restore its reading position and wrap.
  bool? _wordWrapOverride;

  bool get _effectiveWordWrap => _wordWrapOverride ?? !_highlightingOptedIn;

  void _toggleWordWrap() {
    setState(() => _wordWrapOverride = !_effectiveWordWrap);
  }

  // C1 find-everywhere state. _editorFindController drives the editor's
  // CodeFindPanel (PRETTY/RAW/opted-in large; caller-owned per
  // JsonCodeEditor's contract — dispose it here). _treeFilterFocusNode is
  // handed to JsonTreeView so the find button can focus the C2 filter.
  late IndexedCodeFindController _editorFindController;
  final _editorScroll = CodeScrollController();
  final FocusNode _treeFilterFocusNode = FocusNode();
  ResponseTreePosition? _treePosition;

  @override
  void initState() {
    super.initState();
    final saved = widget.reading?.body;
    _treePosition = widget.reading?.tree;
    if (_treePosition != null) {
      _mode = _BodyMode.tree;
    } else if (saved != null) {
      _mode = saved.raw ? _BodyMode.raw : _BodyMode.pretty;
      _wordWrapOverride = saved.wrap;
    }
    _editorFindController = IndexedCodeFindController(
      widget.responseController,
      resume: widget.reading?.find,
    );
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
    // Only explanatory notices depend on locale. Keep any selection in
    // an actual response, even one whose text resembles a storage marker.
    if (firstBuild || _bodyNotice != null) {
      unawaited(_syncBody(tab?.response));
    }
  }

  @override
  void didUpdateWidget(covariant _TextualResponseBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.responseController != widget.responseController) {
      _editorFindController.dispose();
      _editorFindController = IndexedCodeFindController(
        widget.responseController,
      );
      final tab = context.read<TabsBloc>().state.tabs.byId(widget.tabId);
      unawaited(_syncBody(tab?.response));
    }
  }

  @override
  void deactivate() {
    // Read before the editor detaches its scroll positions. A replacement
    // in flight may still have an older result in the controller.
    final reading = widget.reading;
    // The tree samples its visible rows in its own deactivate below ours.
    reading?.tree = _mode == _BodyMode.tree ? _treePosition : null;
    if (reading != null &&
        _pendingCopyBody == null &&
        _largeBody == null &&
        _bodyNotice == null &&
        _mode != _BodyMode.tree) {
      double offset(ScrollController scroll) =>
          scroll.hasClients ? scroll.offset : 0;
      reading.body = (
        raw: _mode == _BodyMode.raw,
        wrap: _wordWrapOverride,
        selection: widget.responseController.unfoldLineSelection,
        top: offset(_editorScroll.verticalScroller),
        left: offset(_editorScroll.horizontalScroller),
      );
    }
    super.deactivate();
  }

  void _resumeReading(ResponseTextPosition saved, int syncId) {
    final controller = widget.responseController;
    final lines = controller.codeLines;
    final selection = saved.selection;
    bool valid(int index, int offset) =>
        index >= 0 &&
        index < lines.length &&
        offset >= 0 &&
        offset <= lines[index].length;
    if (!valid(selection.baseIndex, selection.baseOffset) ||
        !valid(selection.extentIndex, selection.extentOffset)) {
      return;
    }
    controller.selection = selection;
    // The first layout can still show the empty preparation placeholder.
    // Wait for the real document's extents, and let new input win.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          syncId != _pendingSyncId ||
          _mode == _BodyMode.tree ||
          widget.reading?.body != saved ||
          controller.selection != selection) {
        return;
      }
      void restore(ScrollController axis, double offset) {
        if (!axis.hasClients || !axis.position.hasContentDimensions) return;
        final position = axis.position;
        final target = offset.clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        if (position.pixels != target) axis.jumpTo(target);
      }

      restore(_editorScroll.verticalScroller, saved.top);
      restore(_editorScroll.horizontalScroller, saved.left);
    });
  }

  @override
  void dispose() {
    // Snippet pages publish their final scroll offset during deactivation.
    widget.reading?.find = _editorFindController.reading;
    _editorFindController.dispose();
    _editorScroll.verticalScroller.dispose();
    _editorScroll.horizontalScroller.dispose();
    _editorScroll.dispose();
    _treeFilterFocusNode.dispose();
    super.dispose();
  }

  Future<void> _syncBody(HttpResponseEntity? response) async {
    final syncId = ++_pendingSyncId;
    final resumingTree = syncId == 1 && _mode == _BodyMode.tree;
    final saved =
        !resumingTree && syncId == 1 && identical(response, widget.response)
        ? widget.reading?.body
        : null;
    final rawBody = response?.body;
    final notice = _bodyNotice = omittedBodyNotice(_strings!, response);
    _pendingCopyBody = rawBody ?? '';

    if (notice == null &&
        rawBody != null &&
        rawBody.length > kLargeResponseViewerChars) {
      _document = null;
      // Even the first frame uses bounded text layout for a large response.
      // Wait for the outgoing editor to detach its listeners before
      // releasing its pages, including the previous read-only revision.
      _editorFindController.showPreview(focus: false, resume: syncId == 1);
      setState(() {
        _previewKey = GlobalKey();
        _largeBody = rawBody;
        _viewerOutput = rawBody;
        _formatting = false;
        _shortPreview = responseTextPreview(rawBody);
        _largeMode = LargeBodyMode.plain;
        _clearTreeState();
      });
      // The large-body path already exposes its current raw/formatted cache.
      _pendingCopyBody = null;
      if (context
          .read<SettingsBloc>()
          .state
          .settings
          .alwaysPrettifyLargeResponses) {
        await _formatLargeBody(rawBody, syncId);
      }
      return;
    }

    // Normal path — prettify (or pass through verbatim in raw mode), then load
    // into the editor. The over-1-MB sentinel is known non-JSON, so render it
    // as plain text rather than spawning an isolate to fail-parse it.
    final previous = _document;
    final document = previous != null && identical(previous.source, rawBody)
        ? previous
        : _ResponseDocument(rawBody ?? '');
    _document = document;
    final treeMaybe =
        notice == null &&
        _looksLikeJson(rawBody) &&
        !isResponseBodyPlaceholder(rawBody);
    // Retire the previous preview and its selection before any await. The
    // retained editor may still hold an even older document.
    _editorFindController.showPreview(focus: false, resume: syncId == 1);
    _largeBody = null;
    _viewerOutput = null;
    _formatting = false;
    _shortPreview = null;
    _largeMode = LargeBodyMode.plain;
    Future<void>? restoring;
    if (_mode == _BodyMode.tree && treeMaybe) {
      _treeAvailable = true;
      if (!resumingTree) _treePosition = ResponseTreePosition();
      // Refresh the visible tree independently of PRETTY's background work.
      // Small responses update on the first frame. Larger ones keep the
      // filter mounted while decoding and hide the obsolete rows.
      final decode = _decodeForTree(document);
      if (resumingTree && widget.responseController.isEmpty) {
        restoring = decode;
      } else {
        unawaited(decode);
      }
    } else if (_mode != _BodyMode.tree) {
      // Lazy until the user chooses TREE. Invalidate any previous decode
      // before the toggle can be pressed during formatting.
      if (!identical(_treeSource, rawBody)) _clearTreeState();
      _treeAvailable = treeMaybe;
    }
    final text =
        notice ??
        (_mode == _BodyMode.raw ? rawBody ?? '' : await document.pretty);
    // Only apply if no newer sync was started and we're still mounted.
    if (!mounted || syncId != _pendingSyncId) return;
    // Formatting can expand a compact response beyond the editor's budget.
    // Apply the cap to the OUTPUT too, not only to the incoming body.
    if (!canHighlightBody(text.length)) {
      // This viewer has no editor or TREE to return to. Release their pages
      // and any decoded graph while keeping the full text for Copy and Save.
      _document = null;
      setState(() {
        _previewKey = GlobalKey();
        _largeBody = rawBody;
        _viewerOutput = text;
        _formatting = false;
        _largeMode = LargeBodyMode.formatted;
        _clearTreeState();
      });
      _pendingCopyBody = null;
      return;
    }
    if (restoring != null) {
      // Only a successful restore can skip the hidden editor. An invalid
      // tree needs PRETTY, and a mode change or resend owns its own sync.
      await restoring;
      if (!mounted || syncId != _pendingSyncId) return;
      if (_mode == _BodyMode.tree) {
        _viewerOutput = _treeCopyText(text);
        _pendingCopyBody = null;
        return;
      }
    }
    await replaceCodeText(
      widget.responseController,
      text,
      isCurrent: () => mounted && syncId == _pendingSyncId,
      recordUndo: false,
      prepare: document.index,
    );
    if (!mounted || syncId != _pendingSyncId) return;
    _pendingCopyBody = null;
    if (saved != null && widget.reading?.body == saved) {
      _resumeReading(saved, syncId);
    }
    // A caller-supplied controller may already hold pages. Refresh those
    // without reactivating its hidden query while the tree is visible.
    if (!resumingTree || _mode != _BodyMode.tree) {
      _editorFindController.resumeEditor();
    }
    setState(() {
      if (!treeMaybe) _clearTreeState();
    });
  }

  // Match the line endings PRETTY would expose through re_editor, including
  // when the formatter declined the source. Never re-encode a decoded tree.
  String _treeCopyText(String text) {
    final lf = text.contains('\r')
        ? text.replaceAll('\r\n', '\n').replaceAll('\r', '\n')
        : text;
    final separator = widget.responseController.options.lineBreak;
    return separator == TextLineBreak.lf
        ? lf
        : lf.replaceAll('\n', separator.value);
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
  Future<void> _decodeForTree(_ResponseDocument? document) async {
    if (document == null ||
        _bodyNotice != null ||
        isResponseBodyPlaceholder(document.source)) {
      setState(_clearTreeState);
      return;
    }
    final body = document.source;
    final syncId = _pendingSyncId;
    setState(() => _treeDecoding = true);
    final decoded = body.length > kTreeInlineDecodeLimit
        ? await document.tree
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
    final response = context
        .read<TabsBloc>()
        .state
        .tabs
        .byId(widget.tabId)
        ?.response;
    if (mode == _BodyMode.tree) {
      _treePosition = ResponseTreePosition();
      // Lazy: decode only now, and only if not already decoded/in-flight.
      if (_decoded == null && !_treeDecoding) {
        unawaited(_decodeForTree(_document));
      }
    } else {
      // Switching the editor's pretty/raw rendering needs a re-sync.
      unawaited(_syncBody(response));
    }
  }

  Future<void> _prettifyAndOptIn(int syncId) async {
    if (!mounted || syncId != _pendingSyncId) return;
    final body = _largeBody;
    if (body == null || _formatting || _largeMode != LargeBodyMode.plain) {
      return;
    }
    await _formatLargeBody(body, syncId);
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
        recordUndo: false,
      );
      if (!mounted || syncId != _pendingSyncId) return;
    }
    if (useEditor) _editorFindController.resumeEditor();
    // A worker may return an equal string with a different identity. Compare
    // once per completed document, never on a search, resize or theme change.
    final changed = prettified != body;
    setState(() {
      _formatting = false;
      if (useEditor) {
        _largeMode = LargeBodyMode.highlighted;
        _viewerOutput = changed ? null : body;
      } else {
        _largeMode = changed ? LargeBodyMode.formatted : LargeBodyMode.original;
        _viewerOutput = changed ? prettified : body;
      }
      _shortPreview = null;
    });
  }

  /// C1 dispatch: routes the toolbar find button to the affordance matching
  /// the current view — the windowed large-body find, the TREE filter box,
  /// or the editor's CodeFindPanel (PRETTY/RAW/opted-in large).
  void _onFindPressed() {
    if (_mode == _BodyMode.tree) {
      _treeFilterFocusNode.requestFocus();
      return;
    }
    if (_pendingCopyBody != null ||
        (_largeBody != null && !_highlightingOptedIn)) {
      setState(() => _editorFindController.showPreview(focus: true));
      return;
    }
    _editorFindController.findMode();
  }

  // Several history or send results can arrive before the listeners run.
  // Start only the latest document, including while an earlier one prepares.
  void _syncLatestResponse(BuildContext context, TabsState _) {
    final latest = context.read<TabsBloc>().state.tabs.byId(widget.tabId);
    final body = latest?.response?.body;
    if (latest?.response?.statusCode == 0 ||
        _showsMedia(latest) ||
        (identical(body, _largeBody ?? _document?.source) &&
            _bodyNotice == omittedBodyNotice(_strings!, latest?.response))) {
      return;
    }
    unawaited(_syncBody(latest?.response));
  }

  void _syncLargePreference(BuildContext context, SettingsState _) {
    final body = _largeBody;
    if (body == null || body.length <= kLargeResponseViewerChars) return;
    final latest = context.read<TabsBloc>().state.tabs.byId(widget.tabId);
    if (latest?.response?.statusCode == 0 || latest?.response?.body != body) {
      return;
    }
    final settings = context.read<SettingsBloc>().state.settings;
    if (settings.alwaysPrettifyLargeResponses) {
      // Reuse a manual opt-in, even if preparation is still in progress.
      unawaited(_prettifyAndOptIn(_pendingSyncId));
    } else if (_formatting || _largeMode != LargeBodyMode.plain) {
      unawaited(_syncBody(latest?.response));
    }
  }

  @override
  Widget build(BuildContext context) {
    final response = widget.response;
    return MultiBlocListener(
      listeners: [
        BlocListener<TabsBloc, TabsState>(
          listenWhen: (prev, next) {
            final prevTab = prev.tabs.byId(widget.tabId);
            final nextTab = next.tabs.byId(widget.tabId);
            final before = prevTab?.response;
            final after = nextTab?.response;
            return after?.statusCode != 0 &&
                !identical(before, after) &&
                (before?.body != after?.body ||
                    before?.bodyIssue != after?.bodyIssue);
          },
          listener: _syncLatestResponse,
        ),
        // Re-render the current body when the user flips the prettify-large
        // setting, so the change is visible without re-sending.
        BlocListener<SettingsBloc, SettingsState>(
          listenWhen: (prev, next) =>
              prev.settings.alwaysPrettifyLargeResponses !=
              next.settings.alwaysPrettifyLargeResponses,
          listener: _syncLargePreference,
        ),
      ],
      child: _largeBody != null && response != null
          ? _buildLargeMode(response)
          : _buildSmallMode(),
    );
  }

  /// Full displayed text for Copy/Save: raw before prettify, formatted after,
  /// independent of the shortened preview and syntax-highlighting mode.
  String _copyableText() {
    if (!mounted || _bodyNotice != null) return '';
    final pending = _pendingCopyBody;
    if (pending != null) return pending;
    final displayed = _viewerOutput;
    if (displayed != null) return displayed;
    // The editor normalizes line endings for layout. RAW export must retain
    // even mixed CR, CRLF and LF separators and a final line break.
    final raw = _document?.source;
    if (_mode == _BodyMode.raw && raw != null) return raw;
    return widget.responseController.text;
  }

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
                        reading: _treePosition,
                      )
                    : const Center(child: CircularProgressIndicator()))
              : _buildEditorMode(),
        ),
      ],
    );
  }

  Widget _buildEditorMode() {
    Widget? preparing;
    if (_pendingCopyBody case final pending?) {
      // Match TREE's threshold so quick replacements don't flash a spinner.
      preparing = pending.length > kTreeInlineDecodeLimit
          ? const Center(child: CircularProgressIndicator())
          : ColoredBox(color: context.appPalette.codeBackground);
      // Keep an open query editable without searching or exposing an
      // obsolete selection until the current document is installed.
      if (_editorFindController.value != null) {
        return _withPreviewFind('', preparing);
      }
    }
    // Keep re_editor mounted through selection and cursor callbacks but
    // make its old document inaccessible until replacement completes.
    return Stack(
      fit: StackFit.expand,
      children: [
        Visibility(
          visible: preparing == null,
          maintainState: true,
          child: JsonCodeEditor(
            controller: widget.responseController,
            readOnly: true,
            autofocus: widget.reading?.body == null,
            readOnlyLabel: context.l10n.body,
            scrollController: _editorScroll,
            wordWrap: _effectiveWordWrap,
            findController: _editorFindController,
          ),
        ),
        ?preparing,
      ],
    );
  }

  Widget _buildLargeMode(HttpResponseEntity response) {
    final syncId = _pendingSyncId;
    final body = _viewerOutput ?? _largeBody!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ResponseLargeBodyView(
          key: ValueKey(syncId),
          response: response,
          showFullPreview: _shortPreview == null,
          mode: _largeMode,
          formatting: _formatting,
          onPrettifyAndOptIn: () => _prettifyAndOptIn(syncId),
          onShowFull: () {
            if (!mounted || syncId != _pendingSyncId) return;
            setState(() => _shortPreview = null);
          },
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
              : _WithoutEditor(
                  controller: widget.responseController,
                  child: _withPreviewFind(
                    body,
                    LargeResponseTextView(
                      key: _previewKey,
                      text: _shortPreview ?? body,
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _withPreviewFind(String body, Widget fallback) =>
      _editorFindController.value == null
      ? fallback
      : LargeBodyFindView(
          key: ObjectKey(_editorFindController),
          finder: _editorFindController,
          body: body,
          fallback: fallback,
          onClose: () => setState(_editorFindController.close),
        );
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
