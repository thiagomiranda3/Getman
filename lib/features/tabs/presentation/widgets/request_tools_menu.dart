// Shared catalog for the command palette and the sidebar.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/widgets/action_menu_item.dart';
import 'package:getman/features/collections/presentation/widgets/collection_library_dialog.dart';
import 'package:getman/features/mcp/presentation/bloc/agent_server_cubit.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_server_dialog.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/widgets/graphql_explorer.dart';
import 'package:getman/features/tabs/presentation/widgets/request_file_dialog.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/features/tabs/presentation/widgets/response/insights_and_pages.dart';
import 'package:getman/features/tabs/presentation/widgets/snippet_library.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_groups.dart';
import 'package:getman/features/tabs/presentation/widgets/variable_explorer.dart';
import 'package:getman/l10n/l10n.dart';

typedef ToolCommand = ({
  String label,
  String search,
  IconData icon,
  VoidCallback run,
  bool startsGroup,
});
List<ToolCommand> toolCommands(BuildContext ctx, {bool palette = false}) {
  final cubit = ctx.read<EditorLibraryCubit?>();
  if (cubit == null) return [];
  final state = ctx.read<TabsBloc>().state;
  final tab = state.tabs.byId(state.activePanel?.activeTabId ?? '');
  final s = ctx.l10n;
  ToolCommand item(
    String label,
    String search,
    IconData icon,
    Future<void> Function() run, {
    bool startsGroup = false,
  }) => (
    label: label,
    search: search,
    icon: icon,
    run: () => unawaited(run()),
    startsGroup: startsGroup,
  );
  return [
    if (tab != null && tab.playground == null)
      item(
        s.workGroups,
        'Tab Groups',
        Icons.folder_copy_outlined,
        () => showTabGroups(ctx, tab.tabId),
      ),
    item(s.workQuick, 'Quick Switcher', Icons.tab, () => showRecentTabs(ctx)),
    item(
      s.workSnippets,
      'Snippet Library',
      Icons.code,
      () => showSnippets(ctx, tab?.tabId),
    ),
    item(
      s.workVariables,
      'Variable Explorer',
      Icons.data_object,
      () => showVariables(ctx),
    ),
    if (tab != null && tab.config.kind == RequestKind.http) ...[
      item(
        s.workCheck,
        'Request Preflight',
        Icons.fact_check_outlined,
        () => showPreflight(ctx, tab),
        startsGroup: true,
      ),
      item(
        s.workGraph,
        'GraphQL Explorer',
        Icons.account_tree_outlined,
        () => showGraph(ctx, tab),
      ),
      item(
        s.workInsights,
        'Response Insights',
        Icons.insights,
        () => showInsights(ctx, tab),
      ),
      item(
        s.workPages,
        'Pagination Navigator',
        Icons.skip_next,
        () => showPages(ctx, tab),
      ),
    ],
    item(
      s.workHar,
      'HAR Import',
      Icons.archive_outlined,
      () => importRequests(ctx, har: true),
      startsGroup: true,
    ),
    item(
      s.workHttp,
      'HTTP File Import',
      Icons.file_open_outlined,
      () => importRequests(ctx, har: false),
    ),
    if (tab != null && tab.config.kind == RequestKind.http)
      item(
        s.workExport,
        'HTTP File Export',
        Icons.save_alt,
        () => exportHttp(ctx, tab),
      ),
    if (ctx.read<AgentServerCubit?>()?.state.supported ?? false)
      item(
        s.workMcpServer,
        'MCP server AI agent',
        Icons.smart_toy_outlined,
        () => showAgentServer(ctx),
      ),
    (
      label: cubit.state.zen ? s.workExitZen : s.workZen,
      search: 'Zen mode',
      icon: Icons.fullscreen,
      run: cubit.toggleZen,
      startsGroup: true,
    ),
    item(
      s.workUniversal,
      'Universal search',
      Icons.manage_search,
      () => showLibrary(ctx),
    ),
    if (palette) ...[
      item(
        s.workSmart,
        'Smart collections',
        Icons.folder_special_outlined,
        () => showLibrary(ctx, LibraryView.smart),
      ),
      item(
        s.workTrash,
        'Trash bin',
        Icons.delete_outline,
        () => showLibrary(ctx, LibraryView.trash),
      ),
    ],
  ];
}

class RequestToolsMenu extends StatelessWidget {
  const RequestToolsMenu({super.key});
  @override
  Widget build(BuildContext context) => PopupMenuButton<ToolCommand>(
    tooltip: context.l10n.workMenu,
    icon: Icon(Icons.apps, size: context.appLayout.iconSize),
    position: PopupMenuPosition.under,
    offset: Offset(0, context.appLayout.tabSpacing),
    menuPadding: EdgeInsets.symmetric(vertical: context.appLayout.tabSpacing),
    onSelected: (item) {
      if (item.search == 'Zen mode') Scaffold.maybeOf(context)?.closeDrawer();
      item.run();
    },
    itemBuilder: (ctx) => [
      for (final item in toolCommands(context)) ...[
        if (item.startsGroup)
          PopupMenuDivider(height: ctx.appLayout.controlSpacing),
        actionMenuItem(ctx, item, item.label, item.icon),
      ],
    ],
  );
}
