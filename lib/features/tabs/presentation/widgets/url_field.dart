// Tab-scoped URL editing, focus registration and smart paste. Only external
// URL changes update the text controller. The variable layer is shared with
// the other request editors and stays stable while typing.

import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/url_focus_registry.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/tab_variable_context_builder.dart';
import 'package:getman/core/ui/widgets/variable_autocomplete.dart';
import 'package:getman/core/ui/widgets/variable_highlight_controller.dart';
import 'package:getman/core/ui/widgets/variable_hover_popover.dart';
import 'package:getman/core/utils/curl_utils.dart';
import 'package:getman/core/utils/json_utils.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/core/utils/url_suggestion_source.dart';
import 'package:getman/core/utils/variable_suggestions.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/developer_toolbox/presentation/contextual_toolbox.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/request_editor_positions.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/features/tabs/presentation/widgets/smart_paste_action.dart';
import 'package:getman/features/tabs/presentation/widgets/unresolved_vars_chip.dart';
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

class UrlField extends StatefulWidget {
  const new({required this.tabId, super.key});
  final String tabId;
  @override
  State<UrlField> createState() => _UrlFieldState();
}

class _UrlFieldState extends State<UrlField> {
  late LayeredVariableContext _variables;
  late final VariableHighlightController _urlController;
  final VariableHoverController _hoverController = VariableHoverController();
  late final FocusNode _urlFocusNode;
  late final UrlFocusRegistry _focusRegistry;
  late final TabsBloc _tabs;

  @override
  void initState() {
    super.initState();
    // Token colors come from AppPalette in didChangeDependencies — never
    // hardcode them here (docs/architecture/environments-and-chaining.md).
    _urlController = VariableHighlightController()
      ..onVariableEnter = _showVariablePopover
      ..onVariableExit = _hoverController.scheduleHide;
    // Register this tab's URL field so the Cmd/Ctrl+L shortcut can focus it.
    _tabs = context.read<TabsBloc>();
    final tab = _tabs.state.tabs.byId(widget.tabId);
    if (tab != null) {
      final saved = RequestEditorPositions.of(tab).url;
      if (saved != null &&
          saved.isValid &&
          saved.end <= tab.config.url.length) {
        _urlController.value = TextEditingValue(
          text: tab.config.url,
          selection: saved,
        );
      }
    }
    _syncVariables();
    _urlFocusNode = FocusNode(debugLabel: 'url_${widget.tabId}');
    _focusRegistry = context.read<UrlFocusRegistry>()
      ..register(
        widget.tabId,
        _urlFocusNode,
        selectAll: () {
          _urlController.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _urlController.text.length,
          );
        },
      );
  }

  void _syncVariables() {
    _variables = readTabVariables(context, widget.tabId);
    _urlController.updateVariables(_variables.allVariables);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tab = context.read<TabsBloc>().state.tabs.byId(widget.tabId);
    if (tab != null) {
      _setControllerPreservingEnd(_urlController, tab.config.url);
    }
    final palette = context.appPalette;
    _urlController.updateColors(
      resolved: palette.variableResolved,
      unresolved: palette.variableUnresolved,
    );
  }

  List<VariableSuggestion> _urlSuggestions(String query) =>
      buildVariableSuggestions(
        query: query,
        userVariableNames: _urlController.variables.keys,
        classify: _variables.classify,
      );

  List<String> _urls(String text) => buildUrlSuggestions(
    query: text,
    historyUrls: context.read<HistoryBloc>().state.history.map((c) => c.url),
    collectionUrls: context.read<CollectionsBloc>().state.configById.values.map(
      (c) => c.url,
    ),
  );

  void _showVariablePopover(String name, Offset position) {
    if (mounted) {
      _hoverController.showFor(context, _variables.classify(name), position);
    }
  }

  @override
  void dispose() {
    final tab = _tabs.state.tabs.byId(widget.tabId);
    if (tab != null && tab.config.url == _urlController.text) {
      RequestEditorPositions.of(tab).url = _urlController.selection;
    }
    _focusRegistry.unregister(widget.tabId, _urlFocusNode);
    _urlFocusNode.dispose();
    _hoverController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final theme = Theme.of(context);
    return MultiBlocListener(
      listeners: [
        BlocListener<SettingsBloc, SettingsState>(
          listenWhen: (p, n) =>
              p.settings.activeEnvironmentId != n.settings.activeEnvironmentId,
          listener: (_, _) => _syncVariables(),
        ),
        BlocListener<EnvironmentsBloc, EnvironmentsState>(
          listenWhen: (p, n) => p.environments != n.environments,
          listener: (_, _) => _syncVariables(),
        ),
        BlocListener<CollectionsBloc, CollectionsState>(
          listenWhen: (p, n) => p.collections != n.collections,
          listener: (_, _) => _syncVariables(),
        ),
        BlocListener<TabsBloc, TabsState>(
          listenWhen: (p, n) =>
              p.tabs.byId(widget.tabId)?.variableNodeId !=
              n.tabs.byId(widget.tabId)?.variableNodeId,
          listener: (_, _) => _syncVariables(),
        ),
        BlocListener<TabsBloc, TabsState>(
          listenWhen: (p, n) =>
              p.tabs.byId(widget.tabId)?.config.url !=
              n.tabs.byId(widget.tabId)?.config.url,
          listener: (_, state) {
            final tab = state.tabs.byId(widget.tabId);
            if (tab != null) {
              _setControllerPreservingEnd(_urlController, tab.config.url);
            }
          },
        ),
      ],
      child: _editor(context, layout, theme),
    );
  }

  Widget _editor(BuildContext context, AppLayout layout, ThemeData theme) {
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(context.appShape.inputRadius),
      borderSide: BorderSide(
        color: AppPalette.focusInk(theme.colorScheme),
        width: layout.borderThick,
      ),
    );
    return VariableAutocomplete(
      controller: _urlController,
      focusNode: _urlFocusNode,
      suggestionsFor: _urlSuggestions,
      urlSuggestionsFor: _urls,
      onAccepted: _handleUrlChanged,
      child: Actions(
        actions: {
          PasteTextIntent: CallbackAction<PasteTextIntent>(
            onInvoke: (_) {
              _paste();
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
                  for (final item in editable.contextMenuButtonItems)
                    if (item.type == ContextMenuButtonType.paste)
                      item.copyWith(
                        onPressed: () {
                          editable.hideToolbar();
                          _paste();
                        },
                      )
                    else
                      item,
                  ...textTools(context, editable),
                ],
              ),
          controller: _urlController,
          focusNode: _urlFocusNode,
          // Desktop focus restoration must preserve the previous selection.
          // Cmd/Ctrl+L explicitly selects the address via UrlFocusRegistry.
          selectAllOnFocus: false,
          style: TextStyle(
            fontSize: layout.fontSizeTitle,
            fontWeight: context.appTypography.titleWeight,
            color: theme.colorScheme.onSurface,
          ),
          decoration: InputDecoration(
            hintText: context.l10n.urlHint,
            // Async warnings live inside the field, so they never move the
            // field border or the toolbar actions as the user types.
            suffixIcon: UnresolvedVarsChip(tabId: widget.tabId),
            suffixIconConstraints: const BoxConstraints(),
            border: outline,
            enabledBorder: outline.copyWith(borderSide: BorderSide.none),
            focusedBorder: outline,
            contentPadding: EdgeInsets.symmetric(
              horizontal: layout.controlSpacing,
              vertical: layout.inputPaddingVertical,
            ),
            isDense: true,
            filled: true,
            fillColor: Colors.transparent,
            hoverColor: theme.colorScheme.onSurface.withValues(alpha: .05),
          ),
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,

          onChanged: _handleUrlChanged,
          // Autocomplete consumes Enter first when accepting a suggestion.
          onSubmitted: (_) => _handleUrlSubmitted(context),
        ),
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
    dispatchPreflight(context, current.tabId);
    _urlFocusNode.requestFocus();
  }

  void _paste() {
    final before = _urlController.value;
    unawaited(
      smartPaste(
        context,
        widget.tabId,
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
          _handleUrlChanged(value);
        },
      ),
    );
  }

  void _handleUrlChanged(String val) {
    final tabsBloc = context.read<TabsBloc>();
    // Read live edits made since the last build (including headers and body).
    final current = tabsBloc.state.tabs.byId(widget.tabId);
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
