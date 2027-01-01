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

enum _Status { connecting, connected, failed, disconnected }

typedef _Frames = ({List<RealtimeFrame> frames, Object? connectionKey});

/// Live view for a WebSocket/SSE session: connection status, the message/event
/// log (direction shown by icon + label, not color alone), and — for
/// WebSocket — a composer to send messages.
class RealtimePanel extends StatelessWidget {
  const new({required this.tabId, super.key});
  final String tabId;

  _Status _status(RealtimeState state) {
    final session = state.sessionFor(tabId);
    if (session.connecting) return _Status.connecting;
    if (session.connected) return _Status.connected;
    // A rejected SSE connection may never have entered a connected state.
    return session.frames.lastOrNull?.direction == RealtimeDirection.error
        ? _Status.failed
        : _Status.disconnected;
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final kind =
        context.read<TabsBloc>().state.tabs.byId(tabId)?.config.kind ??
        RequestKind.http;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BlocSelector<RealtimeBloc, RealtimeState, _Status>(
          selector: _status,
          builder: (context, status) {
            final (banner, message) = switch (status) {
              _Status.connecting => (
                AppBannerState.info,
                context.l10n.connecting,
              ),
              _Status.connected => (
                AppBannerState.success,
                context.l10n.connected,
              ),
              _Status.failed => (
                AppBannerState.error,
                context.l10n.connectionError,
              ),
              _Status.disconnected => (
                AppBannerState.error,
                context.l10n.disconnected,
              ),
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
              child: BlocSelector<RealtimeBloc, RealtimeState, _Frames?>(
                selector: (state) {
                  final session = state.sessionFor(tabId);
                  // Each batch publishes a fresh list. Identity changes at
                  // rollover even when length and tail timestamp are equal.
                  return session.connecting && session.frames.isEmpty
                      ? null
                      : (
                          frames: session.frames,
                          connectionKey: session.connectionKey,
                        );
                },
                builder: (context, log) {
                  if (log == null) return const SizedBox.shrink();
                  final frames = log.frames;
                  if (frames.isEmpty) {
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
                  return KeyedSubtree(
                    key: ValueKey((tabId, log.connectionKey)),
                    child: context.appComponents.logView(
                      context,
                      lines: [
                        for (final f in frames)
                          AppLogLine(
                            text: f.text,
                            kind: _logKindFor(f.direction),
                            source: f,
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        if (kind == RequestKind.webSocket) ...[
          SizedBox(height: layout.tabSpacing),
          BlocSelector<
            RealtimeBloc,
            RealtimeState,
            ({bool connected, Object? connectionKey})
          >(
            selector: (state) {
              final session = state.sessionFor(tabId);
              return (
                connected: session.connected,
                connectionKey: session.connectionKey,
              );
            },
            builder: (context, session) {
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
