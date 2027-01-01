// Post-connect MCP UI (tool picker, JSON arguments editor, CALL, result,
// session log); see class doc below. Each tool has a fresh editor keyed by
// connection and tool name. The weak session cache holds only raw text and
// selection, never resolved arguments, controllers, or the server session id.

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/horizontal_wheel_scroll.dart';
import 'package:getman/core/ui/widgets/tab_variable_context_builder.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/features/mcp/domain/entities/mcp_tool.dart';
import 'package:getman/features/mcp/domain/mcp_argument_resolver.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_event.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_state.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/variable_code_autocomplete.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

/// Post-connect MCP UI for one tab: tool list, the selected tool's schema +
/// JSON arguments editor + CALL, the last result, and a session log.
/// Connecting itself is driven by the URL-bar CONNECT button.
class McpPanel extends StatelessWidget {
  const new({required this.tabId, super.key});
  final String tabId;

  @override
  Widget build(BuildContext context) {
    return BlocSelector<McpBloc, McpState, ObjectKey>(
      // Each change replaces just this session. Compare it by identity so
      // a refresh never walks the schema, result blocks or session log.
      selector: (state) => ObjectKey(state.sessionFor(tabId)),
      builder: (context, key) {
        final s = key.value! as McpTabSession;
        final layout = context.appLayout;
        final typo = context.appTypography;
        final theme = Theme.of(context);

        if (s.status != McpConnectionStatus.connected) {
          return Center(
            child: Padding(
              padding: EdgeInsets.all(layout.pagePadding),
              child: Text(
                switch (s.status) {
                  McpConnectionStatus.connecting => context.l10n.connecting,
                  McpConnectionStatus.error =>
                    s.errorMessage ?? context.l10n.connectionError,
                  _ => context.l10n.connectToList,
                },
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: s.status == McpConnectionStatus.error
                      ? theme.colorScheme.error
                      : theme.colorScheme.onSurface,
                  fontWeight: typo.bodyWeight,
                ),
              ),
            ),
          );
        }

        final selected = s.tools.firstWhereOrNull(
          (t) => t.name == s.selectedTool,
        );
        return _ToolWorkspace(
          key: ValueKey((tabId, s.connectionKey)),
          tabId: tabId,
          session: s,
          child: selected != null
              ? _ToolDetail(
                  key: ValueKey(selected.name),
                  tabId: tabId,
                  tool: selected,
                  session: s,
                )
              : Center(
                  child: Text(
                    context.l10n.selectTool,
                    style: TextStyle(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

class _ToolWorkspace extends StatefulWidget {
  const new({
    required super.key,
    required this.tabId,
    required this.session,
    required this.child,
  });
  final String tabId;
  final McpTabSession session;
  final Widget child;

  @override
  State<_ToolWorkspace> createState() => _ToolWorkspaceState();
}

class _ToolWorkspaceState extends State<_ToolWorkspace> {
  final _picker = ScrollController();
  final GlobalKey _selection = GlobalKey();
  (Size, double, bool)? _viewport;

  @override
  void dispose() {
    _picker.dispose();
    super.dispose();
  }

  // A vertical row offset cannot locate the same tool in a horizontal strip.
  // Keep the selected tool in the picker and the focused field in the form.
  // A result arriving while the user reads the schema must not move either.
  void _onResize(Size size, double fontSize, {required bool pinned}) {
    final viewport = (size, fontSize, pinned);
    if (_viewport == viewport) return;
    _viewport = viewport;
    final focus = FocusManager.instance.primaryFocus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = focus?.context;
      if (target != null &&
          target.mounted &&
          focus?.hasPrimaryFocus == true &&
          TickerMode.valuesOf(context).enabled &&
          target.findAncestorStateOfType<_ToolWorkspaceState>() == this) {
        Scrollable.ensureVisible(target, alignment: 0.5);
        // Keyboard navigation may be on a different tool from the selection.
        if (target.findAncestorWidgetOfExactType<ChoiceChip>() != null) return;
      }
      final label = _selection.currentContext?.findRenderObject();
      if (label == null || !label.attached || !_picker.hasClients) return;
      _picker.position.ensureVisible(label, alignment: 0.5);
    });
  }

  Widget _tools(double width, {required bool pinned}) {
    final layout = context.appLayout;
    final session = widget.session;
    final selected = session.tools.indexWhere(
      (t) => t.name == session.selectedTool,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: layout.mcpEditorPaneHeight),
      child: HorizontalWheelScroll(
        controller: _picker,
        child: SingleChildScrollView(
          controller: _picker,
          // A horizontal strip leaves vertical drags available to scroll the
          // entire form on a short split, even when starting over a chip.
          scrollDirection: pinned ? Axis.vertical : Axis.horizontal,
          child: Wrap(
            spacing: layout.inputPaddingVertical,
            runSpacing: layout.inputPaddingVertical,
            children: [
              for (final (index, tool) in session.tools.indexed)
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: width),
                  child: ChoiceChip(
                    label: Text(
                      tool.name,
                      key: index == selected ? _selection : null,
                      overflow: TextOverflow.ellipsis,
                    ),
                    tooltip: tool.name,
                    selected: index == selected,
                    onSelected: (_) => context.read<McpBloc>().add(
                      McpToolSelected(
                        tabId: widget.tabId,
                        toolName: tool.name,
                        connectionKey: session.connectionKey,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final padding = EdgeInsets.all(layout.inputPadding);
    final titleSize = MediaQuery.textScalerOf(context)
        .scale(layout.fontSizeTitle);
    return LayoutBuilder(
      builder: (context, pane) {
        // Pin the tool picker when a full editor fits beneath it. Keep the
        // same subtree across both layouts so neither focus nor drafts reset.
        final room = pane.deflate(padding);
        final pinned =
            room.hasBoundedHeight &&
            room.maxHeight >=
                layout.mcpEditorPaneHeight * 2 +
                    layout.inputPadding +
                    layout.inputPaddingVertical +
                    titleSize;
        _onResize(pane.biggest, titleSize, pinned: pinned);
        return SingleChildScrollView(
          primary: false,
          padding: padding,
          child: SizedBox(
            height: pinned ? room.maxHeight : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.l10n.tools(widget.session.tools.length),
                  style: TextStyle(
                    fontWeight: context.appTypography.titleWeight,
                  ),
                ),
                SizedBox(height: layout.inputPaddingVertical),
                _tools(room.maxWidth, pinned: pinned),
                SizedBox(height: layout.inputPadding),
                Flexible(
                  flex: pinned ? 1 : 0,
                  fit: pinned ? FlexFit.tight : FlexFit.loose,
                  child: widget.child,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ToolDetail extends StatefulWidget {
  const new({
    required super.key,
    required this.tabId,
    required this.tool,
    required this.session,
  });

  final String tabId;
  final McpTool tool;
  final McpTabSession session;

  @override
  State<_ToolDetail> createState() => _ToolDetailState();
}

class _ToolDetailState extends State<_ToolDetail> {
  // The local key is unique even when servers return identical metadata.
  // A snapshot shares immutable code lines. No JSON encoding on caret moves.
  static final _drafts = Expando<Map<String, CodeLineEditingValue>>();

  // The arguments editor is variable-aware: its span builder reads the live
  // variable context + token colours via closures at paint time, so an env or
  // theme change recolours `{{var}}` tokens on the next forceRepaint — the same
  // wiring the request body editor uses.
  late final CodeLineEditingController _args;
  final CodeLineEditingController _schema = createJsonCodeController();
  final CodeLineEditingController _result = createJsonCodeController();
  bool _invalidArgs = false;
  String? _lastResultText;
  String? _noSchema;

  LayeredVariableContext _argsVarContext = LayeredVariableContext.empty;
  Color _resolvedColor = Colors.transparent;
  Color _unresolvedColor = Colors.transparent;

  @override
  void initState() {
    super.initState();
    _args = createJsonCodeController(
      variablesProvider: () => _argsVarContext.allVariables,
      resolvedColor: () => _resolvedColor,
      unresolvedColor: () => _unresolvedColor,
    );
    final key = widget.session.connectionKey;
    final name = widget.tool.name;
    final drafts = key == null ? null : (_drafts[key] ??= {});
    final draft = drafts?[name];
    if (draft == null) {
      _args.text = '{}';
      _args.clearHistory();
    } else {
      _args.value = draft.copyWith(composing: TextRange.empty);
    }
    if (drafts != null) {
      _args.addListener(() => drafts[name] = _args.value);
    }
    if (widget.tool.inputSchema.isNotEmpty) {
      _schema.text = const JsonEncoder.withIndent('  ')
          .convert(widget.tool.inputSchema);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final noSchema = context.l10n.noSchema;
    if (widget.tool.inputSchema.isEmpty && _noSchema != noSchema) {
      if (_noSchema == null) {
        _schema.text = noSchema;
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _schema.text = noSchema;
        });
      }
      _noSchema = noSchema;
    }
    if (_lastResultText == null) {
      final initial = _resultText(widget.session);
      _lastResultText = initial;
      if (initial.isNotEmpty) _result.text = initial;
    }
    // Theme is available here (not in initState). Recolour `{{var}}` tokens
    // when the variable palette changes (dark/light or theme switch).
    final palette = context.appPalette;
    if (_resolvedColor != palette.variableResolved ||
        _unresolvedColor != palette.variableUnresolved) {
      _resolvedColor = palette.variableResolved;
      _unresolvedColor = palette.variableUnresolved;
      _args.forceRepaint();
    }
  }

  @override
  void dispose() {
    _args.dispose();
    _schema.dispose();
    _result.dispose();
    super.dispose();
  }

  /// Stores the latest layered variable context (env + collection + dynamic)
  /// for the args editor's span builder and repaints visible lines so an env or
  /// collection switch recolours tokens without waiting for a keystroke.
  void _syncArgsVarContext(LayeredVariableContext ctx) {
    if (_argsVarContext == ctx) return;
    _argsVarContext = ctx;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _args.forceRepaint();
    });
  }

  void _call() {
    if (!mounted) return;
    final tab = context.read<TabsBloc>().state.activeTab;
    if (tab?.tabId != widget.tabId || tab?.config.kind != RequestKind.mcp) {
      return;
    }
    final bloc = context.read<McpBloc>();
    final live = bloc.state.sessionFor(widget.tabId);
    final toolName = widget.tool.name;
    if (live.status != McpConnectionStatus.connected ||
        live.calling ||
        !identical(live.connectionKey, widget.session.connectionKey) ||
        live.selectedTool != toolName) {
      return;
    }
    final raw = _args.text.trim().isEmpty ? '{}' : _args.text;
    Map<String, dynamic>? parsed;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) parsed = decoded;
    } on FormatException {
      parsed = null;
    }
    if (parsed == null) {
      setState(() => _invalidArgs = true);
      return;
    }
    setState(() => _invalidArgs = false);
    // Resolve `{{var}}` against the same live context that highlights them.
    final resolved = resolveMcpArguments(parsed, _argsVarContext.allVariables);
    bloc.add(
      McpToolCallRequested(
        tabId: widget.tabId,
        toolName: toolName,
        arguments: resolved,
        connectionKey: live.connectionKey,
        requireSelection: true,
      ),
    );
  }

  String _resultText(McpTabSession s) {
    final r = s.lastResult;
    if (r == null) return '';
    if (r.textBlocks.isNotEmpty) return r.textBlocks.join('\n');
    if (r.rawBlocks.isNotEmpty) {
      return const JsonEncoder.withIndent('  ').convert(r.rawBlocks);
    }
    return r.isError ? context.l10n.errorNoContent : context.l10n.noContent;
  }

  String _resultLabel(bool previous, bool error) {
    final l10n = context.l10n;
    if (previous) {
      return error ? l10n.mcpPreviousErrorResult : l10n.mcpPreviousResult;
    }
    return error ? l10n.errorResult : l10n.result;
  }

  @override
  Widget build(BuildContext context) {
    final tool = widget.tool;
    final session = widget.session;
    final calling = session.calling;
    final failed = session.errorMessage != null;
    final log = session.log;
    final resultIsError = session.lastResult?.isError ?? false;
    final argsError = _invalidArgs ? context.l10n.invalidArgs : null;
    final resultText = _resultText(session);
    // Existing read-only editors must be updated off-build because setting
    // their text notifies listeners synchronously.
    if (resultText != _lastResultText) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _result.text = resultText;
          _lastResultText = resultText;
        }
      });
    }
    final layout = context.appLayout;
    final typo = context.appTypography;
    final theme = Theme.of(context);

    return SingleChildScrollView(
      primary: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tool.description.isNotEmpty) ...[
            Text(
              tool.description,
              style: TextStyle(fontWeight: typo.bodyWeight),
            ),
            SizedBox(height: layout.inputPaddingVertical),
          ],
          Text(
            context.l10n.inputSchema,
            style: TextStyle(fontWeight: typo.titleWeight),
          ),
          SizedBox(height: layout.inputPaddingVertical),
          SizedBox(
            height: layout.mcpEditorPaneHeight,
            child: JsonCodeEditor(
              controller: _schema,
              readOnly: true,
              autofocus: false,
            ),
          ),
          SizedBox(height: layout.inputPadding),
          Text(
            context.l10n.arguments,
            style: TextStyle(fontWeight: typo.titleWeight),
          ),
          SizedBox(height: layout.inputPaddingVertical),
          SizedBox(
            height: layout.mcpEditorPaneHeight,
            // Feeds live env/collection variables to the args editor's
            // highlighter (and, via _syncArgsVarContext, to CALL-time
            // resolution). Rebuilds only on env/collection change.
            child: TabVariableContextBuilder(
              tabId: widget.tabId,
              builder: (context, ctx) {
                _syncArgsVarContext(ctx);
                // Wrap with the `{{` variable autocomplete dropdown,
                // same as the request body editor.
                return wrapBodyWithVariableAutocomplete(
                  contextProvider: () => ctx,
                  child: JsonCodeEditor(controller: _args, autofocus: false),
                );
              },
            ),
          ),
          if (argsError != null) ...[
            SizedBox(height: layout.inputPaddingVertical),
            Text(argsError, style: TextStyle(color: theme.colorScheme.error)),
          ],
          SizedBox(height: layout.inputPadding),
          Wrap(
            spacing: layout.inputPadding,
            runSpacing: layout.inputPaddingVertical,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              context.appDecoration.wrapInteractive(
                child: ElevatedButton(
                  key: const ValueKey('mcp_call_button'),
                  onPressed: calling ? null : _call,
                  child: Text(
                    calling ? context.l10n.calling : context.l10n.callAction,
                    style: TextStyle(fontWeight: typo.displayWeight),
                  ),
                ),
              ),
              if (failed)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    context.l10n.mcpCallFailed,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
            ],
          ),
          if (resultText.isNotEmpty) ...[
            SizedBox(height: layout.inputPadding),
            Text(
              _resultLabel(failed || calling, resultIsError),
              style: TextStyle(
                fontWeight: typo.titleWeight,
                color: resultIsError ? theme.colorScheme.error : null,
              ),
            ),
            SizedBox(height: layout.inputPaddingVertical),
            SizedBox(
              height: layout.mcpEditorPaneHeight,
              child: JsonCodeEditor(
                key: const ValueKey('mcp_result_view'),
                controller: _result,
                readOnly: true,
                autofocus: false,
              ),
            ),
          ],
          // Fix 1: collapsible session log, shown when log is non-empty.
          // Lives inside the SingleChildScrollView — no RenderFlex overflow.
          if (log.isNotEmpty) ...[
            SizedBox(height: layout.inputPaddingVertical),
            // ExpansionTile builds a ListTile header; a transparency Material
            // gives it its own ink surface so Flutter 3.44 doesn't assert when
            // the panel's themed surface (a colored DecoratedBox) is its
            // nearest background ancestor.
            Material(
              type: MaterialType.transparency,
              child: ExpansionTile(
                key: const ValueKey('mcp_session_log'),
                title: Text(
                  context.l10n.sessionLog,
                  style: TextStyle(fontWeight: typo.titleWeight),
                ),
                children: [
                  for (final entry in log)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: layout.inputPaddingVertical / 2,
                          horizontal: layout.inputPadding,
                        ),
                        child: Text(
                          entry,
                          style: TextStyle(
                            fontFamily: typo.codeFontFamily,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.8,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
