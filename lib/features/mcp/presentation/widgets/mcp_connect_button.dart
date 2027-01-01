// CONNECT/DISCONNECT button for an MCP request tab; see class doc below for
// the press-time variable-resolution gotcha (activeVars is a provider, not a
// snapshot).

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/connection_action_button.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_event.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_state.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/widgets/connection_action_target.dart';
import 'package:getman/l10n/l10n.dart';

/// CONNECT / DISCONNECT button for MCP requests, driven by the MCP connection
/// status for this tab. Resolves `{{var}}` in the endpoint URL + headers at
/// press time (the URL bar does not rebuild on URL edits, so read the live
/// config from TabsBloc).
class McpConnectButton extends StatelessWidget {
  const new({
    required this.tabId,
    required this.isNarrow,
    required this.activeVars,
    super.key,
  });
  final String tabId;
  final bool isNarrow;
  // A provider, not a snapshot: the URL bar's buildWhen never fires on
  // environment changes, so a captured Map would resolve against whatever
  // environment was active at the last rebuild, not the one active at press
  // time. Call this inside onPressed only.
  final Map<String, String> Function() activeVars;

  @override
  Widget build(BuildContext context) {
    final target = context.select<TabsBloc, ConnectionActionTarget?>(
      (tabs) => connectionActionTarget(tabs.state, tabId),
    );
    if (target == null || target.kind != RequestKind.mcp) {
      return const SizedBox.shrink();
    }
    return BlocSelector<
      McpBloc,
      McpState,
      ({McpConnectionStatus status, Object? connectionKey})
    >(
      selector: (state) {
        final session = state.sessionFor(tabId);
        return (status: session.status, connectionKey: session.connectionKey);
      },
      builder: (context, session) {
        final status = session.status;
        final connected = status == McpConnectionStatus.connected;
        final connecting = status == McpConnectionStatus.connecting;
        return ConnectionActionButton(
          buttonKey: const ValueKey('mcp_connect_button'),
          target: (target, status, session.connectionKey),
          canStop: connected,
          isNarrow: isNarrow,
          label: connected
              ? (isNarrow ? context.l10n.stop : context.l10n.disconnect)
              : (connecting ? '...' : context.l10n.connect),
          onPressed: connecting
              ? null
              : () {
                  final bloc = context.read<McpBloc>();
                  final live = bloc.state.sessionFor(tabId);
                  if (live.status != status ||
                      live.connectionKey != session.connectionKey) {
                    return;
                  }
                  final tabs = context.read<TabsBloc>();
                  final current = target.currentConfig(tabs.state);
                  if (current == null) return;
                  if (connected) {
                    bloc.add(McpDisconnectRequested(tabId));
                    return;
                  }
                  final vars = activeVars();
                  bloc.add(
                    McpConnectRequested(
                      tabId: tabId,
                      canOpen: target.canOpen(tabs),
                      // Trim: a stray trailing space/newline in the URL would
                      // be percent-encoded into the path and 404 the server.
                      url: EnvironmentResolver.resolve(
                        current.url,
                        vars,
                      ).trim(),
                      // FIX I2: enabledHeaders (not headers) skips B1's
                      // user-disabled rows — HTTP send + code-gen already
                      // use it; the MCP handshake was the one consumer
                      // that still sent disabled headers unfiltered.
                      headers: EnvironmentResolver.resolveMap(
                        current.enabledHeaders,
                        vars,
                      ),
                    ),
                  );
                },
        );
      },
    );
  }
}
