// RealtimeBloc state: per-tab connection status + capped message/event log
// (frames), keyed by tabId.

import 'package:equatable/equatable.dart';
import 'package:getman/core/network/realtime_frame.dart';

const _unchanged = Object();

/// The realtime session for one tab: connection status + message/event log.
class RealtimeSession extends Equatable {
  const new({
    this.connected = false,
    this.handshakeKey,
    this.frames = const [],
    this.connectionKey,
  }) : assert(
         handshakeKey == null || !connected,
         'A pending socket cannot send',
       );
  final bool connected;

  /// A pending WebSocket upgrade does not yet own the log or composer.
  final Object? handshakeKey;
  bool get connecting => handshakeKey != null;
  bool get canStop => connecting || connected;

  /// Pending CANCEL and the resulting DISCONNECT target the same transport.
  Object? get actionKey => handshakeKey ?? connectionKey;

  final List<RealtimeFrame> frames;

  /// Local identity of the connection that owns the log and any unsent text.
  /// A closed socket keeps both available until replaced or the tab is closed.
  final Object? connectionKey;

  RealtimeSession copyWith({
    bool? connected,
    Object? handshakeKey = _unchanged,
    List<RealtimeFrame>? frames,
  }) => RealtimeSession(
    connected: connected ?? this.connected,
    handshakeKey: identical(handshakeKey, _unchanged)
        ? this.handshakeKey
        : handshakeKey,
    frames: frames ?? this.frames,
    connectionKey: connectionKey,
  );

  @override
  List<Object?> get props => [connected, handshakeKey, frames, connectionKey];
}

class RealtimeState extends Equatable {
  const new({this.sessions = const {}});

  /// Sessions keyed by tabId.
  final Map<String, RealtimeSession> sessions;

  RealtimeSession sessionFor(String tabId) =>
      sessions[tabId] ?? const RealtimeSession();

  RealtimeState withSession(String tabId, RealtimeSession session) =>
      RealtimeState(sessions: {...sessions, tabId: session});

  RealtimeState without(String tabId) {
    final next = Map<String, RealtimeSession>.of(sessions)..remove(tabId);
    return RealtimeState(sessions: next);
  }

  @override
  List<Object?> get props => [sessions];
}
