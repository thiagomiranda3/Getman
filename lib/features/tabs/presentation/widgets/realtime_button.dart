// CONNECT/DISCONNECT button for WebSocket/SSE tabs; activeVars is a provider
// (not a snapshot) so press-time env resolution reads the live environment
// even though the URL bar's builder doesn't rebuild on environment changes.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/connection_action_button.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/widgets/connection_action_target.dart';
import 'package:getman/l10n/l10n.dart';

/// CONNECT / DISCONNECT button for WebSocket & SSE requests, driven by the
/// realtime connection status for this tab.
class RealtimeButton extends StatelessWidget {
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
    if (target == null ||
        (target.kind != RequestKind.webSocket &&
            target.kind != RequestKind.sse)) {
      return const SizedBox.shrink();
    }
    return BlocSelector<
      RealtimeBloc,
      RealtimeState,
      ({bool canStop, bool connecting, Object? actionKey})
    >(
      selector: (state) {
        final session = state.sessionFor(tabId);
        return (
          canStop: session.canStop,
          connecting: session.connecting,
          actionKey: session.actionKey,
        );
      },
      builder: (context, session) {
        final canStop = session.canStop;
        return ConnectionActionButton(
          buttonKey: const ValueKey('realtime_connect_button'),
          target: (target, canStop, session.actionKey),
          canStop: canStop,
          isNarrow: isNarrow,
          label: switch ((canStop, session.connecting)) {
            (false, _) => context.l10n.connect,
            _ when isNarrow => context.l10n.stop,
            (_, true) => context.l10n.cancel,
            _ => context.l10n.disconnect,
          },
          onPressed: () {
            final bloc = context.read<RealtimeBloc>();
            final live = bloc.state.sessionFor(tabId);
            if (live.canStop != canStop ||
                live.actionKey != session.actionKey) {
              return;
            }
            final tabs = context.read<TabsBloc>();
            final current = target.currentConfig(tabs.state);
            if (current == null) return;
            if (canStop) {
              bloc.add(Disconnect(tabId, connectionKey: session.actionKey));
              return;
            }
            final vars = activeVars();
            bloc.add(
              Connect(
                tabId: tabId,
                canOpen: target.canOpen(tabs),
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
