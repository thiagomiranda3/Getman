// Desktop MCP sharing controls, local approval workflow and persistent banner.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/mcp/presentation/bloc/agent_server_cubit.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_workspace.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/widgets/tool_dialog.dart';
import 'package:getman/l10n/l10n.dart';

class AgentBanner extends StatefulWidget {
  const AgentBanner({super.key});
  @override
  State<AgentBanner> createState() => _AgentBannerState();
}

class _AgentBannerState extends State<AgentBanner> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final server = context.read<AgentServerCubit?>();
      if (server != null && server.state.supported) {
        unawaited(
          server.resume(EditorWorkspace(context), executeDesktopCommand),
        );
      }
    });
  }

  String target(String? id) {
    if (id == null) return '';
    final panels = context.read<TabsBloc>().state.panels;
    final tab = panels.expand((p) => p.tabs).byId(id);
    return tab?.titleWithFallback(context.l10n.newRequest) ??
        panels.byId(id)?.name ??
        CollectionsTreeHelper.findNode(
          context.read<CollectionsBloc>().state.collections,
          id,
        )?.name ??
        '';
  }

  @override
  Widget build(BuildContext context) {
    final server = context.watch<AgentServerCubit?>();
    if (server == null) return const SizedBox.shrink();
    if (server.state.failed && server.state.paired) {
      return TextButton(
        onPressed: () => showAgentServer(context),
        child: Text(context.l10n.workPairFailed),
      );
    }
    if (!server.state.running) return const SizedBox.shrink();
    final s = context.l10n;
    final state = server.state;
    final mode = state.full
        ? s.workMcpFull
        : state.pending != null
        ? s.workMcpReview
        : state.control
        ? s.workMcpControl
        : s.workMcpRead;
    return ColoredBox(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Row(
        children: [
          Expanded(
            child: TextButton.icon(
              icon: const Icon(Icons.smart_toy_outlined),
              label: Text('${s.workMcpServer} · $mode'),
              onPressed: () => showAgentServer(context),
            ),
          ),
          if (state.paired) Text(s.workPaired),
          if (state.activity.isNotEmpty)
            Flexible(
              child: Text(
                [
                  '${s.workAgent} · ${state.activity.first}',
                  if (state.target != null) target(state.target),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          TextButton(onPressed: server.stop, child: Text(s.stop)),
        ],
      ),
    );
  }
}

Future<void> showAgentServer(BuildContext context) async {
  final initial = context.read<TabsBloc>().state.activePanel?.activeTabId;
  final selected = {
    if (initial != null &&
        liveTab(context, initial)?.config.kind == RequestKind.http)
      initial,
  };
  var control = false;
  var full = false;
  var remember = false;
  await showResponsiveDialog<void>(
    context,
    builder: (dialog) => StatefulBuilder(
      key: agentDialogKey,
      builder: (ctx, update) {
        final server = ctx.watch<AgentServerCubit>();
        final state = server.state;
        final s = ctx.l10n;
        final tabs = ctx
            .select<TabsBloc, List<PanelEntity>>((bloc) => bloc.state.panels)
            .expand((p) => p.tabs)
            .where((t) => t.config.kind == RequestKind.http);
        if (state.busy) {
          return ToolDialog(s.workMcpServer, const [LinearProgressIndicator()]);
        }
        if (!state.running && state.paired) {
          return ToolDialog(
            s.workMcpServer,
            [Text(s.workPairFailed)],
            icon: Icons.smart_toy_outlined,
            actions: [
              TextButton(onPressed: server.stop, child: Text(s.workUnpair)),
            ],
          );
        }
        if (!state.running) {
          return ToolDialog(
            s.workMcpServer,
            [
              SwitchListTile(
                title: Text(s.workMcpFull),
                value: full,
                onChanged: (v) => update(() => full = v),
              ),
              SwitchListTile(
                title: Text(s.workPair),
                subtitle: remember ? Text(s.workPairHint) : null,
                value: remember,
                onChanged: (value) => update(() => remember = value),
              ),
              if (full)
                Text(s.workMcpPower)
              else ...[
                Text(s.workMcpHint),
                SwitchListTile(
                  title: Text(s.workMcpControl),
                  subtitle: Text(s.workMcpActions),
                  value: control,
                  onChanged: (v) => update(() => control = v),
                ),
                const Divider(),
                if (!control)
                  Text(
                    s.workMcpRead,
                    style: Theme.of(ctx).textTheme.labelLarge,
                  ),

                if (tabs.isEmpty) Text(s.workMcpEmpty),
                for (final t in tabs)
                  CheckboxListTile(
                    value: selected.contains(t.tabId),
                    title: Text(
                      '${t.config.method} · '
                      '${t.titleWithFallback(s.newRequest)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onChanged: (v) => update(() {
                      if (v ?? false) {
                        selected.add(t.tabId);
                      } else {
                        selected.remove(t.tabId);
                      }
                    }),
                  ),
              ],
              if (state.failed) Text(s.workMcpFailed),
            ],
            icon: Icons.smart_toy_outlined,
            actions: [
              FilledButton(
                onPressed: !full && !tabs.any((t) => selected.contains(t.tabId))
                    ? null
                    : () {
                        void start() {
                          if (!ctx.mounted) return;
                          unawaited(
                            server.start(
                              EditorWorkspace(ctx),
                              selected,
                              control: control,
                              remember: remember,
                              desktop: full ? executeDesktopCommand : null,
                            ),
                          );
                          remember = false;
                          control = false;
                          full = false;
                        }

                        if (full || remember) {
                          unawaited(
                            ConfirmDialog.show(
                              ctx,
                              title: full ? s.workMcpFull : s.workPair,
                              message: [
                                if (full) s.workMcpPower,
                                if (remember) s.workPairHint,
                              ].join('\n\n'),
                              confirmLabel: s.workMcpStart,
                              onConfirm: start,
                            ),
                          );
                        } else {
                          start();
                        }
                      },
                child: Text(s.workMcpStart),
              ),
            ],
          );
        }
        Future<void> copy(String text) async {
          await Clipboard.setData(ClipboardData(text: text));
          if (ctx.mounted) showAppSnackBar(ctx, s.valueCopied);
        }

        final pending = state.pending;
        return ToolDialog(
          s.workMcpServer,
          [
            if (pending != null) ...[
              Text('${s.workMcpReview} · ${pending.alias}'),
              Text(server.reviewLabel(pending)),
              Wrap(
                spacing: ctx.appLayout.tabSpacing,
                runSpacing: ctx.appLayout.tabSpacing,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton(
                    onPressed: () => ConfirmDialog.show(
                      ctx,
                      title: s.workMcpOnce,
                      message:
                          '${server.reviewLabel(pending)}\n\n'
                          '${s.workMcpConfirm}',
                      confirmLabel: s.workMcpOnce,
                      onConfirm: () => server.approve(pending),
                    ),
                    child: Text(s.workMcpReview),
                  ),
                  TextButton(
                    onPressed: () => server.deny(pending),
                    child: Text(s.workMcpDeny),
                  ),
                ],
              ),
              const Divider(),
            ],
            if (state.decision == 'changed') Text(s.workMcpChanged),
            if (state.decision == 'expired') Text(s.workMcpExpired),
            Text(
              state.full
                  ? s.workMcpFull
                  : state.control
                  ? s.workMcpControl
                  : s.workMcpRead,
            ),
            if (state.full) Text(s.workMcpWindow),
            SelectableText(state.url),
            if (state.paired)
              Text(
                server.connectionToken().isEmpty
                    ? s.workPairResume
                    : s.workPairHint,
              ),
            if (server.connectionToken().isNotEmpty) Text(s.workMcpSecret),
            Wrap(
              spacing: ctx.appLayout.tabSpacing,
              runSpacing: ctx.appLayout.tabSpacing,
              children: [
                TextButton(
                  onPressed: () => copy(state.url),
                  child: Text(s.copyUrl),
                ),
                if (server.connectionToken().isNotEmpty)
                  TextButton(
                    onPressed: () => copy(server.connectionToken()),
                    child: Text(s.workMcpToken),
                  ),
                if (server.connectionToken().isNotEmpty)
                  TextButton(
                    onPressed: () => copy(server.configuration()),
                    child: Text(s.workMcpConfig),
                  ),
              ],
            ),
            const Divider(),
            for (final entry in state.shared.entries)
              ListTile(
                title: Text(entry.key),
                subtitle: Text(
                  tabs.byId(entry.value)?.titleWithFallback(s.newRequest) ??
                      s.workMcpClosed,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (state.activity.isNotEmpty) Text(s.workMcpActivity),
            for (final call in state.activity) Text(call),
          ],
          icon: Icons.smart_toy_outlined,
          actions: [FilledButton(onPressed: server.stop, child: Text(s.stop))],
        );
      },
    ),
  );
}
