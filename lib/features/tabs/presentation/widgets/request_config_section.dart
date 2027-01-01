// Split-pane request editor: PARAMS/AUTH/HEADERS/BODY/SCRIPTS tab strip, shown
// beside ResponseSection on wide layouts. The strip's selection is
// workspace-global (RequestSectionIndex), two-way synced per instance.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/branded_tab_bar.dart';
import 'package:getman/core/ui/widgets/workspace_surface.dart';
import 'package:getman/features/scripting/presentation/widgets/scripts_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/auth_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/body_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/headers_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/params_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/features/tabs/presentation/widgets/unified_request_panel.dart'
    show UnifiedRequestPanel;
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

/// Split-pane request editor: PARAMS / HEADERS / BODY tab strip. The phone
/// layout's [UnifiedRequestPanel] composes the same tab views plus RESPONSE.
///
/// The strip's selection is workspace-global ([RequestSectionIndex]), not
/// per-request-tab: every live instance keeps its own [TabController] two-way
/// synced with the shared notifier, so switching request tabs keeps the same
/// section focused.
class RequestConfigSection extends StatefulWidget {
  const new({
    required this.tabId,
    required this.bodyController,
    required this.variablesController,
    super.key,
  });
  final String tabId;
  final CodeLineEditingController bodyController;
  final CodeLineEditingController variablesController;

  @override
  State<RequestConfigSection> createState() => _RequestConfigSectionState();
}

class _RequestConfigSectionState extends State<RequestConfigSection>
    with TickerProviderStateMixin {
  static const int _sectionCount = 5;

  late TabController _tabController;
  late final RequestSectionIndex _sectionIndex;

  @override
  void initState() {
    super.initState();
    _sectionIndex = context.read<RequestSectionIndex>();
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
    length: _sectionCount,
    vsync: this,
    initialIndex: index.clamp(0, _sectionCount - 1),
  )..addListener(_onTabChanged);

  void _onTabChanged() {
    // Same-value writes are dropped by ValueNotifier, so the echo from
    // _onSectionIndexChanged's own sync can't loop.
    _sectionIndex.value = _tabController.index;
  }

  /// Another request tab's strip picked a section — follow by REPLACING the
  /// controller, never by setting `.index`: this instance is offstage with
  /// tickers muted when it happens, and a muted TabBarView warp stalls
  /// mid-flight (for non-adjacent jumps it also leaves the children swapped),
  /// showing the wrong section's content under the right label. A fresh
  /// controller makes TabBarView jump synchronously with no animation.
  void _onSectionIndexChanged() {
    if (_sectionIndex.value == _tabController.index) return;
    final old = _tabController..removeListener(_onTabChanged);
    _tabController = _createController(_sectionIndex.value);
    old.dispose();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // A tall editor overlaps every toolbar row in the reading-order
    // geometry. Walk the strip, controls and editor in their source order
    // before leaving this pane. The separate response pane keeps its policy.
    return FocusTraversalGroup(
      policy: WidgetOrderTraversalPolicy(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BrandedTabBar(
            controller: _tabController,
            labels: [
              context.l10n.params,
              context.l10n.auth,
              context.l10n.headers,
              context.l10n.body,
              context.l10n.scripts,
            ],
            isScrollable: true,
            tabKeyPrefix: 'reqtab',
            tabIds: const ['PARAMS', 'AUTH', 'HEADERS', 'BODY', 'SCRIPTS'],
          ),
          Expanded(
            child: WorkspaceSurface(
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
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
