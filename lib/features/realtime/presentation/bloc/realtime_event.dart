// RealtimeBloc events: connect (WebSocket or SSE, by RequestKind), send a
// message, disconnect. FrameReceived is internal — routed through the bloc so
// state only ever changes inside an event handler.

import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:getman/core/network/realtime_frame.dart';
import 'package:getman/core/network/request_kind.dart';

abstract class RealtimeEvent extends Equatable {
  const new();
  @override
  List<Object?> get props => [];
}

class Connect extends RealtimeEvent {
  const new({
    required this.tabId,
    required this.kind,
    required this.url,
    this.headers = const {},
    this.canOpen,
  });
  final String tabId;
  final RequestKind kind;
  final String url;
  final Map<String, String> headers;

  /// Check the tab opening before taking ownership and before transport I/O.
  final bool Function()? canOpen;

  @override
  List<Object?> get props => [tabId, kind, url, headers, canOpen];
}

class SendRealtimeMessage extends RealtimeEvent {
  const new(this.tabId, this.text, {this.connectionKey, this.accepted});
  final String tabId;
  final String text;
  final Object? connectionKey;

  /// Local socket acceptance only. The remote peer may not acknowledge a frame.
  final Completer<bool>? accepted;

  @override
  List<Object?> get props => [tabId, text, connectionKey, accepted];
}

class Disconnect extends RealtimeEvent {
  const new(this.tabId, {this.connectionKey});
  final String tabId;
  final Object? connectionKey;
  @override
  List<Object?> get props => [tabId, connectionKey];
}

/// The tab closed or its request kind changed. Drop the previous session
/// and cancel pending work even if the next protocol reuses the same tab id.
class RealtimeTabsClosed extends RealtimeEvent {
  const new(this.tabIds);
  final Set<String> tabIds;
  @override
  List<Object?> get props => [tabIds];
}

/// Internal: a frame arrived on a connection's stream. Routed through the bloc
/// so state is only ever emitted from within an event handler.
class FrameReceived extends RealtimeEvent {
  const new(this.tabId, this.frame);
  final String tabId;
  final RealtimeFrame frame;
  @override
  List<Object?> get props => [tabId, frame];
}
