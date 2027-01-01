// Narrow-width alternative to RequestConfigSection + ResponseSection: a
// single PARAMS/AUTH/HEADERS/BODY/SCRIPTS/RESPONSE tab strip with status
// metadata above it. Auto-jumps to RESPONSE for a new response or script
// failure unless the user has resumed editing or the send was cancelled.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/branded_tab_bar.dart';
import 'package:getman/core/ui/widgets/workspace_surface.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/live_tabs_builder.dart';
import 'package:getman/features/tabs/presentation/widgets/request_config_section.dart'
    show RequestConfigSection;
import 'package:getman/features/tabs/presentation/widgets/request_editor_layout.dart';
import 'package:getman/features/tabs/presentation/widgets/request_editor_pages.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/features/tabs/presentation/widgets/response/media_preview_tab.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_feedback.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_summary.dart';
import 'package:getman/features/tabs/presentation/widgets/response_area.dart';
import 'package:getman/features/tabs/presentation/widgets/response_section.dart'
    show ResponseSection;
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

/// Narrow-width alternative to [RequestConfigSection] + [ResponseSection].
///
/// The request sections share a strip with RESPONSE. The ribbon above
/// remains visible even while editing another section during a send.
class UnifiedRequestPanel extends StatefulWidget {
  const new({
    required this.tabId,
    required this.bodyController,
    required this.variablesController,
    this.surfaceKey,
    this.responseController,
    super.key,
  });
  final String tabId;
  final GlobalKey? surfaceKey;
  final CodeLineEditingController bodyController;
  final CodeLineEditingController variablesController;
  final CodeLineEditingController? responseController;

  @override
  State<UnifiedRequestPanel> createState() => _UnifiedRequestPanelState();
}

class _UnifiedRequestPanelState extends State<UnifiedRequestPanel>
    with TickerProviderStateMixin {
  static const int _responseTabIndex = 5;
  late TabController _tabController;
  late final RequestSectionIndex _sectionIndex;
  bool _keepSection = false;

  @override
  void initState() {
    super.initState();
    _sectionIndex = context.read<RequestSectionIndex>();
    // The shared index only ever holds a section (0–4), never RESPONSE.
    _tabController = _createController(_sectionIndex.value);
    _sectionIndex
      ..addListener(_onSectionIndexChanged)
      ..registerPhone(widget.tabId, _onSectionIndexChanged);
  }

  @override
  void dispose() {
    _sectionIndex
      ..unregisterPhone(widget.tabId, _onSectionIndexChanged)
      ..removeListener(_onSectionIndexChanged);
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
      if (_sectionIndex.value != _tabController.index) _keepSection = true;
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
    return MultiBlocListener(
      listeners: [
        // URL edits happen outside the panel. Remember them even when a user
        // changes the value back before completion.
        BlocListener<TabsBloc, TabsState>(
          listenWhen: (prev, next) {
            if (_keepSection) return false;
            final before = prev.tabs.byId(widget.tabId);
            if (before == null || !before.isSending) return false;
            final after = next.tabs.byId(widget.tabId);
            return after != null && before.config != after.config;
          },
          listener: (_, _) => _keepSection = true,
        ),
        BlocListener<TabsBloc, TabsState>(
          listenWhen: (prev, next) {
            final p = prev.tabs.byId(widget.tabId);
            final n = next.tabs.byId(widget.tabId);
            if (n != null && n.isSending) {
              return p?.isSending != true || p?.executionId != n.executionId;
            }
            // New results and script errors may open RESPONSE. Cancellation
            // must preserve the selected section.
            // Post-response hooks publish the response before completion.
            // Wait for the hook to finish without stealing focus on STOP.
            final hasNewResponse =
                n?.response != null &&
                n?.scriptExecutionResult?.cancelled != true &&
                (p?.runningPostScript == true ||
                    !identical(p?.response, n?.response));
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
            if (state.tabs.byId(widget.tabId)?.isSending == true) {
              _keepSection = false;
              return;
            }
            if (_keepSection || _tabController.index == _responseTabIndex) {
              return;
            }
            // A send may complete after switching tabs. A muted ticker
            // would stall the TabBarView warp, so jump synchronously.
            if (TickerMode.getValuesNotifier(context).value.enabled) {
              _tabController.animateTo(_responseTabIndex);
            } else {
              _recreateControllerAt(_responseTabIndex);
            }
          },
        ),
      ],
      child: Listener(
        onPointerDown: (_) => _keepSection = true,
        child: RequestEditorLayout(
          // With a tall status ribbon, keep the section tabs at the edge of
          // the editor. Scroll back to see the response measurements.
          alignEnd: true,
          minControlsHeight: context.appLayout.tabBarHeight,
          reserve: 4 * context.appLayout.controlHeight,
          controls: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _StatusRibbon(tabId: widget.tabId),
              // Scrolled labels can sit to the left of the URL. Traverse the
              // strip as a unit so Tab still reaches the first section.
              FocusTraversalGroup(
                policy: WidgetOrderTraversalPolicy(),
                child: BrandedTabBar(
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
              ),
            ],
          ),
          child: WorkspaceSurface(
            key: widget.surfaceKey,
            child: TabBarView(
              controller: _tabController,
              children: [
                ...requestEditorPages(
                  tabId: widget.tabId,
                  bodyController: widget.bodyController,
                  variablesController: widget.variablesController,
                ),
                MediaPreviewTab(
                  controller: _tabController,
                  index: _responseTabIndex,
                  child: ResponseArea(
                    tabId: widget.tabId,
                    responseController: widget.responseController,
                    showMetadata: false,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusRibbon extends StatelessWidget {
  const new({required this.tabId});
  final String tabId;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;

    return LiveTabsBuilder(
      buildWhen: (prev, next) {
        final p = prev.tabs.byId(tabId);
        final n = next.tabs.byId(tabId);
        return p?.editedSinceResponse != n?.editedSinceResponse ||
            p?.responseOrigin != n?.responseOrigin ||
            p?.scriptExecutionResult?.cancelled !=
                n?.scriptExecutionResult?.cancelled ||
            p?.showUnsentNotice != n?.showUnsentNotice ||
            p?.scriptExecutionResult?.error !=
                n?.scriptExecutionResult?.error ||
            !identical(p?.response, n?.response) ||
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

        if (tab.response == null && !tab.isSending && !tab.showUnsentNotice) {
          return const SizedBox.shrink();
        }

        return Padding(
          padding: EdgeInsets.only(bottom: layout.tabSpacing),
          child: ResponseSummary(tab: tab, compact: true),
        );
      },
    );
  }
}
