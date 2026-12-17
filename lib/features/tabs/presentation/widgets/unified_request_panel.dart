// Narrow-width alternative to RequestConfigSection + ResponseSection: a
// single PARAMS/AUTH/HEADERS/BODY/SCRIPTS/RESPONSE tab strip with status
// metadata above it. Auto-jumps to RESPONSE for a new response or script
// failure, including failures before HTTP; cancellation preserves selection.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/branded_tab_bar.dart';
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/features/scripting/presentation/widgets/scripts_tab_view.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/auth_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/body_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/headers_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/params_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/request_config_section.dart'
    show RequestConfigSection;
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_feedback.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_history_timeline.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_tools.dart';
import 'package:getman/features/tabs/presentation/widgets/response/timing_waterfall.dart';
import 'package:getman/features/tabs/presentation/widgets/response_area.dart';
import 'package:getman/features/tabs/presentation/widgets/response_section.dart'
    show ResponseSection;
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

/// Narrow-width alternative to [RequestConfigSection] + [ResponseSection].
///
/// Collapses the split-pane editor into a single four-tab strip
/// (PARAMS / HEADERS / BODY / RESPONSE). Status metadata sits above the tab
/// strip so it stays visible on every tab. Auto-focuses the RESPONSE tab when
/// a send completes.
class UnifiedRequestPanel extends StatefulWidget {
  const new({
    required this.tabId,
    required this.bodyController,
    required this.variablesController,
    required this.responseController,
    super.key,
  });
  final String tabId;
  final CodeLineEditingController bodyController;
  final CodeLineEditingController variablesController;
  final CodeLineEditingController responseController;

  @override
  State<UnifiedRequestPanel> createState() => _UnifiedRequestPanelState();
}

class _UnifiedRequestPanelState extends State<UnifiedRequestPanel>
    with TickerProviderStateMixin {
  static const int _responseTabIndex = 5;
  late TabController _tabController;
  late final RequestSectionIndex _sectionIndex;

  @override
  void initState() {
    super.initState();
    _sectionIndex = context.read<RequestSectionIndex>();
    // The shared index only ever holds a section (0–4), never RESPONSE.
    _tabController = _createController(_sectionIndex.value);
    _sectionIndex.addListener(_onSectionIndexChanged);
  }

  @override
  void dispose() {
    _sectionIndex.removeListener(_onSectionIndexChanged);
    _tabController
      ..removeListener(_onTabChanged)
      ..dispose();
    super.dispose();
  }

  TabController _createController(int index) => TabController(
    length: 6,
    vsync: this,
    initialIndex: index.clamp(0, _responseTabIndex),
  )..addListener(_onTabChanged);

  /// Replaces the controller so TabBarView jumps synchronously to [index].
  /// Setting `.index` instead would start a warp animation that a muted
  /// ticker (this view offstage in TabContentStack) stalls mid-flight — for
  /// non-adjacent jumps with the children left swapped, i.e. the wrong
  /// section's content under the right label.
  void _recreateControllerAt(int index) {
    final old = _tabController..removeListener(_onTabChanged);
    _tabController = _createController(index);
    old.dispose();
    setState(() {});
  }

  void _onTabChanged() {
    // RESPONSE is specific to this phone layout — only the five request-editor
    // sections participate in the workspace-global selection.
    if (_tabController.index < _responseTabIndex) {
      _sectionIndex.value = _tabController.index;
    }
  }

  /// Another request tab's strip picked a section — follow it (even off the
  /// RESPONSE tab, so every strip lands on the same section).
  void _onSectionIndexChanged() {
    if (_sectionIndex.value == _tabController.index) return;
    _recreateControllerAt(_sectionIndex.value);
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<TabsBloc, TabsState>(
      listenWhen: (prev, next) {
        final p = prev.tabs.byId(widget.tabId);
        final n = next.tabs.byId(widget.tabId);
        // Completion focuses results for either a new HTTP response or a new
        // script error. Cancellation must preserve the selected section.
        final hasNewResponse =
            n?.response != null && !identical(p?.response, n?.response);
        // A stage error can already be present in the progress emission;
        // completion may reuse that exact result instance.
        final hasScriptError =
            n?.scriptExecutionResult?.error != null &&
            n?.scriptExecutionResult?.cancelled != true;
        return p?.isSending == true &&
            n?.isSending == false &&
            (hasNewResponse || hasScriptError);
      },
      listener: (context, state) {
        if (_tabController.index == _responseTabIndex) return;
        // A send can complete while this view is offstage (the user switched
        // request tabs mid-send). animateTo with muted tickers stalls the
        // TabBarView warp — swap the controller instead for a clean jump.
        if (TickerMode.getValuesNotifier(context).value.enabled) {
          _tabController.animateTo(_responseTabIndex);
        } else {
          _recreateControllerAt(_responseTabIndex);
        }
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _StatusRibbon(tabId: widget.tabId),
          BrandedTabBar(
            controller: _tabController,
            labels: [
              context.l10n.params,
              context.l10n.auth,
              context.l10n.headers,
              context.l10n.body,
              context.l10n.scripts,
              context.l10n.response,
            ],
            isScrollable: true,
          ),
          Expanded(
            child: context.appDecoration.frost(
              context,
              borderRadius: BorderRadius.circular(context.appShape.panelRadius),
              child: context.appComponents.surface(
                context,
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    ParamsTabView(tabId: widget.tabId),
                    AuthTabView(tabId: widget.tabId),
                    HeadersTabView(tabId: widget.tabId),
                    BodyTabView(
                      tabId: widget.tabId,
                      controller: widget.bodyController,
                      variablesController: widget.variablesController,
                    ),
                    ScriptsTabView(
                      key: ValueKey('scripts_${widget.tabId}'),
                      tabId: widget.tabId,
                    ),
                    ResponseArea(
                      tabId: widget.tabId,
                      responseController: widget.responseController,
                      showMetadata: false,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusRibbon extends StatelessWidget {
  const new({required this.tabId});
  final String tabId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    return BlocBuilder<TabsBloc, TabsState>(
      buildWhen: (prev, next) {
        final p = prev.tabs.byId(tabId);
        final n = next.tabs.byId(tabId);
        return !identical(p?.response, n?.response) ||
            p?.inspection != n?.inspection ||
            p?.playground != n?.playground ||
            p?.config.id != n?.config.id ||
            p?.isSending != n?.isSending ||
            p?.scriptExecutionPhase != n?.scriptExecutionPhase ||
            p?.responseHistory.length != n?.responseHistory.length ||
            // Time-travel between value-equal responses only moves the
            // viewed-entry id — without this the timeline badge never flips.
            p?.viewedHistoryEntryId != n?.viewedHistoryEntryId;
      },
      builder: (context, state) {
        final tab = state.tabs.byId(tabId);
        if (tab == null) return const SizedBox.shrink();

        final response = tab.response;
        if (response == null && !tab.isSending) return const SizedBox.shrink();

        return Padding(
          padding: EdgeInsets.only(bottom: layout.tabSpacing),
          child: Wrap(
            spacing: layout.tabSpacing,
            runSpacing: layout.tabSpacing,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (tab.isSending)
                ResponseFeedback.pending(tab.scriptExecutionPhase)
              else if (response != null) ...[
                if (response.statusCode == 0)
                  const ResponseFeedback.failure()
                else ...[
                  _Pill(
                    label: response.statusCode.toString(),
                    color: context.appPalette.statusAccent(response.statusCode),
                  ),
                  TimingWaterfall(
                    response: response,
                    child: _Pill(
                      label: '${response.durationMs} ms',
                      color: theme.colorScheme.secondary,
                    ),
                  ),
                  _Pill(
                    label: formatBytes(responseSizeBytes(response)),
                    color: theme.colorScheme.secondary,
                  ),
                ],
                ResponseTools(tab: tab),
                ResponseHistoryTimeline(
                  tabId: tabId,
                  history: tab.responseHistory,
                  viewedHistoryEntryId: tab.viewedHistoryEntryId,
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _Pill extends StatelessWidget {
  const new({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: layout.badgePaddingHorizontal,
        vertical: layout.badgePaddingVertical,
      ),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(color: theme.dividerColor, width: layout.borderThin),
        borderRadius: BorderRadius.circular(context.appShape.panelRadius),
      ),
      child: Text(
        label,
        style: TextStyle(
          // Luminance-based contrast against the variable pill color (a11y).
          color: context.appPalette.onColor(color),
          fontWeight: context.appTypography.displayWeight,
          fontSize: layout.fontSizeNormal,
        ),
      ),
    );
  }
}
