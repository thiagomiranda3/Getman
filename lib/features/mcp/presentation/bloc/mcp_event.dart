// McpBloc events: connect/disconnect a tab's MCP session, select the active
// tool, and request a tool call.

import 'dart:async';

import 'package:equatable/equatable.dart';

abstract class McpEvent extends Equatable {
  const new();
  @override
  List<Object?> get props => [];
}

class McpConnectRequested extends McpEvent {
  const new({
    required this.tabId,
    required this.url,
    this.headers = const {},
    this.canOpen,
  });
  final String tabId;
  final String url;
  final Map<String, String> headers;

  /// Check the tab opening before taking ownership and before transport I/O.
  final bool Function()? canOpen;

  @override
  List<Object?> get props => [tabId, url, headers, canOpen];
}

class McpDisconnectRequested extends McpEvent {
  const new(this.tabId);
  final String tabId;
  @override
  List<Object?> get props => [tabId];
}

/// The tab closed or its request kind changed. Drop the previous session
/// and cancel pending work even if the next protocol reuses the same tab id.
class McpTabsClosed extends McpEvent {
  const new(this.tabIds);
  final Set<String> tabIds;
  @override
  List<Object?> get props => [tabIds];
}

class McpToolSelected extends McpEvent {
  const new({required this.tabId, required this.toolName, this.connectionKey});
  final String tabId;
  final String toolName;
  final Object? connectionKey;
  @override
  List<Object?> get props => [tabId, toolName, connectionKey];
}

class McpToolCallRequested extends McpEvent {
  const new({
    required this.tabId,
    required this.toolName,
    required this.arguments,
    this.connectionKey,
    this.requireSelection = false,
    this.accepted,
  });
  final String tabId;
  final String toolName;
  final Map<String, dynamic> arguments;
  final Object? connectionKey;

  /// The editor invokes the selected tool. An agent can name another tool.
  final bool requireSelection;

  /// Confirms dispatch, not completion of the remote operation.
  final Completer<bool>? accepted;

  @override
  List<Object?> get props => [
    tabId,
    toolName,
    arguments,
    connectionKey,
    requireSelection,
    accepted,
  ];
}
