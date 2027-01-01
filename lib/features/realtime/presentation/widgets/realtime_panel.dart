// Live WebSocket/SSE view for one tab; see class doc below. The composer
// (send box) only renders for WebSocket — SSE is receive-only.

import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/realtime_frame.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/workspace_surface.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/l10n/l10n.dart';

AppLogLineKind _logKindFor(RealtimeDirection d) => switch (d) {
  RealtimeDirection.incoming => AppLogLineKind.incoming,
  RealtimeDirection.outgoing => AppLogLineKind.outgoing,
  RealtimeDirection.open => AppLogLineKind.open,
  RealtimeDirection.close => AppLogLineKind.close,
  RealtimeDirection.error => AppLogLineKind.error,
};

/// Live view for a WebSocket/SSE session: connection status, the message/event
/// log (direction shown by icon + label, not color alone), and — for
/// WebSocket — a composer to send messages.
class RealtimePanel extends StatelessWidget {
  const new({required this.tabId, super.key});
  final String tabId;

  /// Rebuilds only when this tab's connection status flips.
  bool _connectedChanged(RealtimeState p, RealtimeState n) =>
      p.sessionFor(tabId).connected != n.sessionFor(tabId).connected ||
      p.sessionFor(tabId).connecting != n.sessionFor(tabId).connecting;

  /// A published batch replaces the list. At the rolling cap a close can
  /// have both the same timestamp and the same index as the previous tail.
  bool _framesChanged(RealtimeState p, RealtimeState n) =>
      !identical(p.sessionFor(tabId).frames, n.sessionFor(tabId).frames) ||
      (n.sessionFor(tabId).frames.isEmpty && _connectedChanged(p, n));

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final kind =
        context.read<TabsBloc>().state.tabs.byId(tabId)?.config.kind ??
        RequestKind.http;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BlocBuilder<RealtimeBloc, RealtimeState>(
          buildWhen: _connectedChanged,
          builder: (context, state) {
            final session = state.sessionFor(tabId);
            final (banner, message) = switch (session) {
              RealtimeSession(connecting: true) => (
                AppBannerState.info,
                context.l10n.connecting,
              ),
              RealtimeSession(connected: true) => (
                AppBannerState.success,
                context.l10n.connected,
              ),
              _
                  when session.frames.lastOrNull?.direction ==
                      RealtimeDirection.error =>
                (AppBannerState.error, context.l10n.connectionError),
              _ => (AppBannerState.error, context.l10n.disconnected),
            };
            return context.appComponents.statusBanner(
              context,
              state: banner,
              message: message,
            );
          },
        ),
        SizedBox(height: layout.tabSpacing),
        Expanded(
          child: RepaintBoundary(
            child: WorkspaceSurface(
              child: BlocBuilder<RealtimeBloc, RealtimeState>(
                buildWhen: _framesChanged,
                builder: (context, state) {
                  final session = state.sessionFor(tabId);
                  final frames = session.frames;
                  if (frames.isEmpty) {
                    if (session.connecting) return const SizedBox.shrink();
                    return Center(
                      child: Text(
                        kind == RequestKind.sse
                            ? context.l10n.connectForEvents
                            : context.l10n.connectForMessages,
                        style: TextStyle(
                          fontSize: layout.fontSizeNormal,
                          fontWeight: context.appTypography.titleWeight,
                          color: Theme.of(context).colorScheme.onSurface
                              .withValues(alpha: 0.5),
                        ),
                      ),
                    );
                  }
                  return context.appComponents.logView(
                    context,
                    lines: [
                      for (final f in frames)
                        AppLogLine(
                          text: f.text,
                          kind: _logKindFor(f.direction),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        if (kind == RequestKind.webSocket) ...[
          SizedBox(height: layout.tabSpacing),
          BlocBuilder<RealtimeBloc, RealtimeState>(
            buildWhen: (p, n) =>
                _connectedChanged(p, n) ||
                p.sessionFor(tabId).connectionKey !=
                    n.sessionFor(tabId).connectionKey,
            builder: (context, state) {
              final session = state.sessionFor(tabId);
              return _WebSocketComposer(
                key: ValueKey((tabId, session.connectionKey)),
                tabId: tabId,
                connected: session.connected,
                connectionKey: session.connectionKey,
              );
            },
          ),
        ],
      ],
    );
  }
}

/// A fresh connection replaces the whole entry, including any pending tap.
/// Ordinary frame batches leave the text field and keyboard focus alone.
class _WebSocketComposer extends StatefulWidget {
  const new({
    required super.key,
    required this.tabId,
    required this.connected,
    required this.connectionKey,
  });

  final String tabId;
  final bool connected;
  final Object? connectionKey;

  @override
  State<_WebSocketComposer> createState() => _WebSocketComposerState();
}

class _WebSocketComposerState extends State<_WebSocketComposer> {
  // Weak local identity. A closed tab or a replaced connection never restores
  // another draft, even if it reuses the same tab id, URL and server metadata.
  static final _drafts = Expando<TextEditingValue>();
  late final TextEditingController _composer;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    final key = widget.connectionKey;
    final draft = key == null ? null : _drafts[key];
    _composer = TextEditingController.fromValue(
      draft?.copyWith(composing: TextRange.empty),
    );
    if (key != null) {
      _composer.addListener(() {
        _drafts[key] = _composer.text.isEmpty ? null : _composer.value;
      });
    }
  }

  @override
  void dispose() {
    _composer.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!mounted || _sending || !widget.connected || _composer.text.isEmpty) {
      return;
    }
    final tab = context.read<TabsBloc>().state.activeTab;
    if (tab?.tabId != widget.tabId ||
        tab?.config.kind != RequestKind.webSocket) {
      return;
    }
    final bloc = context.read<RealtimeBloc>();
    final session = bloc.state.sessionFor(widget.tabId);
    final key = widget.connectionKey;
    if (!session.connected || !identical(key, session.connectionKey)) return;
    final value = _composer.value;
    final accepted = Completer<bool>();
    _sending = true;
    bloc.add(
      SendRealtimeMessage(
        widget.tabId,
        value.text,
        connectionKey: key,
        accepted: accepted,
      ),
    );
    final sent = await accepted.future;
    _sending = false;
    if (!sent) return;
    // An edit or a remount can race the bloc's acceptance. Clear only the
    // exact draft handed to the socket, never text typed after submission.
    if (mounted && identical(_composer.value, value)) {
      _composer.clear();
    } else if (key != null && identical(_drafts[key], value)) {
      _drafts[key] = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return Row(
      children: [
        Expanded(
          child: TextField(
            key: const ValueKey('realtime_message_input'),
            controller: _composer,
            enabled: widget.connected,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              hintText: context.l10n.message,
              isDense: true,
            ),
            onSubmitted: (_) => _send(),
          ),
        ),
        SizedBox(width: layout.tabSpacing),
        context.appDecoration.wrapInteractive(
          child: ElevatedButton(
            key: const ValueKey('realtime_send_button'),
            onPressed: widget.connected ? _send : null,
            child: Text(
              context.l10n.send,
              style: TextStyle(fontWeight: context.appTypography.displayWeight),
            ),
          ),
        ),
      ],
    );
  }
}
