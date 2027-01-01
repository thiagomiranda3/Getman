// MCP bloc: see class doc below for the per-tab connection ownership and
// teardown discipline (mirrors RealtimeBloc).

import 'dart:developer';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/network/mcp_service.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_event.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_state.dart';

/// Owns one live [McpConnection] per tab and its derived state. Mirrors
/// RealtimeBloc's teardown discipline: a connection is closed on disconnect, on
/// reconnect for the same tab, on protocol change and on bloc close.
/// A late handshake, tool list or call must belong to this exact connection.
class McpBloc extends Bloc<McpEvent, McpState> {
  new({required this._service}) : super(const McpState()) {
    on<McpConnectRequested>(_onConnect);
    on<McpDisconnectRequested>(_onDisconnect);
    on<McpTabsClosed>(_onTabsClosed);
    on<McpToolSelected>(_onToolSelected);
    on<McpToolCallRequested>(_onCallTool);
  }

  final McpService _service;
  final Map<String, McpConnection> _connections = {};
  final _opening = <String, NetworkCancelHandle>{};

  // Reopen reuses tab ids. Fresh identities can be forgotten on close
  // without ever matching a previous connection's pending work.
  final Map<String, Object> _epochs = {};

  bool _current(String id, Object epoch) =>
      !isClosed && identical(_epochs[id], epoch);

  Future<void> _onConnect(
    McpConnectRequested event,
    Emitter<McpState> emit,
  ) async {
    if (isClosed || event.canOpen?.call() == false) return;
    final epoch = Object();
    final closing = _teardown(event.tabId, next: epoch);
    emit(
      state.withSession(
        event.tabId,
        const McpTabSession(status: McpConnectionStatus.connecting),
      ),
    );
    await closing;
    if (!_current(event.tabId, epoch)) return;
    // A queued close or protocol switch can beat the teardown listener.
    if (event.canOpen?.call() == false) {
      return await _onTabsClosed(McpTabsClosed({event.tabId}), emit);
    }
    try {
      final handle = _opening[event.tabId] = NetworkCancelHandle();
      final conn = await _service.connect(
        event.url,
        headers: event.headers,
        cancelHandle: handle,
      );
      if (!_current(event.tabId, epoch)) {
        // Superseded while the handshake was in flight — the bloc closed, or
        // the TAB closed/disconnected/reconnected (the old isClosed-only
        // guard covered just the first case and let a ghost session be
        // emitted after McpTabsClosed tore the tab down). The connection was
        // never stored, so close it here or it leaks.
        await conn.close();
        return;
      }
      _opening.remove(event.tabId);
      _connections[event.tabId] = conn;
      final tools = await conn.listTools();
      if (!_current(event.tabId, epoch)) {
        // The conn WAS stored before listTools, so whichever teardown bumped
        // the epoch (or bloc close) already removed and closed it — just
        // don't emit for the dead generation.
        return;
      }
      final serverLabel =
          '${conn.session.serverName} (${conn.session.protocolVersion})';
      emit(
        state.withSession(
          event.tabId,
          McpTabSession(
            status: McpConnectionStatus.connected,
            connectionKey: epoch,
            session: conn.session,
            tools: tools,
            log: [
              'Connected to $serverLabel',
              'Listed ${tools.length} tool(s)',
            ],
          ),
        ),
      );
    } on Object catch (e) {
      if (!_current(event.tabId, epoch)) return;
      log('MCP connect failed: $e', name: 'McpBloc');
      // listTools may fail after storing the connection. Protect the
      // replacement session if it arrives during cleanup.
      final cleanup = Object();
      await _teardown(event.tabId, next: cleanup);
      if (!_current(event.tabId, cleanup)) return;
      _epochs.remove(event.tabId);
      emit(
        state.withSession(
          event.tabId,
          McpTabSession(
            status: McpConnectionStatus.error,
            errorMessage: e.toString(),
            log: ['Connect failed: $e'],
          ),
        ),
      );
    }
  }

  Future<void> _onDisconnect(
    McpDisconnectRequested event,
    Emitter<McpState> emit,
  ) async {
    final closing = _teardown(event.tabId);
    emit(state.withSession(event.tabId, const McpTabSession()));
    await closing;
  }

  /// A tab that has closed or changed protocol no longer owns this session.
  Future<void> _onTabsClosed(
    McpTabsClosed event,
    Emitter<McpState> emit,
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

  void _onToolSelected(McpToolSelected event, Emitter<McpState> emit) {
    final s = state.sessionFor(event.tabId);
    final key = event.connectionKey;
    if (s.status != McpConnectionStatus.connected ||
        (key != null && !_current(event.tabId, key))) {
      return;
    }
    // Re-tapping the already-selected tool chip must NOT wipe the displayed
    // result (the old always-replace copyWith cleared it on every select). A
    // CHANGE of tool does clear lastResult + errorMessage: both describe the
    // previously selected tool's call, and keeping them under a different
    // tool's argument form would misattribute the output.
    final toolChanged = s.selectedTool != event.toolName;
    emit(
      state.withSession(
        event.tabId,
        toolChanged
            ? s.copyWith(
                selectedTool: event.toolName,
                lastResult: null,
                errorMessage: null,
              )
            : s.copyWith(selectedTool: event.toolName),
      ),
    );
  }

  Future<void> _onCallTool(
    McpToolCallRequested event,
    Emitter<McpState> emit,
  ) async {
    final conn = _connections[event.tabId];
    final epoch = _epochs[event.tabId];
    final base = state.sessionFor(event.tabId);
    // The button and the agent share one result slot per tab. Recheck here
    // since a second caller or a disconnect can already be in the queue.
    if (conn == null ||
        epoch == null ||
        base.status != McpConnectionStatus.connected ||
        base.calling ||
        (event.connectionKey != null &&
            !identical(epoch, event.connectionKey)) ||
        (event.requireSelection && base.selectedTool != event.toolName)) {
      event.accepted?.complete(false);
      return;
    }
    emit(
      state.withSession(
        event.tabId,
        // Keep the previous result only on retry of the same tool.
        base.copyWith(
          calling: true,
          selectedTool: event.toolName,
          lastResult: base.selectedTool == event.toolName
              ? base.lastResult
              : null,
          errorMessage: null,
        ),
      ),
    );
    event.accepted?.complete(true);
    try {
      final result = await conn.callTool(event.toolName, event.arguments);
      // The tab may have closed/disconnected/reconnected while the call was
      // in flight — emitting then would resurrect a session for a dead tab
      // (or clobber a deliberate disconnect reset).
      if (!_current(event.tabId, epoch)) return;
      final after = state.sessionFor(event.tabId);
      emit(
        state.withSession(
          event.tabId,
          after.copyWith(
            calling: false,
            lastResult: after.selectedTool == event.toolName ? result : null,
            log: [...after.log, 'Called ${event.toolName}'],
          ),
        ),
      );
    } on Object catch (e) {
      if (!_current(event.tabId, epoch)) return;
      // Exceptions can echo input arguments. The full-access inspector
      // keeps its failure field, but neither visible nor developer logs do.
      log('MCP tool call failed', name: 'McpBloc');
      final after = state.sessionFor(event.tabId);
      emit(
        state.withSession(
          event.tabId,
          after.copyWith(
            calling: false,
            errorMessage: after.selectedTool == event.toolName
                ? e.toString()
                : null,
            log: [...after.log, 'Call failed: ${event.toolName}'],
          ),
        ),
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
    _opening.remove(tabId)?.cancel();
    await _connections.remove(tabId)?.close();
  }

  @override
  Future<void> close() async {
    _epochs.clear();
    for (final handle in _opening.values) {
      handle.cancel();
    }
    _opening.clear();
    final conns = [..._connections.values];
    _connections.clear();
    // Close the event intake before a queued connect can acquire a new
    // transport. Start every teardown even if one peer is slow to release.
    await Future.wait<void>([
      super.close(),
      for (final conn in conns) Future<void>.sync(conn.close),
    ]);
  }
}
