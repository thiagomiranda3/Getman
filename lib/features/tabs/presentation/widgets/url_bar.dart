// The URL input row of a request tab: request-kind/method selector +
// {{variable}}-highlighted URL field with autocomplete ({{var}} names plus
// B4 URL suggestions merged from history + saved collection requests;
// selecting a URL replaces the whole field) + code-export/revert/save
// buttons + SEND/CANCEL (or CONNECT for WS/SSE/MCP). Plain Enter in the
// focused URL field sends too (HTTP only). Resolves env vars via
// RequestVariableResolver/ActiveEnvironmentHelper at press time, not build
// time. Wide layout only: RevertTabButton (A4) sits beside the save button
// for dirty linked tabs; compact/narrow layouts cover revert via the
// tab-chip context menu instead (see url_overflow_menu.dart).
//
// Sync external changes via _setControllerPreservingEnd. Plain paste
// replaces just the selection. Structured paste routes via smartPaste.
// Typing/pasting a URL starting with `curl ` is parsed as a full request
// spec (CurlUtils.parse) and applied as a single UpdateTab, with the body
// then prettified off-thread. buildWhen excludes url/body edits (perf), so
// every dispatch (send, code-export, curl-parse) re-reads the live tab
// instead of trusting the builder's snapshot.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/navigation/url_focus_registry.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/widgets/variable_autocomplete.dart';
import 'package:getman/core/ui/widgets/variable_highlight_controller.dart';
import 'package:getman/core/ui/widgets/variable_hover_popover.dart';
import 'package:getman/core/utils/curl_utils.dart';
import 'package:getman/core/utils/json_utils.dart';
import 'package:getman/core/utils/request_variable_resolver.dart';
import 'package:getman/core/utils/url_suggestion_source.dart';
import 'package:getman/core/utils/variable_resolution_helper.dart';
import 'package:getman/core/utils/variable_suggestions.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/developer_toolbox/presentation/contextual_toolbox.dart';
import 'package:getman/features/environments/domain/logic/active_environment_helper.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/mcp/presentation/widgets/mcp_connect_button.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/code_export_dialog.dart';
import 'package:getman/features/tabs/presentation/widgets/realtime_button.dart';
import 'package:getman/features/tabs/presentation/widgets/request_kind_method_selector.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/features/tabs/presentation/widgets/revert_tab_button.dart';
import 'package:getman/features/tabs/presentation/widgets/smart_paste_action.dart';
import 'package:getman/features/tabs/presentation/widgets/unresolved_vars_chip.dart';
import 'package:getman/features/tabs/presentation/widgets/url_overflow_menu.dart';
import 'package:getman/l10n/l10n.dart';

void _setControllerPreservingEnd(
  TextEditingController controller,
  String text,
) {
  if (controller.text == text) return;
  controller.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );
}

class UrlBar extends StatefulWidget {
  const UrlBar({required this.tabId, required this.onSave, super.key});
  final String tabId;
  final VoidCallback onSave;

  @override
  State<UrlBar> createState() => _UrlBarState();
}

class _UrlBarState extends State<UrlBar> {
  late final VariableHighlightController _urlController;
  final VariableHoverController _hoverController = VariableHoverController();
  late final FocusNode _urlFocusNode;
  UrlFocusRegistry? _focusRegistry;

  @override
  void initState() {
    super.initState();
    // Token colors come from AppPalette in didChangeDependencies — never
    // hardcode them here (docs/architecture/environments-and-chaining.md).
    _urlController = VariableHighlightController()
      ..onVariableEnter = _showVariablePopover
      ..onVariableExit = _hoverController.scheduleHide;
    // Register this tab's URL field so the Cmd/Ctrl+L shortcut can focus it.
    _urlFocusNode = FocusNode(debugLabel: 'url_${widget.tabId}');
    _focusRegistry = context.read<UrlFocusRegistry>()
      ..register(widget.tabId, _urlFocusNode);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tab = context.read<TabsBloc>().state.tabs.byId(widget.tabId);
    if (tab != null) {
      _setControllerPreservingEnd(_urlController, tab.config.url);
    }
    _syncHighlight(context);
  }

  void _syncHighlight(BuildContext context) {
    final palette = context.appPalette;
    _urlController
      ..updateColors(
        resolved: palette.variableResolved,
        unresolved: palette.variableUnresolved,
      )
      ..updateVariables(_activeVariables(context));
  }

  Map<String, String> _activeVariables(BuildContext context) {
    final envState = context.read<EnvironmentsBloc>().state;
    final settings = context.read<SettingsBloc>().state.settings;
    final collections = context.read<CollectionsBloc>().state.collections;
    final tab = context.read<TabsBloc>().state.tabs.byId(widget.tabId);
    return RequestVariableResolver.variablesFor(
      environments: envState.environments,
      activeEnvironmentId: settings.activeEnvironmentId,
      collections: collections,
      collectionNodeId: tab?.variableNodeId,
    );
  }

  /// Builds the SEND event carrying both the resolved env vars and the
  /// user's response-history settings (the bloc holds no settings reference).
  SendRequest _sendEvent(BuildContext context, String tabId) {
    final settings = context.read<SettingsBloc>().state.settings;
    return SendRequest(
      tabId: tabId,
      variables: RequestVariableResolver.snapshotFor(
        environments: context.read<EnvironmentsBloc>().state.environments,
        activeEnvironmentId: settings.activeEnvironmentId,
        collections: context.read<CollectionsBloc>().state.collections,
        collectionNodeId: context
            .read<TabsBloc>()
            .state
            .tabs
            .byId(tabId)
            ?.variableNodeId,
      ),
      responseHistoryLimit: settings.responseHistoryLimit,
      saveLargeResponsesInHistory: settings.saveLargeResponsesInHistory,
    );
  }

  // Gathers the layered variable context (env + collection) from live bloc
  // state at call time. Used by both _showVariablePopover and _urlSuggestions
  // so neither duplicates the bloc reads.
  ({
    Map<String, String> envVars,
    Set<String> envSecrets,
    String? envName,
    Map<String, String> collectionVars,
    Set<String> collectionSecrets,
  })
  _layeredContext() {
    final envState = context.read<EnvironmentsBloc>().state;
    final settings = context.read<SettingsBloc>().state.settings;
    final env = ActiveEnvironmentHelper.activeEnvironment(
      envState.environments,
      settings.activeEnvironmentId,
    );
    final tab = context.read<TabsBloc>().state.tabs.byId(widget.tabId);
    final collected = tab?.variableNodeId == null
        ? (variables: const <String, String>{}, secretKeys: const <String>{})
        : CollectionsTreeHelper.collectVariables(
            context.read<CollectionsBloc>().state.collections,
            tab!.variableNodeId!,
          );
    return (
      envVars: env?.variables ?? const {},
      envSecrets: env?.secretKeys ?? const {},
      envName: env?.name,
      collectionVars: collected.variables,
      collectionSecrets: collected.secretKeys,
    );
  }

  List<VariableSuggestion> _urlSuggestions(String query) {
    final ctx = _layeredContext();
    return buildVariableSuggestions(
      query: query,
      userVariableNames: <String>{
        ...ctx.envVars.keys,
        ...ctx.collectionVars.keys,
      },
      classify: (name) => VariableResolutionHelper.classifyLayered(
        name: name,
        collectionVariables: ctx.collectionVars,
        collectionSecrets: ctx.collectionSecrets,
        environmentVariables: ctx.envVars,
        environmentSecrets: ctx.envSecrets,
        environmentName: ctx.envName,
      ),
    );
  }

  // B4: collection request URLs for the URL-suggestion mode, recomputed only
  // when the CollectionsState instance changes (identity check —
  // state.configById is memoized per instance, so a recompute is one flat
  // map walk per tree change, not per keystroke).
  CollectionsState? _collectionUrlsSource;
  List<String> _cachedCollectionUrls = const [];

  List<String> _collectionRequestUrls() {
    final s = context.read<CollectionsBloc>().state;
    if (!identical(s, _collectionUrlsSource)) {
      _collectionUrlsSource = s;
      _cachedCollectionUrls = [
        for (final config in s.configById.values)
          if (config.url.trim().isNotEmpty) config.url,
      ];
    }
    return _cachedCollectionUrls;
  }

  /// URL-mode suggestions (B4): history (already newest-first in
  /// HistoryState) merged with saved collection request URLs. Reads live
  /// bloc state at call time, mirroring _layeredContext.
  List<String> _urlSuggestionsFromHistoryAndCollections(String text) {
    final history = context.read<HistoryBloc>().state.history;
    return buildUrlSuggestions(
      query: text,
      historyUrls: [for (final config in history) config.url],
      collectionUrls: _collectionRequestUrls(),
    );
  }

  // Resolves the full active environment (not just its variables, as
  // _activeVariables does) because the popover needs the name + secretKeys to
  // mask secrets and label the source. Both read live bloc state at call time.
  void _showVariablePopover(String name, Offset globalPosition) {
    if (!mounted) return;
    final ctx = _layeredContext();
    final data = VariableResolutionHelper.classifyLayered(
      name: name,
      collectionVariables: ctx.collectionVars,
      collectionSecrets: ctx.collectionSecrets,
      environmentVariables: ctx.envVars,
      environmentSecrets: ctx.envSecrets,
      environmentName: ctx.envName,
    );
    _hoverController.showFor(context, data, globalPosition);
  }

  @override
  void dispose() {
    _focusRegistry?.unregister(widget.tabId, _urlFocusNode);
    _urlFocusNode.dispose();
    _hoverController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocListener(
      listeners: [
        BlocListener<EnvironmentsBloc, EnvironmentsState>(
          listenWhen: (p, n) => p.environments != n.environments,
          listener: (ctx, _) => _syncHighlight(ctx),
        ),
        BlocListener<SettingsBloc, SettingsState>(
          listenWhen: (p, n) =>
              p.settings.activeEnvironmentId != n.settings.activeEnvironmentId,
          listener: (ctx, _) => _syncHighlight(ctx),
        ),
        BlocListener<CollectionsBloc, CollectionsState>(
          listenWhen: (p, n) => p.collections != n.collections,
          listener: (ctx, _) => _syncHighlight(ctx),
        ),
      ],
      child: BlocConsumer<TabsBloc, TabsState>(
        listenWhen: (prev, next) {
          final p = prev.tabs.byId(widget.tabId);
          final n = next.tabs.byId(widget.tabId);
          return p?.config.url != n?.config.url ||
              p?.collectionNodeId != n?.collectionNodeId;
        },
        listener: (context, state) {
          final tab = state.tabs.byId(widget.tabId);
          if (tab == null) return;
          _setControllerPreservingEnd(_urlController, tab.config.url);
          // Save-to-collection links the tab AFTER CollectionsBloc emits, so
          // a folder-defined {{var}} would otherwise stay colored unresolved
          // until an unrelated env/settings/collections change re-syncs it.
          _syncHighlight(context);
        },
        buildWhen: (prev, next) {
          final p = prev.tabs.byId(widget.tabId);
          final n = next.tabs.byId(widget.tabId);
          if (p == null || n == null) return true;
          return p.config.method != n.config.method ||
              p.config.kind != n.config.kind ||
              p.isSending != n.isSending ||
              p.collectionNodeId != n.collectionNodeId;
        },
        builder: (context, state) {
          final tab = state.tabs.byId(widget.tabId);
          if (tab == null) return const SizedBox.shrink();

          return BlocBuilder<SettingsBloc, SettingsState>(
            buildWhen: (prev, next) =>
                prev.settings.isVerticalLayout !=
                next.settings.isVerticalLayout,
            builder: (context, settingsState) {
              final settings = settingsState.settings;
              final layout = context.appLayout;
              final theme = Theme.of(context);

              return context.appDecoration.frost(
                context,
                borderRadius: BorderRadius.circular(
                  context.appShape.panelRadius,
                ),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: context.appDecoration.panelBox(
                    context,
                    offset: layout.cardOffset,
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // Below this threshold, collapse cURL / Save /
                      // Layout-toggle into a single overflow menu so
                      // Method + URL + SEND always fit.
                      final isNarrow = constraints.maxWidth < 560;
                      final iconSize = isNarrow
                          ? 22.0
                          : (layout.isCompact ? 24.0 : 28.0);
                      final gap = isNarrow
                          ? 4.0
                          : (layout.isCompact ? 8.0 : 12.0);
                      final smallGap = isNarrow
                          ? 2.0
                          : (layout.isCompact ? 4.0 : 8.0);

                      // E2: tooltip hints from the one platform-aware source
                      // (same predicate as buildAppShortcuts — never
                      // Theme.of(context).platform).
                      final sendHint = shortcutHint(
                        AppShortcutAction.send,
                        useMeta: useMetaShortcuts,
                      );
                      final saveHint = shortcutHint(
                        AppShortcutAction.save,
                        useMeta: useMetaShortcuts,
                      );
                      // Extracted (rather than inlined in the CANCEL Row
                      // below) so the extra Tooltip nesting doesn't push its
                      // lines past 80 columns.
                      final sendingSpinner = SizedBox(
                        width: layout.smallIconSize,
                        height: layout.smallIconSize,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: theme.colorScheme.onError,
                          // Drop the track ring: some themes (AURIS) set a
                          // circularTrackColor nearly identical to onError,
                          // so the moving arc blends in and reads as a
                          // static ring.
                          backgroundColor: Colors.transparent,
                        ),
                      );

                      return Row(
                        children: [
                          RequestKindMethodSelector(
                            tab: tab,
                            isNarrow: isNarrow,
                          ),
                          SizedBox(width: gap),
                          Expanded(
                            child: VariableAutocomplete(
                              controller: _urlController,
                              focusNode: _urlFocusNode,
                              suggestionsFor: _urlSuggestions,
                              urlSuggestionsFor:
                                  _urlSuggestionsFromHistoryAndCollections,
                              onAccepted: (value) =>
                                  _handleUrlChanged(context, tab, value),
                              child: Actions(
                                actions: {
                                  PasteTextIntent:
                                      CallbackAction<PasteTextIntent>(
                                        onInvoke: (_) {
                                          _paste(tab);
                                          return null;
                                        },
                                      ),
                                },
                                child: TextField(
                                  key: const ValueKey('url_field'),
                                  contextMenuBuilder: (context, editable) =>
                                      AdaptiveTextSelectionToolbar.buttonItems(
                                        anchors: editable.contextMenuAnchors,
                                        buttonItems: [
                                          for (final item
                                              in editable
                                                  .contextMenuButtonItems)
                                            if (item.type ==
                                                ContextMenuButtonType.paste)
                                              item.copyWith(
                                                onPressed: () {
                                                  editable.hideToolbar();
                                                  _paste(tab);
                                                },
                                              )
                                            else
                                              item,
                                          ...textTools(context, editable),
                                        ],
                                      ),
                                  controller: _urlController,
                                  focusNode: _urlFocusNode,
                                  style: TextStyle(
                                    fontSize: layout.fontSizeTitle,
                                    fontWeight: FontWeight.w600,
                                    color: theme.colorScheme.onSurface,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: context.l10n.urlHint,
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    isDense: true,
                                    filled: false,
                                  ),
                                  keyboardType: TextInputType.url,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  onChanged: (val) =>
                                      _handleUrlChanged(context, tab, val),
                                  // Enter sends right from the URL field (no
                                  // Cmd/Ctrl needed — unlike multi-line editors
                                  // where plain Enter inserts a newline). When
                                  // the {{var}} autocomplete menu is open in
                                  // VARIABLE mode, its Enter-to-accept always
                                  // consumes the key first, so accepting a
                                  // suggestion never fires a send. In URL
                                  // mode (whole-URL history/collection
                                  // suggestions), Enter only accepts once the
                                  // user has arrow-navigated the popup (FIX
                                  // I4) — otherwise it's left unconsumed and
                                  // sends, so typing a full URL that happens to
                                  // prefix another suggestion still sends on
                                  // Enter instead of silently rewriting the
                                  // field.
                                  onSubmitted: (_) =>
                                      _handleUrlSubmitted(context),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(width: gap),
                          if (!isNarrow) ...[
                            context.appDecoration.wrapInteractive(
                              child: IconButton(
                                key: const ValueKey('code_export_button'),
                                icon: Icon(
                                  Icons.code,
                                  color: theme.colorScheme.secondary,
                                  size: iconSize,
                                ),
                                tooltip: context.l10n.generateCodeLabel,
                                // Read the CURRENT config at press time: this
                                // BlocBuilder's buildWhen excludes config.url
                                // (the editor must not rebuild per keystroke),
                                // so `tab` here goes stale after a URL edit.
                                // Mirrors the RealtimeButton fix.
                                onPressed: () => CodeExportDialog.show(
                                  context,
                                  context
                                          .read<TabsBloc>()
                                          .state
                                          .tabs
                                          .byId(widget.tabId)
                                          ?.config ??
                                      tab.config,
                                  vars: _activeVariables(context),
                                ),
                              ),
                            ),
                            SizedBox(width: smallGap),
                          ],
                          // E3: pre-send unresolved-{{var}} warning. Advisory
                          // only — SEND stays enabled regardless. The chip
                          // (not this builder) watches config edits; it
                          // renders nothing when every var resolves.
                          UnresolvedVarsChip(tabId: widget.tabId),
                          if (tab.config.kind == RequestKind.http)
                            Tooltip(
                              message: tab.isSending
                                  ? context.l10n.cancelRequest
                                  : context.l10n.sendTooltip(sendHint),
                              child: context.appDecoration.wrapInteractive(
                                child: ElevatedButton(
                                  onPressed: tab.isSending
                                      ? () => context.read<TabsBloc>().add(
                                          CancelRequest(tab.tabId),
                                        )
                                      : () => dispatchPreflight(
                                          context,
                                          _sendEvent(context, tab.tabId),
                                        ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: tab.isSending
                                        ? theme.colorScheme.error
                                        : null,
                                    foregroundColor: tab.isSending
                                        ? theme.colorScheme.onError
                                        : null,
                                    padding: EdgeInsets.symmetric(
                                      horizontal: isNarrow
                                          ? 12
                                          : layout.buttonPaddingHorizontal,
                                      vertical: isNarrow
                                          ? 10
                                          : layout.buttonPaddingVertical,
                                    ),
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 300),
                                    transitionBuilder: (child, animation) =>
                                        ScaleTransition(
                                          scale: animation,
                                          child: FadeTransition(
                                            opacity: animation,
                                            child: child,
                                          ),
                                        ),
                                    child: tab.isSending
                                        ? Row(
                                            key: const ValueKey('cancel'),
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              sendingSpinner,
                                              SizedBox(width: isNarrow ? 4 : 8),
                                              Text(
                                                isNarrow
                                                    ? context.l10n.stop
                                                    : context.l10n.cancel,
                                                style: TextStyle(
                                                  fontSize:
                                                      layout.fontSizeTitle,
                                                  fontWeight: context
                                                      .appTypography
                                                      .displayWeight,
                                                ),
                                              ),
                                            ],
                                          )
                                        : Text(
                                            context.l10n.send,
                                            key: const ValueKey('send'),
                                            style: TextStyle(
                                              fontSize: layout.fontSizeTitle,
                                              fontWeight: context
                                                  .appTypography
                                                  .displayWeight,
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                            )
                          else if (tab.config.kind == RequestKind.mcp)
                            McpConnectButton(
                              tabId: tab.tabId,
                              config: tab.config,
                              isNarrow: isNarrow,
                              // Provider, not a snapshot: this builder doesn't
                              // rebuild on environment changes, so the buttons
                              // must re-read the active vars at press time.
                              activeVars: () => _activeVariables(context),
                            )
                          else
                            RealtimeButton(
                              tabId: tab.tabId,
                              config: tab.config,
                              isNarrow: isNarrow,
                              activeVars: () => _activeVariables(context),
                            ),
                          if (isNarrow) ...[
                            SizedBox(width: smallGap),
                            UrlOverflowMenu(
                              iconSize: iconSize,
                              isSaved: tab.collectionNodeId != null,
                              isVerticalLayout: settings.isVerticalLayout,
                              onGenerateCode: () => CodeExportDialog.show(
                                context,
                                context
                                        .read<TabsBloc>()
                                        .state
                                        .tabs
                                        .byId(widget.tabId)
                                        ?.config ??
                                    tab.config,
                                vars: _activeVariables(context),
                              ),
                              onSave: widget.onSave,
                              onToggleLayout: () =>
                                  context.read<SettingsBloc>().add(
                                    UpdateVerticalLayout(
                                      isVerticalLayout:
                                          !settings.isVerticalLayout,
                                    ),
                                  ),
                            ),
                          ] else ...[
                            SizedBox(width: gap),
                            RevertTabButton(
                              tabId: widget.tabId,
                              iconSize: iconSize,
                              gap: smallGap,
                            ),
                            context.appDecoration.wrapInteractive(
                              child: IconButton(
                                key: const ValueKey('save_request_button'),
                                icon: Icon(
                                  tab.collectionNodeId != null
                                      ? Icons.save
                                      : Icons.save_as,
                                  color: theme.colorScheme.secondary,
                                  size: iconSize,
                                ),
                                tooltip: tab.collectionNodeId != null
                                    ? context.l10n.updateTooltip(saveHint)
                                    : context.l10n.saveTooltip(saveHint),
                                onPressed: widget.onSave,
                              ),
                            ),
                            SizedBox(width: smallGap),
                            context.appDecoration.wrapInteractive(
                              child: IconButton(
                                icon: Icon(
                                  settings.isVerticalLayout
                                      ? Icons.view_column_rounded
                                      : Icons.view_agenda_rounded,
                                  color: theme.colorScheme.onSurface,
                                  size: iconSize,
                                ),
                                tooltip: settings.isVerticalLayout
                                    ? context.l10n.horizontal
                                    : context.l10n.vertical,
                                onPressed: () =>
                                    context.read<SettingsBloc>().add(
                                      UpdateVerticalLayout(
                                        isVerticalLayout:
                                            !settings.isVerticalLayout,
                                      ),
                                    ),
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  /// Enter pressed while the URL field is focused: send the request — same
  /// dispatch as the SEND button. HTTP only (WS/SSE/MCP go through their
  /// connect buttons) and a no-op mid-send (Enter must not cancel like the
  /// button's CANCEL face would). Re-requests focus because submitting
  /// unfocuses the field on desktop — repeated Enter re-sends must keep
  /// working.
  void _handleUrlSubmitted(BuildContext context) {
    final tabsBloc = context.read<TabsBloc>();
    final current = tabsBloc.state.tabs.byId(widget.tabId);
    if (current == null ||
        current.isSending ||
        current.config.kind != RequestKind.http) {
      return;
    }
    dispatchPreflight(context, _sendEvent(context, current.tabId));
    _urlFocusNode.requestFocus();
  }

  void _paste(HttpRequestTabEntity tab) {
    final before = _urlController.value;
    unawaited(
      smartPaste(
        context,
        tab.tabId,
        insertText: (text) {
          if (!mounted || before != _urlController.value) return;
          final selection = before.selection.isValid
              ? before.selection
              : TextSelection.collapsed(offset: before.text.length);
          final fragment = text.replaceAll(RegExp(r'[\r\n]'), '');
          final value =
              selection.textBefore(before.text) +
              fragment +
              selection.textAfter(before.text);
          _urlController.value = TextEditingValue(
            text: value,
            selection: TextSelection.collapsed(
              offset: selection.start + fragment.length,
            ),
          );
          _handleUrlChanged(context, tab, value);
        },
      ),
    );
  }

  void _handleUrlChanged(
    BuildContext context,
    HttpRequestTabEntity tab,
    String val,
  ) {
    final tabsBloc = context.read<TabsBloc>();
    // `tab` is the builder's snapshot, and the builder's buildWhen excludes
    // url/body/header/params edits — dispatching from the snapshot would
    // revert any of those made since the last rebuild. Re-read the live tab
    // (same guard as the code-export button above).
    final current = tabsBloc.state.tabs.byId(tab.tabId);
    if (current == null || current.config.url == val) return;

    if (val.trim().toLowerCase().startsWith('curl ')) {
      final parsedConfig = CurlUtils.parse(val, id: current.config.id);
      if (parsedConfig != null) {
        tabsBloc.add(UpdateTab(current.copyWith(config: parsedConfig)));
        unawaited(
          _prettifyAndUpdateBody(tabsBloc, current.tabId, parsedConfig.body),
        );
        return;
      }
    }

    tabsBloc.add(
      UpdateTab(current.copyWith(config: current.config.copyWith(url: val))),
    );
  }

  Future<void> _prettifyAndUpdateBody(
    TabsBloc tabsBloc,
    String tabId,
    String rawBody,
  ) async {
    final prettified = await JsonUtils.prettify(rawBody);
    final latestTab = tabsBloc.state.tabs.byId(tabId);
    if (latestTab == null) return;
    // If the user edited the body while prettify ran in its isolate, don't
    // clobber that newer edit with the stale prettified result.
    if (latestTab.config.body != rawBody) return;
    if (latestTab.config.body == prettified) return;
    tabsBloc.add(
      UpdateTab(
        latestTab.copyWith(config: latestTab.config.copyWith(body: prettified)),
      ),
    );
  }
}
