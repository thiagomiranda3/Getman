// BODY tab of the request editor: body-type selector (none/raw/urlencoded/
// multipart/binary/graphql) and the per-type editors — raw JSON editor,
// dual-pane GraphQL QUERY+VARIABLES editor, binary file picker. Composed by
// RequestConfigSection and UnifiedRequestPanel. The selector dispatches
// EditTabBodyType. TabsBloc uses `config.withBodyType(type)`, so the
// HEADERS tab's Content-Type row follows the body type (see
// BodyTypeUtils.syncContentType). JSON raw bodies and GraphQL variables use
// advisory syntax validation and learned-field completion; all request body
// text editors retain live variable completion, including the GraphQL query.
import 'dart:math' as math;

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/tab_variable_context_builder.dart';
import 'package:getman/core/utils/path_utils.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/presentation/bloc/body_field_dictionary_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/graph_editor_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/body_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/body_json_validation.dart';
import 'package:getman/features/tabs/presentation/widgets/code_text_loader.dart';
import 'package:getman/features/tabs/presentation/widgets/form_data_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/graphql_explorer.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_find_controller.dart';
import 'package:getman/features/tabs/presentation/widgets/request_editor_layout.dart';
import 'package:getman/features/tabs/presentation/widgets/request_file_picker.dart';
import 'package:getman/features/tabs/presentation/widgets/request_input_scroll.dart';
import 'package:getman/features/tabs/presentation/widgets/request_mode_button.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

/// Body editor: a body-type selector over conditional sub-editors. RAW keeps
/// the JSON editor + beautify affordance; urlencoded/multipart use
/// [FormDataEditor]; binary picks a file. The selector + sub-editor are shared
/// by both the split-pane and unified phone layouts.
class BodyTabView extends StatelessWidget {
  const new({
    required this.tabId,
    required this.controller,
    required this.variablesController,
    super.key,
  });
  final String tabId;
  final CodeLineEditingController controller;
  final CodeLineEditingController variablesController;

  @override
  Widget build(BuildContext context) {
    return BlocSelector<TabsBloc, TabsState, ({BodyType type, bool json})?>(
      selector: (state) {
        final config = state.tabs.byId(tabId)?.config;
        return config == null
            ? null
            : (type: config.bodyType, json: _usesJsonBody(config));
      },
      builder: (context, body) {
        if (body == null) return const SizedBox.shrink();
        final bodyType = body.type;
        final layout = context.appLayout;
        final row = layout.controlHeight + layout.tabSpacing;
        return RequestEditorLayout(
          controls: _BodyTypeSelector(tabId: tabId, active: bodyType),
          reserve: row * (bodyType == BodyType.graphql ? 5 : 2),
          minControlsHeight: row,
          child: _editorFor(context, bodyType, validateJson: body.json),
        );
      },
    );
  }

  static bool _usesJsonBody(HttpRequestConfigEntity? config) {
    if (config == null) return false;
    for (final header in config.enabledHeaders.entries) {
      if (header.key.toLowerCase() != 'content-type') continue;
      final mime = header.value.split(';').first.trim().toLowerCase();
      return mime == 'application/json' || mime.endsWith('+json');
    }
    // Matches the raw body's implied application/json wire default.
    return true;
  }

  Widget _editorFor(
    BuildContext context,
    BodyType type, {
    required bool validateJson,
  }) {
    if (type != BodyType.multipart && type != BodyType.urlencoded) {
      FormDataEditor.discardDraft(context.read<TabsBloc>().state, tabId);
    }
    switch (type) {
      case BodyType.none:
        return const _EmptyBodyHint();
      case BodyType.raw:
        return _RawBodyEditor(
          tabId: tabId,
          controller: controller,
          validateJson: validateJson,
        );
      case BodyType.urlencoded:
        return FormDataEditor(tabId: tabId, allowFiles: false);
      case BodyType.multipart:
        return FormDataEditor(tabId: tabId, allowFiles: true);
      case BodyType.binary:
        return _BinaryBodyPicker(tabId: tabId);
      case BodyType.graphql:
        return _GraphqlBodyEditor(
          tabId: tabId,
          queryController: controller,
          variablesController: variablesController,
        );
    }
  }
}

class _BodyTypeSelector extends StatelessWidget {
  const new({required this.tabId, required this.active});
  final String tabId;
  final BodyType active;

  String _id(BodyType type) =>
      type == BodyType.urlencoded ? 'FORM' : type.name.toUpperCase();

  Map<BodyType, String> _labels(BuildContext context) => {
    BodyType.none: context.l10n.none,
    BodyType.raw: context.l10n.raw,
    BodyType.urlencoded: context.l10n.form,
    BodyType.multipart: context.l10n.multipart,
    BodyType.binary: context.l10n.binary,
    BodyType.graphql: 'GRAPHQL',
  };

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final labels = _labels(context);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: layout.pagePadding,
        vertical: layout.isCompact ? 6 : 10,
      ),
      child: Wrap(
        spacing: layout.tabSpacing,
        runSpacing: layout.tabSpacing,
        children: [
          for (final type in BodyType.values)
            if (labels.containsKey(type))
              _BodyTypeChip(
                key: ValueKey('bodytype_${_id(type)}'),
                label: labels[type]!,
                active: type == active,
                onTap: () =>
                    context.read<TabsBloc>().add(EditTabBodyType(tabId, type)),
              ),
        ],
      ),
    );
  }
}

class _BodyTypeChip extends StatelessWidget {
  const new({
    required this.label,
    required this.active,
    required this.onTap,
    super.key,
  });
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final activeBg = context.appPalette.selectorActive;
    final onActive = context.appPalette.onColor(activeBg);
    return RequestModeButton(
      onTap: onTap,
      selected: active,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: layout.badgePaddingHorizontal + 4,
          vertical: layout.badgePaddingVertical + 4,
        ),
        decoration: BoxDecoration(
          color: active ? activeBg : Colors.transparent,
          border: Border.all(
            color: theme.dividerColor,
            width: layout.borderThin,
          ),
          borderRadius: BorderRadius.circular(context.appShape.buttonRadius),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: layout.fontSizeSmall,
            fontWeight: context.appTypography.displayWeight,
            color: active ? onActive : theme.colorScheme.onSurface,
            decoration: active ? TextDecoration.underline : TextDecoration.none,
            decorationColor: onActive,
          ),
        ),
      ),
    );
  }
}

class _RawBodyEditor extends StatefulWidget {
  const new({
    required this.tabId,
    required this.controller,
    required this.validateJson,
    this.graphqlVariables = false,
  });
  final String tabId;
  final CodeLineEditingController controller;
  final bool validateJson;
  final bool graphqlVariables;

  @override
  State<_RawBodyEditor> createState() => _RawBodyEditorState();
}

class _RawBodyEditorState extends State<_RawBodyEditor> {
  // Owned here (not left to CodeEditor's internal one) so the Beautify
  // overlay can observe find-mode state and drop below the open find panel —
  // otherwise it sits on top of the panel's close button.
  late CodeFindController _findController;

  @override
  void initState() {
    super.initState();
    _findController = IndexedCodeFindController(widget.controller);
  }

  @override
  void didUpdateWidget(covariant _RawBodyEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _findController.dispose();
      _findController = IndexedCodeFindController(widget.controller);
    }
  }

  @override
  void dispose() {
    _findController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final beautifyHint = shortcutHint(
      AppShortcutAction.beautifyJson,
      useMeta: useMetaShortcuts,
    );
    return Stack(
      children: [
        // The variable context rebuilds on env/collection change, recreating
        // the prompts builder with the fresh context so env switches apply.
        // The Beautify overlay stays outside the autocomplete wrap.
        TabVariableContextBuilder(
          tabId: widget.tabId,
          builder: (context, varContext) => BodyJsonValidation(
            controller: widget.controller,
            enabled: widget.validateJson,
            child: BodyCodeEditor(
              tabId: widget.tabId,
              graphqlVariables: widget.graphqlVariables,
              controller: widget.controller,
              variableContext: varContext,
              dictionary: context.read<BodyFieldDictionaryCubit?>(),
              fieldsEnabled: widget.validateJson,
              findController: _findController,
            ),
          ),
        ),
        ValueListenableBuilder<CodeFindValue?>(
          valueListenable: _findController,
          builder: (context, findValue, child) => Positioned.fill(
            child: LayoutBuilder(
              builder: (context, pane) {
                final barHeight = findValue == null
                    ? 0.0
                    : layout
                          .findBarMetrics(
                            pane,
                            MediaQuery.textScalerOf(context),
                          )
                          .height;
                return Align(
                  alignment: AlignmentDirectional.topEnd,
                  child: Padding(
                    padding: EdgeInsetsDirectional.only(
                      top: layout.tabSpacing + barHeight,
                      end: layout.tabSpacing,
                    ),
                    child: child,
                  ),
                );
              },
            ),
          ),
          child: context.appDecoration.wrapInteractive(
            child: IconButton(
              icon: Icon(
                Icons.auto_fix_high,
                color: theme.colorScheme.secondary,
                size: layout.isCompact ? 20 : 24,
              ),
              tooltip: context.l10n.formatTooltip(beautifyHint),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                final strings = context.l10n;
                final controller = widget.controller;
                final result = await beautifyCodeText(
                  controller,
                  isCurrent: () =>
                      mounted && identical(widget.controller, controller),
                );
                if (mounted && result == BeautifyResult.unchanged) {
                  showAppSnackBarVia(
                    messenger,
                    strings.alreadyFormatted,
                    routine: true,
                  );
                }
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// Dual-pane GraphQL editor: QUERY on top (reuses the body controller bound to
/// `config.body`), VARIABLES (JSON) below (its own controller + beautify, since
/// variables are JSON).
class _GraphqlBodyEditor extends StatefulWidget {
  const new({
    required this.tabId,
    required this.queryController,
    required this.variablesController,
  });
  final String tabId;
  final CodeLineEditingController queryController;
  final CodeLineEditingController variablesController;

  @override
  State<_GraphqlBodyEditor> createState() => _GraphqlBodyEditorState();
}

class _GraphqlBodyEditorState extends State<_GraphqlBodyEditor> {
  bool _editingVariables = false;
  late final _scroll = RequestInputScrollController(
    keepScrollOffset: false,
    followEnd: () => _editingVariables,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tabId = widget.tabId;
    final layout = context.appLayout;
    final row = math.max(
      layout.controlHeight,
      MediaQuery.textScalerOf(context).scale(layout.fontSizeNormal) * 2 +
          layout.tabSpacing,
    );
    final query = _GraphqlPane(
      label: context.l10n.query,
      tabId: tabId,
      child: TabVariableContextBuilder(
        tabId: tabId,
        builder: (context, varContext) {
          final state = context.select<GraphEditorCubit?, GraphEditorState?>(
            (c) => c?.state,
          );
          // Provider compares these fields deeply. Body edits and
          // response updates should never rehash credentials.
          context.select<TabsBloc, List<Object?>?>((b) {
            if (state?.contains(tabId) != true) return null;
            final c = b.state.tabs.byId(tabId)?.config;
            return [c?.url, c?.auth, c?.headers, c?.disabledHeaderKeys];
          });
          final tab = state?.contains(tabId) == true
              ? context.read<TabsBloc>().state.tabs.byId(tabId)
              : null;
          return BodyCodeEditor(
            tabId: tabId,
            controller: widget.queryController,
            variableContext: varContext,
            fieldsEnabled: false,
            graph: tab == null
                ? null
                : state?.lookup(
                    tabId,
                    GraphEditorCubit.scope(
                      currentFolders(context, tab).apply(tab.config),
                      varContext.allVariables,
                    ),
                  ),
          );
        },
      ),
    );
    final variables = Focus(
      canRequestFocus: false,
      onFocusChange: (value) => _editingVariables = value,
      child: _GraphqlPane(
        label: context.l10n.variablesJson,
        child: _RawBodyEditor(
          tabId: tabId,
          controller: widget.variablesController,
          graphqlVariables: true,
          validateJson: true,
        ),
      ),
    );
    // Allow for a label, a code line, and a diagnostic from the schema or
    // JSON validator. Preserve the 3:2 split when there is space. Otherwise
    // keep the active editor in reach and scroll to visit its sibling.
    return LayoutBuilder(
      builder: (context, bounds) {
        final view = bounds.maxHeight;
        final height = math.max(view, row * 6);
        return SingleChildScrollView(
          controller: _scroll,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: math.min(height * 3 / 5, math.max(view, row * 2)),
                child: query,
              ),
              SizedBox(
                height: math.min(
                  height * 2 / 5,
                  math.max(view, row + layout.controlHeight),
                ),
                child: variables,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _GraphqlPane extends StatelessWidget {
  const new({required this.label, required this.child, this.tabId});
  final String? tabId;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: layout.pagePadding,
            vertical: layout.isCompact ? 4 : 6,
          ),
          child: Row(
            children: [
              Expanded(
                child: Tooltip(
                  message: label,
                  excludeFromSemantics: true,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: layout.fontSizeSmall,
                      fontWeight: context.appTypography.displayWeight,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              if (tabId != null && context.read<TabsRepository?>() != null)
                IconButton(
                  tooltip: context.l10n.workGraph,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.account_tree_outlined,
                    size: layout.iconSize,
                  ),
                  onPressed: () async {
                    final tab = context.read<TabsBloc>().state.tabs.byId(
                      tabId!,
                    );
                    if (tab != null) await showGraph(context, tab);
                  },
                ),
            ],
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

class _EmptyBodyHint extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Center(
      child: Text(
        context.l10n.noBody,
        style: TextStyle(
          fontSize: layout.fontSizeTitle,
          fontWeight: context.appTypography.displayWeight,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _BinaryBodyPicker extends StatelessWidget {
  const new({required this.tabId});
  final String tabId;

  Future<void> _pick(BuildContext context) => pickRequestFile(
    context,
    tabId,
    pathUnavailable: context.l10n.binaryNative,
    onPicked: (path, _) => context.read<TabsBloc>().add(
      EditTabText(tabId, TabTextField.bodyFilePath, path),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return BlocSelector<TabsBloc, TabsState, ({String? path})?>(
      selector: (state) {
        final tab = state.tabs.byId(tabId);
        return tab == null ? null : (path: tab.config.bodyFilePath);
      },
      builder: (context, file) {
        if (file == null) return const SizedBox.shrink();
        final path = file.path;
        final name = path == null ? null : PathUtils.basename(path);
        return Center(
          child: Padding(
            padding: EdgeInsets.all(layout.pagePadding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.insert_drive_file_outlined,
                  size: layout.isCompact ? 40 : 56,
                  color: theme.colorScheme.secondary,
                ),
                SizedBox(height: layout.sectionSpacing),
                Text(
                  name ?? context.l10n.noFile,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: layout.fontSizeNormal,
                    fontWeight: context.appTypography.titleWeight,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                SizedBox(height: layout.sectionSpacing),
                ElevatedButton(
                  onPressed: () => _pick(context),
                  child: Text(
                    name == null
                        ? context.l10n.chooseFile
                        : context.l10n.changeFile,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
