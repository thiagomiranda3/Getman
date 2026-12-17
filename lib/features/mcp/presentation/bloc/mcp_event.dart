// McpBloc events: connect/disconnect a tab's MCP session, select the active
// tool, and request a tool call.

import 'package:equatable/equatable.dart';

abstract class McpEvent extends Equatable {
  const new();
  @override
  List<Object?> get props => [];
}

class McpConnectRequested extends McpEvent {
  const new({required this.tabId, required this.url, this.headers = const {}});
  final String tabId;
  final String url;
  final Map<String, String> headers;
  @override
  List<Object?> get props => [tabId, url, headers];
}

class McpDisconnectRequested extends McpEvent {
  const new(this.tabId);
  final String tabId;
  @override
  List<Object?> get props => [tabId];
}

/// Request tabs were CLOSED (dispatched by `TabCloseTeardownListener`): tear
/// down any live connection for these ids and drop their session entries —
/// unlike [McpDisconnectRequested], no tab remains to show a session for.
class McpTabsClosed extends McpEvent {
  const new(this.tabIds);
  final Set<String> tabIds;
  @override
  List<Object?> get props => [tabIds];
}

class McpToolSelected extends McpEvent {
  const new({required this.tabId, required this.toolName});
  final String tabId;
  final String toolName;
  @override
  List<Object?> get props => [tabId, toolName];
}

class McpToolCallRequested extends McpEvent {
  const new({
    required this.tabId,
    required this.toolName,
    required this.arguments,
  });
  final String tabId;
  final String toolName;
  final Map<String, dynamic> arguments;
  @override
  List<Object?> get props => [tabId, toolName, arguments];
}
