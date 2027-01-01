// Realtime (WebSocket/SSE) bloc-over-service — no domain/data split by design
// (see CLAUDE.md's realtime feature note). Owns one live RealtimeConnection
// per tab; frames from each connection's stream are buffered and flushed as a
// single _FramesBatchReceived event per 16ms coalescing window so a
// high-frequency stream causes ~1 state emission per frame at 60fps instead of
// one per message. Connections are closed on disconnect, on reconnect for the
// same tab, and on bloc close (mirrors TabsBloc's request-manager teardown).
// Each connection has its own identity. Reopening a tab restores its id,
// but cannot make an old connect or queued frame batch current again.

import 'dart:async';
import 'dart:collection';
import 'dart:developer';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/realtime_frame.dart';
import 'package:getman/core/network/realtime_service.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_state.dart';

/// Internal: a batch of frames buffered from a connection's stream within one
/// coalescing window, dispatched as a single event so a high-frequency stream
/// causes one state emission (and one list copy) per window instead of per
/// frame. Private to this file — never part of the public event API.
class _FramesBatchReceived extends RealtimeEvent {
  const new(this.tabId, this.epoch);
  final String tabId;

  /// The identity of the connection that delivered the frames.
  final Object epoch;
  @override
  List<Object?> get props => [tabId, epoch];
}

/// Owns live WebSocket/SSE connections per tab and their message logs. Mirrors
/// the TabsBloc request-manager teardown discipline: every connection is closed
/// on disconnect, on a new connect for the same tab, and on bloc close.
class RealtimeBloc extends Bloc<RealtimeEvent, RealtimeState> {
  new({required this._service}) : super(const RealtimeState()) {
    on<Connect>(_onConnect);
    on<SendRealtimeMessage>(_onSend);
    on<Disconnect>(_onDisconnect);
    on<RealtimeTabsClosed>(_onTabsClosed);
    on<FrameReceived>(_onFrame);
    on<_FramesBatchReceived>(_onFramesBatch);
  }
  final RealtimeService _service;

  static const int _maxFrames = 500;

  /// Frames are coalesced over this window: an SSE/WebSocket firehose emits one
  /// state per window (~1 frame at 60 fps) rather than one per message.
  static const Duration _coalesceWindow = Duration(milliseconds: 16);

  final Map<String, RealtimeConnection> _connections = {};
  final Map<String, StreamSubscription<RealtimeFrame>> _subs = {};

  /// Even one network chunk can deliver more than a full log before the
  /// timer runs. Keep only the entries that can survive the next flush.
  final Map<String, ListQueue<RealtimeFrame>> _pending = {};
  final Map<String, Timer> _flushTimers = {};

  // Reopen reuses tab ids. Fresh identities can be forgotten on close
  // without ever matching a previous connection's pending work.
  final Map<String, Object> _epochs = {};

  bool _current(String id, Object epoch) =>
      !isClosed && identical(_epochs[id], epoch);

  Future<void> _onConnect(Connect event, Emitter<RealtimeState> emit) async {
    if (isClosed || event.canOpen?.call() == false) return;
    final id = event.tabId;
    final epoch = Object();
    await _disconnect(
      id,
      emit,
      next: epoch,
      connecting: event.kind == RequestKind.webSocket,
    );
    if (!_current(id, epoch)) return;
    // A queued close or protocol switch can beat the teardown listener.
    if (event.canOpen?.call() == false) {
      return await _onTabsClosed(RealtimeTabsClosed({id}), emit);
    }
    final RealtimeConnection conn;
    try {
      conn = event.kind == RequestKind.sse
          ? _service.connectSse(event.url, headers: event.headers)
          : _service.connectWebSocket(
              _normalizeWsUrl(event.url),
              headers: event.headers,
            );
    } on Object catch (e) {
      // Invalid schemes can throw synchronously on desktop.
      return await _connectFailed(id, e.toString(), emit);
    }
    _connections[id] = conn;
    _subs[id] = conn.frames.listen((f) => _bufferFrame(id, f, epoch));
    if (conn is WebSocketConnection) {
      // Subscribe before awaiting the upgrade so the first message survives.
      // A provisional 'Connecting' frame must never re-enable SEND, and the
      // transport can report the same failure via both ready and frames.
      _subs[id]!.pause();
      try {
        await conn.ready;
      } on Object {
        if (!_current(id, epoch)) return;
        return await _connectFailed(id, 'WebSocket handshake failed', emit);
      }
      if (!_current(id, epoch)) return;
      _subs[id]!.resume();
    }
    emit(
      state.withSession(
        id,
        RealtimeSession(connected: true, connectionKey: epoch),
      ),
    );
  }

  /// A failed attempt never owned the previous log or its unsent draft.
  Future<void> _connectFailed(
    String id,
    String message,
    Emitter<RealtimeState> emit,
  ) {
    final closing = _teardown(id);
    final prior = state.sessionFor(id);
    emit(
      state.withSession(
        id,
        prior.copyWith(
          handshakeKey: null,
          frames: _latest(prior.frames, [RealtimeFrame.error(message)]),
        ),
      ),
    );
    return closing;
  }

  /// Normalizes an `http(s)` scheme to `ws(s)` for WebSocket connects —
  /// Postman does the same, and dart:io's `WebSocket.connect` throws on any
  /// non-ws scheme. Anything else (already `ws://`, or unparseable) passes
  /// through for the connector to reject via [_onConnect]'s try/catch.
  static String _normalizeWsUrl(String url) {
    final trimmed = url.trim();
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://')) return 'ws://${trimmed.substring(7)}';
    if (lower.startsWith('https://')) return 'wss://${trimmed.substring(8)}';
    return trimmed;
  }

  Future<void> _onSend(
    SendRealtimeMessage event,
    Emitter<RealtimeState> emit,
  ) async {
    final id = event.tabId;
    final connection = _connections[id];
    final key = event.connectionKey;
    if (connection == null ||
        !state.sessionFor(id).connected ||
        (key != null && !_current(id, key)) ||
        _terminal(_pending[id]?.last.direction)) {
      event.accepted?.complete(false);
      return;
    }
    try {
      connection.send(event.text);
    } on Object {
      // The sink can be closed before the close frame reaches the bloc.
      // The composer retains its text on rejection.
      event.accepted?.complete(false);
      await _disconnect(id, emit);
      return;
    }
    event.accepted?.complete(true);
  }

  Future<void> _onDisconnect(
    Disconnect event,
    Emitter<RealtimeState> emit,
  ) async {
    final key = event.connectionKey;
    if (key != null && !_current(event.tabId, key)) return;
    await _disconnect(event.tabId, emit);
  }

  /// Revoke SEND and retain the last batch before waiting on a slow close.
  /// A new session can take over while the old socket is still draining.
  Future<void> _disconnect(
    String id,
    Emitter<RealtimeState> emit, {
    Object? next,
    bool connecting = false,
  }) {
    final session = state.sessionFor(id);
    final pending = _pending.remove(id);
    final closing = _teardown(id, next: next);
    final handshakeKey = connecting ? next : null;
    if (session.connected ||
        session.handshakeKey != handshakeKey ||
        pending != null) {
      emit(
        state.withSession(
          id,
          session.copyWith(
            connected: false,
            handshakeKey: handshakeKey,
            frames: pending == null
                ? session.frames
                : _latest(session.frames, pending),
          ),
        ),
      );
    }
    return closing;
  }

  /// A tab that has closed or changed protocol no longer owns this session.
  Future<void> _onTabsClosed(
    RealtimeTabsClosed event,
    Emitter<RealtimeState> emit,
  ) async {
    // Remove every owner before waiting on a slow transport. A reopened
    // tab or the new protocol may connect while these resources drain.
    final closing = <Future<void>>[];
    var next = state;
    for (final tabId in event.tabIds) {
      closing.add(_teardown(tabId));
      if (next.sessions.containsKey(tabId)) next = next.without(tabId);
    }
    if (next != state) emit(next);
    await Future.wait(closing);
  }

  /// Buffers a stream frame and arms a single coalescing timer per tab. Frames
  /// arriving within [_coalesceWindow] flush together as one batch event.
  void _bufferFrame(String tabId, RealtimeFrame frame, Object epoch) {
    if (!_current(tabId, epoch)) return;
    final pending = _pending[tabId] ??= ListQueue<RealtimeFrame>();
    // An error can be followed immediately by a synthetic close, or by
    // stale data already queued in the transport. Preserve the reason.
    if (pending.isNotEmpty && _terminal(pending.last.direction)) return;
    if (pending.length == _maxFrames) pending.removeFirst();
    pending.addLast(frame);
    if (_terminal(frame.direction)) {
      _flushTimers.remove(tabId)?.cancel();
      add(_FramesBatchReceived(tabId, epoch));
      return;
    }
    _flushTimers[tabId] ??= Timer(_coalesceWindow, () {
      if (!_current(tabId, epoch)) return;
      _flushTimers.remove(tabId);
      // Keep the batch available to a disconnect already in the event queue.
      add(_FramesBatchReceived(tabId, epoch));
    });
  }

  static bool _terminal(RealtimeDirection? direction) =>
      direction == RealtimeDirection.close ||
      direction == RealtimeDirection.error;

  void _onFrame(FrameReceived event, Emitter<RealtimeState> emit) {
    _appendFrames(event.tabId, [event.frame], emit);
  }

  Future<void> _onFramesBatch(
    _FramesBatchReceived event,
    Emitter<RealtimeState> emit,
  ) async {
    // A batch flushed before a teardown can still be in the event queue when
    // Disconnect/Connect/RealtimeTabsClosed processes — appending it then
    // would flip `connected` true with no live connection, or inject dead
    // frames into a fresh session. Stale epoch ⇒ drop.
    if (!_current(event.tabId, event.epoch)) return;
    final batch = _pending[event.tabId];
    if (batch == null) return;
    if (_terminal(batch.last.direction)) {
      await _disconnect(event.tabId, emit);
      return;
    }
    _pending.remove(event.tabId);
    _appendFrames(event.tabId, batch, emit);
  }

  /// Appends [incoming] to the tab's log (one list copy), re-applies the
  /// [_maxFrames] cap, and derives `connected` from the last frame — matching
  /// the per-frame semantics applied sequentially.
  void _appendFrames(
    String tabId,
    Iterable<RealtimeFrame> incoming,
    Emitter<RealtimeState> emit,
  ) {
    if (incoming.isEmpty) return;
    final session = state.sessionFor(tabId);
    if (session.connecting) return;
    final capped = _latest(session.frames, incoming);
    final connected = !_terminal(incoming.last.direction);
    emit(
      state.withSession(
        tabId,
        session.copyWith(connected: connected, frames: capped),
      ),
    );
  }

  /// Incoming is a bounded queue or a single frame. Never copy entries
  /// that are about to fall off the left edge of the log.
  static List<RealtimeFrame> _latest(
    List<RealtimeFrame> previous,
    Iterable<RealtimeFrame> incoming,
  ) {
    final overflow = previous.length + incoming.length - _maxFrames;
    return [...previous.skip(overflow > 0 ? overflow : 0), ...incoming];
  }

  // A peer that has already gone away may reject the final close. Keep
  // its original error and continue releasing every independent resource.
  static Future<void> _release(Future<void> Function() close) async {
    try {
      await close();
    } on Object catch (error) {
      log(
        'Realtime cleanup failed (${error.runtimeType})',
        name: 'RealtimeBloc',
      );
    }
  }

  // Transfer ownership and detach resources before the first await.
  Future<void> _teardown(String tabId, {Object? next}) async {
    if (next == null) {
      _epochs.remove(tabId);
    } else {
      _epochs[tabId] = next;
    }
    _flushTimers.remove(tabId)?.cancel();
    _pending.remove(tabId);
    final sub = _subs.remove(tabId);
    final connection = _connections.remove(tabId);
    await Future.wait([
      if (sub != null) _release(sub.cancel),
      if (connection != null) _release(connection.close),
    ]);
  }

  @override
  Future<void> close() async {
    _epochs.clear();
    for (final timer in _flushTimers.values) {
      timer.cancel();
    }
    _flushTimers.clear();
    _pending.clear();
    final subs = [..._subs.values];
    final conns = [..._connections.values];
    _subs.clear();
    _connections.clear();
    // Close the event intake before a queued connect can acquire a new
    // transport. Start every teardown even if one peer is slow to release.
    await Future.wait<void>([
      super.close(),
      for (final sub in subs) _release(sub.cancel),
      for (final conn in conns) _release(conn.close),
    ]);
  }
}
