// CONNECT/DISCONNECT button for WebSocket/SSE tabs; activeVars is a provider
// (not a snapshot) so press-time env resolution reads the live environment
// even though the URL bar's builder doesn't rebuild on environment changes.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/connection_action_button.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/l10n/l10n.dart';

/// CONNECT / DISCONNECT button for WebSocket & SSE requests, driven by the
/// realtime connection status for this tab.
class RealtimeButton extends StatelessWidget {
  const new({
    required this.tabId,
    required this.config,
    required this.isNarrow,
    required this.activeVars,
    super.key,
  });
  final String tabId;
  final HttpRequestConfigEntity config;
  final bool isNarrow;
  // A provider, not a snapshot: the URL bar's buildWhen never fires on
  // environment changes, so a captured Map would resolve against whatever
  // environment was active at the last rebuild, not the one active at press
  // time. Call this inside onPressed only.
  final Map<String, String> Function() activeVars;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<RealtimeBloc, RealtimeState>(
      buildWhen: (p, n) =>
          p.sessionFor(tabId).connected != n.sessionFor(tabId).connected ||
          p.sessionFor(tabId).actionKey != n.sessionFor(tabId).actionKey,
      builder: (context, rt) {
        final session = rt.sessionFor(tabId);
        final canStop = session.canStop;
        return ConnectionActionButton(
          buttonKey: const ValueKey('realtime_connect_button'),
          target: (tabId, canStop, session.actionKey),
          canStop: canStop,
          isNarrow: isNarrow,
          label: switch (session) {
            _ when isNarrow && canStop => context.l10n.stop,
            RealtimeSession(connecting: true) => context.l10n.cancel,
            RealtimeSession(connected: true) => context.l10n.disconnect,
            _ => context.l10n.connect,
          },
          onPressed: () {
            final bloc = context.read<RealtimeBloc>();
            final live = bloc.state.sessionFor(tabId);
            if (live.canStop != canStop ||
                live.actionKey != session.actionKey) {
              return;
            }
            if (canStop) {
              bloc.add(Disconnect(tabId, connectionKey: session.actionKey));
              return;
            }
            // Read the tab's current config at press time. The URL bar does
            // not rebuild on URL edits (perf), so the constructor-captured
            // [config] can carry a stale URL; fall back to it only if the tab
            // is gone.
            final current =
                context.read<TabsBloc>().state.tabs.byId(tabId)?.config ??
                config;
            final vars = activeVars();
            bloc.add(
              Connect(
                tabId: tabId,
                kind: current.kind,
                url: EnvironmentResolver.resolve(current.url, vars),
                // FIX I2: enabledHeaders (not headers) skips B1's
                // user-disabled rows — HTTP send + code-gen already use
                // it; the realtime handshake was the one consumer that
                // still sent disabled headers unfiltered.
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
