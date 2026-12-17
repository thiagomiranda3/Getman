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
import 'package:getman/features/tabs/presentation/widgets/unresolved_vars_chip.dart';
import 'package:getman/features/tabs/presentation/widgets/url_field.dart';
import 'package:getman/features/tabs/presentation/widgets/url_overflow_menu.dart';
import 'package:getman/l10n/l10n.dart';

class UrlBar extends StatelessWidget {
  const new({required this.tabId, required this.onSave, super.key});
  final String tabId;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return context.appDecoration.frost(
      context,
      borderRadius: BorderRadius.circular(context.appShape.panelRadius),
      child: Container(
        padding: EdgeInsets.all(layout.inputPaddingVertical),
        decoration: context.appDecoration.panelBox(
          context,
          offset: layout.cardOffset,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) => _Toolbar(
            tabId: tabId,
            onSave: onSave,
            isNarrow: constraints.maxWidth < layout.urlOverflowWidth,
            field: UrlField(key: ValueKey(tabId), tabId: tabId),
          ),
        ),
      ),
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
      unawaited(
        CodeExportDialog.show(
          context,
          tab.config,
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
    return BlocBuilder<TabsBloc, TabsState>(
      buildWhen: (p, n) {
        final before = p.tabs.byId(tabId)?.config;
        final after = n.tabs.byId(tabId)?.config;
        return before?.method != after?.method || before?.kind != after?.kind;
      },
      builder: (context, state) {
        final tab = state.tabs.byId(tabId);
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
                  _primaryAction(context, tab),
                  actions,
                ],
              ),
              Divider(height: layout.tabSpacing, thickness: layout.borderThin),
              Row(
                children: [
                  Expanded(child: field),
                  UnresolvedVarsChip(tabId: tabId),
                ],
              ),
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
                  icon: Icon(
                    Icons.code,
                    color: Theme.of(context).colorScheme.secondary,
                    size: layout.iconSize,
                  ),
                  tooltip: context.l10n.generateCodeLabel,
                  onPressed: () => _export(context),
                ),
              ),
              SizedBox(width: smallGap),
            ],
            UnresolvedVarsChip(tabId: tabId),
            _primaryAction(context, tab),
            SizedBox(width: isNarrow ? smallGap : gap),
            actions,
          ],
        );
      },
    );
  }

  Widget _primaryAction(BuildContext context, HttpRequestTabEntity tab) {
    Map<String, String> activeVars() =>
        currentVariables(context, liveTab(context, tabId) ?? tab);
    return switch (tab.config.kind) {
      RequestKind.http => HttpSendButton(tabId: tabId, isNarrow: isNarrow),
      RequestKind.mcp => McpConnectButton(
        tabId: tabId,
        config: tab.config,
        isNarrow: isNarrow,
        activeVars: activeVars,
      ),
      _ => RealtimeButton(
        tabId: tabId,
        config: tab.config,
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
    final saved = context.select<TabsBloc, bool>(
      (b) => b.state.tabs.byId(tabId)?.collectionNodeId != null,
    );
    final vertical = context.select<SettingsBloc, bool>(
      (b) => b.state.settings.isVerticalLayout,
    );
    final theme = Theme.of(context);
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
              saved ? Icons.save : Icons.save_as,
              color: theme.colorScheme.secondary,
              size: iconSize,
            ),
            tooltip: saved
                ? context.l10n.updateTooltip(saveHint)
                : context.l10n.saveTooltip(saveHint),
            onPressed: onSave,
          ),
        ),
        SizedBox(width: smallGap),
        context.appDecoration.wrapInteractive(
          child: IconButton(
            icon: Icon(
              vertical ? Icons.view_column_rounded : Icons.view_agenda_rounded,
              color: theme.colorScheme.onSurface,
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
