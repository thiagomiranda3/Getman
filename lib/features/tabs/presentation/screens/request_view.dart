// The per-tab request/response screen owns the body and GraphQL variable
// editors, the draggable request/response split
// (desktop) vs UnifiedRequestPanel (compact), and the SAVE-TO-COLLECTION
// action via save_request_coordinator.dart. Wires SaveRequestIntent and
// BeautifyJsonIntent and reads TabsBloc and SettingsBloc.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/splitter.dart';
import 'package:getman/core/ui/widgets/tab_variable_context_builder.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/code_text_loader.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/live_tabs_builder.dart';
import 'package:getman/features/tabs/presentation/widgets/playground_bar.dart';
import 'package:getman/features/tabs/presentation/widgets/request_config_section.dart';
import 'package:getman/features/tabs/presentation/widgets/request_editor_layout.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/features/tabs/presentation/widgets/response_area.dart';
import 'package:getman/features/tabs/presentation/widgets/save_request_coordinator.dart';
import 'package:getman/features/tabs/presentation/widgets/unified_request_panel.dart';
import 'package:getman/features/tabs/presentation/widgets/url_bar.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:provider/provider.dart' show ChangeNotifierProvider;
import 'package:re_editor/re_editor.dart';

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
  // Move the whole page view when the two tab strips trade places.
  // Keeping only the fields alive would still replace the scrollable
  // in the web accessibility tree and disconnect the browser input.
  final GlobalKey _requestSurface = GlobalKey();
  late final CodeLineEditingController _bodyController;
  late final CodeTextLoader _bodyLoader;
  late final CodeTextLoader _graphqlLoader;
  late final CodeLineEditingController _graphqlVarsController;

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

  void _onGraphqlVarsChanged() =>
      _editText(_graphqlLoader, TabTextField.graphqlVariables);

  void _onBodyChanged() => _editText(_bodyLoader, TabTextField.body);

  void _editText(CodeTextLoader loader, TabTextField field) {
    final text = loader.takeEdit();
    if (text == null) return;
    context.read<TabsBloc>().add(EditTabText(widget.tabId, field, text));
  }

  // External replacements start indexing immediately. Waiting for a frame
  // here would leave the old document on screen for an extra refresh.
  void _reloadEditors(TabsState state) {
    final tab = state.tabs.byId(widget.tabId);
    if (tab == null) return;
    final wasLoading = _bodyLoader.loading || _graphqlLoader.loading;
    final hadError = _bodyLoader.error != null || _graphqlLoader.error != null;
    _bodyLoader.load(tab.config.body);
    _graphqlLoader.load(tab.config.graphqlVariables);
    if (wasLoading != (_bodyLoader.loading || _graphqlLoader.loading) ||
        hadError !=
            (_bodyLoader.error != null || _graphqlLoader.error != null)) {
      setState(() {});
    }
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

        return LiveTabsBuilder(
          listenWhen: (prev, next) {
            final p = prev.tabs.byId(widget.tabId);
            final n = next.tabs.byId(widget.tabId);
            return p?.config.body != n?.config.body ||
                p?.config.graphqlVariables != n?.config.graphqlVariables;
          },
          listener: (_, state) => _reloadEditors(state),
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
                    await beautifyCodeText(
                      _bodyController,
                      isCurrent: () =>
                          mounted &&
                          !_bodyLoader.loading &&
                          _bodyLoader.error == null,
                    );
                    return null;
                  },
                ),
              },
              child: _RequestShortcutFocus(
                child: _RequestFrame(
                  toolbar: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PlaygroundBar(
                        tabId: widget.tabId,
                        onSave: () => _handleSave(context),
                      ),
                      UrlBar(
                        tabId: widget.tabId,
                        onSave: () => _handleSave(context),
                      ),
                    ],
                  ),
                  child: TabVariableContextBuilder(
                    tabId: widget.tabId,
                    builder: (context, varContext) {
                      _syncBodyVarContext(varContext);
                      final editor = context.useUnifiedRequestTabs
                          ? UnifiedRequestPanel(
                              tabId: widget.tabId,
                              bodyController: _bodyController,
                              variablesController: _graphqlVarsController,
                              surfaceKey: _requestSurface,
                            )
                          : LayoutBuilder(
                              builder: (context, constraints) {
                                final totalSize = settings.isVerticalLayout
                                    ? constraints.maxHeight
                                    : constraints.maxWidth;
                                // Build the panes once; only the Flex
                                // (below) rebuilds on drag, so the
                                // editors relayout rather than rebuild.
                                final requestPane = RequestConfigSection(
                                  tabId: widget.tabId,
                                  bodyController: _bodyController,
                                  variablesController: _graphqlVarsController,
                                  surfaceKey: _requestSurface,
                                );
                                final responsePane = ResponseArea(
                                  tabId: widget.tabId,
                                );
                                final splitter = Splitter(
                                  isVertical: settings.isVerticalLayout,
                                  semanticLabel: context.l10n.resizeRequestPane,
                                  onCancel: () => _localSplitRatio.value = null,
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
                                    final committed = _localSplitRatio.value;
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
    unawaited(saveTabToCollection(context, widget.tabId));
  }
}

// A newly mounted editor may just be replacing a closed tab while a search
// field or dialog owns the keyboard. Enter the request's Actions only once
// the tab scope gets focus. Keep that dependency off the editor subtree.
class _RequestShortcutFocus extends StatelessWidget {
  const new({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Focus(autofocus: FocusScope.of(context).hasPrimaryFocus, child: child);
}

class _RequestFrame extends StatefulWidget {
  const new({required this.toolbar, required this.child});
  final Widget toolbar;
  final Widget child;

  @override
  State<_RequestFrame> createState() => _RequestFrameState();
}

class _RequestFrameState extends State<_RequestFrame> {
  bool _toolbarFocused = false;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final row = math.max(
      layout.controlHeight + layout.tabSpacing,
      MediaQuery.textScalerOf(context).scale(layout.fontSizeNormal) * 2 +
          layout.inputPaddingVertical,
    );
    // Section tabs, body controls, and a usable editing area. Spend spare
    // height on the normal page gutters only after the primary actions fit.
    final editor = row * 5;
    final header = row * (context.isPhone ? 3 : 2);
    return LayoutBuilder(
      builder: (context, bounds) {
        final space = math.max(
          layout.tabSpacing / 2,
          (bounds.maxHeight - header - editor) / 3,
        );
        final padding = math.min(space, layout.pagePadding);
        return Padding(
          // Align the desktop content with the tab strip and sidebar divider.
          padding: EdgeInsets.fromLTRB(
            context.useDrawerNav ? layout.pagePadding : 0,
            padding,
            layout.pagePadding,
            padding,
          ),
          child: RequestEditorLayout(
            controls: Padding(
              padding: EdgeInsets.only(
                bottom: math.min(space, layout.sectionSpacing),
              ),
              child: Focus(
                canRequestFocus: false,
                onFocusChange: (value) {
                  if (mounted && _toolbarFocused != value) {
                    setState(() => _toolbarFocused = value);
                  }
                },
                child: widget.toolbar,
              ),
            ),
            reserve: editor,
            minControlsHeight: _toolbarFocused
                ? header
                : row + 2 * layout.inputPaddingVertical,
            child: widget.child,
          ),
        );
      },
    );
  }
}
