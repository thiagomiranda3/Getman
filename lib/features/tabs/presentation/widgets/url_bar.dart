// Responsive composition of the request toolbar. URL editing and send
// progress subscribe independently. Export and Connect read live variables
// and config at press time, including edits made since the last build.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/mcp/presentation/widgets/mcp_connect_button.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/code_export_dialog.dart';
import 'package:getman/features/tabs/presentation/widgets/http_send_button.dart';
import 'package:getman/features/tabs/presentation/widgets/realtime_button.dart';
import 'package:getman/features/tabs/presentation/widgets/request_kind_method_selector.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/features/tabs/presentation/widgets/revert_tab_button.dart';
import 'package:getman/features/tabs/presentation/widgets/tool_dialog.dart';
import 'package:getman/features/tabs/presentation/widgets/url_field.dart';
import 'package:getman/features/tabs/presentation/widgets/url_overflow_menu.dart';
import 'package:getman/l10n/l10n.dart';

class UrlBar extends StatefulWidget {
  const new({required this.tabId, required this.onSave, super.key});
  final String tabId;
  final VoidCallback onSave;

  @override
  State<UrlBar> createState() => _UrlBarState();
}

class _UrlBarState extends State<UrlBar> {
  // The field crosses Row and Column parents at the phone breakpoint.
  // Retain its focus, undo history and connection to the platform IME.
  GlobalKey _field = GlobalKey();

  @override
  void didUpdateWidget(UrlBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabId != widget.tabId) _field = GlobalKey();
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final toolbar = LayoutBuilder(
      builder: (context, constraints) => _Toolbar(
        tabId: widget.tabId,
        onSave: widget.onSave,
        isNarrow: constraints.maxWidth < layout.urlOverflowWidth,
        field: UrlField(key: _field, tabId: widget.tabId),
      ),
    );
    final frame = context.appDecoration.navigationSurface;
    if (frame != null) {
      return frame(context, NavigationSurface.toolbar, toolbar);
    }
    return Container(
      padding: EdgeInsets.all(layout.inputPaddingVertical),
      decoration: context.appDecoration.panelBox(
        context,
        offset: layout.cardOffset,
      ),
      child: toolbar,
    );
  }
}

class _Toolbar extends StatelessWidget {
  const new({
    required this.tabId,
    required this.onSave,
    required this.isNarrow,
    required this.field,
  });
  final String tabId;
  final VoidCallback onSave;
  final bool isNarrow;
  final Widget field;

  void _export(BuildContext context) {
    final tab = liveTab(context, tabId);
    if (tab != null) {
      final folders = currentFolders(context, tab);
      unawaited(
        CodeExportDialog.show(
          context,
          folders.apply(tab.config),
          inheritedScripts: folders.hooks.isNotEmpty,
          vars: currentVariables(context, tab),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final gap = isNarrow ? layout.tabSpacing / 2 : layout.controlSpacing;
    final smallGap = isNarrow ? layout.tabSpacing / 4 : layout.tabSpacing;
    return BlocSelector<TabsBloc, TabsState, (String, RequestKind)?>(
      selector: (state) {
        final config = state.tabs.byId(tabId)?.config;
        return config == null ? null : (config.method, config.kind);
      },
      builder: (context, _) {
        final tab = context.read<TabsBloc>().state.tabs.byId(tabId);
        if (tab == null) return const SizedBox.shrink();
        final selector = RequestKindMethodSelector(
          tab: tab,
          isNarrow: isNarrow,
        );
        final actions = _SaveActions(
          tabId: tabId,
          isNarrow: isNarrow,
          onSave: onSave,
          onExport: () => _export(context),
        );
        if (isNarrow && context.isPhone) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: FittedBox(fit: BoxFit.scaleDown, child: selector),
                  ),
                  SizedBox(width: gap),
                  actions,
                  SizedBox(width: gap),
                  _primaryAction(context, tab),
                ],
              ),
              Divider(height: layout.tabSpacing, thickness: layout.borderThin),
              field,
            ],
          );
        }
        return Row(
          children: [
            selector,
            SizedBox(width: gap),
            Expanded(child: field),
            SizedBox(width: gap),
            if (!isNarrow) ...[
              context.appDecoration.wrapInteractive(
                child: IconButton(
                  key: const ValueKey('code_export_button'),
                  icon: Icon(Icons.code, size: layout.iconSize),
                  tooltip: context.l10n.generateCodeLabel,
                  onPressed: () => _export(context),
                ),
              ),
            ],
            actions,
            SizedBox(width: isNarrow ? smallGap : gap),
            _primaryAction(context, tab),
          ],
        );
      },
    );
  }

  Widget _primaryAction(BuildContext context, HttpRequestTabEntity tab) {
    // Keep just the original scope for a disappearing tab. Holding the
    // whole tab here would pin its last response until CONNECT unmounts.
    final originalNode = tab.variableNodeId;
    Map<String, String> activeVars() {
      final live = liveTab(context, tabId);
      return currentVariablesForNode(
        context,
        live == null ? originalNode : live.variableNodeId,
      );
    }

    return switch (tab.config.kind) {
      RequestKind.http => HttpSendButton(tabId: tabId, isNarrow: isNarrow),
      RequestKind.mcp => McpConnectButton(
        tabId: tabId,
        isNarrow: isNarrow,
        activeVars: activeVars,
      ),
      _ => RealtimeButton(
        tabId: tabId,
        isNarrow: isNarrow,
        activeVars: activeVars,
      ),
    };
  }
}

class _SaveActions extends StatelessWidget {
  const new({
    required this.tabId,
    required this.isNarrow,
    required this.onSave,
    required this.onExport,
  });
  final String tabId;
  final bool isNarrow;
  final VoidCallback onSave;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final nodeId = context.select<TabsBloc, String?>(
      (b) => b.state.tabs.byId(tabId)?.collectionNodeId,
    );
    // A deleted target can return through Undo. Reflect the action Save
    // will take without clearing the editor's recoverable link.
    final saved =
        nodeId != null &&
        context.select<CollectionsBloc, bool>(
          (b) => b.state.configById.containsKey(nodeId),
        );
    final vertical = context.select<SettingsBloc, bool>(
      (b) => b.state.settings.isVerticalLayout,
    );
    final iconSize = context.appLayout.iconSize;
    void toggle() => context.read<SettingsBloc>().add(
      UpdateVerticalLayout(isVerticalLayout: !vertical),
    );
    if (isNarrow) {
      return UrlOverflowMenu(
        iconSize: iconSize,
        isSaved: saved,
        isVerticalLayout: vertical,
        onGenerateCode: onExport,
        onSave: onSave,
        onToggleLayout: toggle,
      );
    }
    final smallGap = context.appLayout.tabSpacing;
    final saveHint = shortcutHint(
      AppShortcutAction.save,
      useMeta: useMetaShortcuts,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        RevertTabButton(tabId: tabId, iconSize: iconSize, gap: smallGap),
        context.appDecoration.wrapInteractive(
          child: IconButton(
            key: const ValueKey('save_request_button'),
            icon: Icon(
              saved ? Icons.save_outlined : Icons.save_as_outlined,
              size: iconSize,
            ),
            tooltip: saved
                ? context.l10n.updateTooltip(saveHint)
                : context.l10n.saveTooltip(saveHint),
            onPressed: onSave,
          ),
        ),
        context.appDecoration.wrapInteractive(
          child: IconButton(
            icon: Icon(
              vertical
                  ? Icons.view_column_outlined
                  : Icons.view_agenda_outlined,
              size: iconSize,
            ),
            tooltip: vertical ? context.l10n.horizontal : context.l10n.vertical,
            onPressed: toggle,
          ),
        ),
      ],
    );
  }
}
