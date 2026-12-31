// The per-tab request/response screen: owns the body/GraphQL-variables/
// response CodeLineEditingControllers, the draggable request/response split
// (desktop) vs UnifiedRequestPanel (compact), and the SAVE-TO-COLLECTION
// flow. Wires SaveRequestIntent/BeautifyJsonIntent; reads TabsBloc,
// SettingsBloc, CollectionsBloc.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/ui/widgets/splitter.dart';
import 'package:getman/core/ui/widgets/tab_variable_context_builder.dart';
import 'package:getman/core/utils/json_utils.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/code_text_loader.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/playground_bar.dart';
import 'package:getman/features/tabs/presentation/widgets/request_config_section.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/features/tabs/presentation/widgets/response_area.dart';
import 'package:getman/features/tabs/presentation/widgets/unified_request_panel.dart';
import 'package:getman/features/tabs/presentation/widgets/url_bar.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:provider/provider.dart' show ChangeNotifierProvider;
import 'package:re_editor/re_editor.dart';
import 'package:uuid/uuid.dart';

const double _splitMin = 0.1;
const double _splitMax = 0.9;
const int _splitFlexUnits = 1000;

int _ratioToFlex(double ratio) =>
    (ratio.clamp(_splitMin, _splitMax) * _splitFlexUnits).toInt();

class RequestView extends StatefulWidget {
  const new({required this.tabId, this.independentSections = false, super.key});
  final bool independentSections;
  final String tabId;

  @override
  State<RequestView> createState() => _RequestViewState();
}

class _RequestViewState extends State<RequestView> {
  late final CodeLineEditingController _bodyController;
  late final CodeTextLoader _bodyLoader;
  late final CodeTextLoader _graphqlLoader;
  late final CodeLineEditingController _graphqlVarsController;
  late final CodeLineEditingController _responseController;

  // Live variable highlighting state for the body editor. The span builder
  // reads these via closures at paint time, so an env or theme change recolors
  // `{{var}}` tokens on the next [CodeLineEditingController.forceRepaint].
  LayeredVariableContext _bodyVarContext = LayeredVariableContext.empty;
  Color _resolvedColor = Colors.transparent;
  Color _unresolvedColor = Colors.transparent;
  // Live drag ratio. A ValueNotifier (not setState) so dragging the splitter
  // only re-runs the Flex layout — the captured request/response panes (and
  // their code editors) are not rebuilt frame-by-frame. Committed to the
  // SettingsBloc on drag end, then reset to null so the bloc value drives
  // again.
  final ValueNotifier<double?> _localSplitRatio = ValueNotifier<double?>(null);

  @override
  void initState() {
    super.initState();
    _bodyController = createJsonCodeController(
      variablesProvider: () => _bodyVarContext.allVariables,
      resolvedColor: () => _resolvedColor,
      unresolvedColor: () => _unresolvedColor,
    );
    // The GraphQL VARIABLES pane is JSON where `{{var}}` applies too — give it
    // the same live highlighting providers as the body editor.
    _graphqlVarsController = createJsonCodeController(
      variablesProvider: () => _bodyVarContext.allVariables,
      resolvedColor: () => _resolvedColor,
      unresolvedColor: () => _unresolvedColor,
    );
    _responseController = createJsonCodeController();
    void editorReady() {
      if (mounted) setState(() {});
    }

    _bodyLoader = CodeTextLoader(_bodyController, editorReady);
    _graphqlLoader = CodeTextLoader(_graphqlVarsController, editorReady);
    _bodyController.addListener(_onBodyChanged);
    _graphqlVarsController.addListener(_onGraphqlVarsChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tab = context.read<TabsBloc>().state.tabs.byId(widget.tabId);
    if (tab != null) {
      _bodyLoader.load(tab.config.body);
      _graphqlLoader.load(tab.config.graphqlVariables);
    }
    // Theme is available here (not in initState). Recolor `{{var}}` tokens when
    // the variable palette changes (e.g. dark/light or theme switch).
    final palette = context.appPalette;
    if (_resolvedColor != palette.variableResolved ||
        _unresolvedColor != palette.variableUnresolved) {
      _resolvedColor = palette.variableResolved;
      _unresolvedColor = palette.variableUnresolved;
      _bodyController.forceRepaint();
    }
  }

  void _onGraphqlVarsChanged() {
    final tabsBloc = context.read<TabsBloc>();
    final tab = tabsBloc.state.tabs.byId(widget.tabId);
    if (tab == null) return;
    final newText = _graphqlLoader.takeEdit();
    if (newText == null) return;
    if (tab.config.graphqlVariables == newText) return;

    tabsBloc.add(
      UpdateTab(
        tab.copyWith(config: tab.config.copyWith(graphqlVariables: newText)),
      ),
    );
  }

  /// Stores the latest layered variable context for the body editor's span
  /// builder and repaints visible lines so an env/collection switch recolors
  /// tokens without waiting for a keystroke. Called from the body pane's
  /// [TabVariableContextBuilder], which rebuilds only on env/collection change.
  void _syncBodyVarContext(LayeredVariableContext varContext) {
    if (_bodyVarContext == varContext) return;
    _bodyVarContext = varContext;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _bodyController.forceRepaint();
    });
  }

  void _onBodyChanged() {
    final tabsBloc = context.read<TabsBloc>();
    final tab = tabsBloc.state.tabs.byId(widget.tabId);
    if (tab == null) return;
    final newText = _bodyLoader.takeEdit();
    if (newText == null) return;
    if (tab.config.body == newText) return;

    tabsBloc.add(
      UpdateTab(tab.copyWith(config: tab.config.copyWith(body: newText))),
    );
  }

  @override
  void dispose() {
    _bodyLoader.dispose();
    _graphqlLoader.dispose();
    _bodyController
      ..removeListener(_onBodyChanged)
      ..dispose();
    _graphqlVarsController
      ..removeListener(_onGraphqlVarsChanged)
      ..dispose();
    _responseController.dispose();
    _localSplitRatio.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (prev, next) =>
          prev.settings.splitRatio != next.settings.splitRatio ||
          prev.settings.isVerticalLayout != next.settings.isVerticalLayout,
      builder: (context, settingsState) {
        final settings = settingsState.settings;
        final layout = context.appLayout;

        return BlocConsumer<TabsBloc, TabsState>(
          listenWhen: (prev, next) {
            final p = prev.tabs.byId(widget.tabId);
            final n = next.tabs.byId(widget.tabId);
            return p?.config.body != n?.config.body ||
                p?.config.graphqlVariables != n?.config.graphqlVariables;
          },
          listener: (context, state) {
            final tab = state.tabs.byId(widget.tabId);
            if (tab == null) return;
            final wasLoading = _bodyLoader.loading || _graphqlLoader.loading;
            final hadError =
                _bodyLoader.error != null || _graphqlLoader.error != null;
            _bodyLoader.load(tab.config.body);
            _graphqlLoader.load(tab.config.graphqlVariables);
            if (wasLoading != (_bodyLoader.loading || _graphqlLoader.loading) ||
                hadError !=
                    (_bodyLoader.error != null ||
                        _graphqlLoader.error != null)) {
              setState(() {});
            }
          },
          buildWhen: (prev, next) {
            if (prev.isLoading != next.isLoading) return true;
            final prevExists = prev.tabs.any((t) => t.tabId == widget.tabId);
            final nextExists = next.tabs.any((t) => t.tabId == widget.tabId);
            return prevExists != nextExists;
          },
          builder: (context, tabsState) {
            if (tabsState.isLoading ||
                _bodyLoader.loading ||
                _graphqlLoader.loading) {
              return const Center(child: CircularProgressIndicator());
            }
            if (_bodyLoader.error != null || _graphqlLoader.error != null) {
              return Center(child: Text(context.l10n.editorFailed));
            }
            final tab = tabsState.tabs.byId(widget.tabId);
            if (tab == null) return const SizedBox.shrink();

            return Actions(
              actions: <Type, Action<Intent>>{
                SaveRequestIntent: CallbackAction<SaveRequestIntent>(
                  onInvoke: (_) => _handleSave(context),
                ),
                BeautifyJsonIntent: CallbackAction<BeautifyJsonIntent>(
                  onInvoke: (_) async {
                    final original = _bodyController.text;
                    final prettified = await JsonUtils.prettify(original);
                    // prettify runs in an isolate: guard the gap — the tab
                    // may have closed (disposed controller) or the user may
                    // have kept typing (their newer text must win).
                    if (!mounted || _bodyController.text != original) {
                      return null;
                    }
                    await replaceCodeText(
                      _bodyController,
                      prettified,
                      isCurrent: () =>
                          mounted && _bodyController.text == original,
                    );
                    return null;
                  },
                ),
              },
              child: Focus(
                autofocus: true,
                child: Padding(
                  // On the desktop split-pane layout, align the content's left
                  // edge with the open-request tab strip above it (which sits
                  // flush against the side-menu divider) by dropping the left
                  // page padding. The drawer layout (tablet/phone) keeps full
                  // padding so content isn't flush against the screen edge.
                  padding: EdgeInsets.fromLTRB(
                    context.useDrawerNav ? layout.pagePadding : 0,
                    layout.pagePadding,
                    layout.pagePadding,
                    layout.pagePadding,
                  ),
                  child: Column(
                    children: [
                      PlaygroundBar(
                        tabId: widget.tabId,
                        onSave: () => _handleSave(context),
                      ),
                      UrlBar(
                        tabId: widget.tabId,
                        onSave: () => _handleSave(context),
                      ),
                      SizedBox(height: layout.sectionSpacing),
                      Expanded(
                        child: TabVariableContextBuilder(
                          tabId: widget.tabId,
                          builder: (context, varContext) {
                            _syncBodyVarContext(varContext);
                            final editor = context.useUnifiedRequestTabs
                                ? UnifiedRequestPanel(
                                    tabId: widget.tabId,
                                    bodyController: _bodyController,
                                    variablesController: _graphqlVarsController,
                                    responseController: _responseController,
                                  )
                                : LayoutBuilder(
                                    builder: (context, constraints) {
                                      final totalSize =
                                          settings.isVerticalLayout
                                          ? constraints.maxHeight
                                          : constraints.maxWidth;
                                      // Build the panes once; only the Flex
                                      // (below) rebuilds on drag, so the
                                      // editors relayout rather than rebuild.
                                      final requestPane = RequestConfigSection(
                                        tabId: widget.tabId,
                                        bodyController: _bodyController,
                                        variablesController:
                                            _graphqlVarsController,
                                      );
                                      final responsePane = ResponseArea(
                                        tabId: widget.tabId,
                                        responseController: _responseController,
                                      );
                                      final splitter = Splitter(
                                        isVertical: settings.isVerticalLayout,
                                        semanticLabel:
                                            context.l10n.resizeRequestPane,
                                        onCancel: () =>
                                            _localSplitRatio.value = null,
                                        onUpdate: (delta) {
                                          final base =
                                              _localSplitRatio.value ??
                                              settings.splitRatio;
                                          _localSplitRatio.value =
                                              (base + delta / totalSize).clamp(
                                                _splitMin,
                                                _splitMax,
                                              );
                                        },
                                        onEnd: () {
                                          final committed =
                                              _localSplitRatio.value;
                                          if (committed == null) return;
                                          context.read<SettingsBloc>().add(
                                            UpdateSplitRatio(committed),
                                          );
                                          _localSplitRatio.value = null;
                                        },
                                      );

                                      return _splitPanes(
                                        context,
                                        splitRatio: settings.splitRatio,
                                        isVertical: settings.isVerticalLayout,
                                        requestPane: requestPane,
                                        responsePane: responsePane,
                                        splitter: splitter,
                                      );
                                    },
                                  );
                            if (!widget.independentSections) return editor;
                            // Keep the right editor on its own section.
                            return ChangeNotifierProvider<RequestSectionIndex>(
                              create: (_) => context
                                  .read<RequestSectionIndex>()
                                  .splitFor(widget.tabId),
                              child: editor,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// The request/response split. Extracted to a method so the body pane's
  /// variable-context nesting doesn't push this block past the line-length
  /// limit.
  Widget _splitPanes(
    BuildContext context, {
    required double splitRatio,
    required bool isVertical,
    required Widget requestPane,
    required Widget responsePane,
    required Widget splitter,
  }) {
    return ValueListenableBuilder<double?>(
      valueListenable: _localSplitRatio,
      builder: (context, local, _) {
        final currentRatio = local ?? splitRatio;
        return Flex(
          direction: isVertical ? Axis.vertical : Axis.horizontal,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(flex: _ratioToFlex(currentRatio), child: requestPane),
            splitter,
            Flexible(flex: _ratioToFlex(1 - currentRatio), child: responsePane),
          ],
        );
      },
    );
  }

  void _handleSave(BuildContext context) {
    final tabsBloc = context.read<TabsBloc>();
    final tab = tabsBloc.state.tabs.byId(widget.tabId);
    if (tab == null) return;

    final collectionsBloc = context.read<CollectionsBloc>();

    final savedNode = tab.collectionNodeId == null
        ? null
        : CollectionsTreeHelper.findNode(
            collectionsBloc.state.collections,
            tab.collectionNodeId!,
          );

    if (savedNode != null) {
      collectionsBloc.add(
        UpdateNodeRequest(tab.collectionNodeId!, tab.config.copyWith()),
      );
      // The dirty indicator follows the collection state. Dispatching
      // the event alone does not guarantee the disk write succeeded.
      return;
    }

    if (tab.collectionNodeId != null) {
      // Node was deleted while the tab was open — drop the stale link
      // (copyWith's sentinel pattern lets `null` actually clear the fields).
      tabsBloc.add(
        UpdateTab(tab.copyWith(collectionNodeId: null, collectionName: null)),
      );
    }
    _showSaveDialog(context, tab);
  }

  void _showSaveDialog(BuildContext context, HttpRequestTabEntity tab) {
    final collectionsBloc = context.read<CollectionsBloc>();
    final tabsBloc = context.read<TabsBloc>();
    unawaited(
      NamePromptDialog.show(
        context,
        title: context.l10n.saveCollection,
        initialText: context.l10n.newRequest,
        hintText: context.l10n.requestName,
        onConfirm: (name) {
          // Generate the node id at the call site so the open tab can link to
          // the new node immediately (otherwise it stays unlinked: shows dirty,
          // the Save button never flips to "Update", and re-saving duplicates).
          final nodeId = const Uuid().v4();
          // Re-read the live tab: an in-flight response can land while the
          // dialog is open — dispatching the pre-dialog snapshot would revert
          // it and flip isSending back on with no cancellable request left.
          final current = tabsBloc.state.tabs.byId(tab.tabId);
          if (current == null) return; // tab closed while the dialog was open
          collectionsBloc.add(
            SaveRequestToCollection(
              name,
              current.config.copyWith(),
              id: nodeId,
            ),
          );
          tabsBloc.add(
            UpdateTab(
              current.copyWith(collectionName: name, collectionNodeId: nodeId),
            ),
          );
        },
      ),
    );
  }
}
