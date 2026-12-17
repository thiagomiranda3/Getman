// Live WebSocket, SSE and MCP session controls.
part of 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';

extension _ConnectionsCommands on _Editor {
  AgentJson _connection() {
    final t = tab;
    final id = t.tabId;
    final c = t.config;
    if (c.kind == RequestKind.http) {
      throw const FormatException('Use getman_request_send');
    }
    final vars = workspace.snapshot(t).resolved;
    final mcp = ctx.read<McpBloc>();
    final rt = ctx.read<RealtimeBloc>();
    final isMcp = c.kind == RequestKind.mcp;
    switch (action) {
      case 'connect':
        final url = EnvironmentResolver.resolve(c.url, vars);
        final headers = EnvironmentResolver.resolveMap(c.enabledHeaders, vars);
        if (isMcp) {
          mcp.add(McpConnectRequested(tabId: id, url: url, headers: headers));
        } else {
          rt.add(Connect(tabId: id, kind: c.kind, url: url, headers: headers));
        }
      case 'disconnect':
        if (isMcp) {
          mcp.add(McpDisconnectRequested(id));
        } else {
          rt.add(Disconnect(id));
        }
      case 'send':
        if (c.kind != RequestKind.webSocket ||
            !rt.state.sessionFor(id).connected) {
          throw const FormatException('WebSocket disconnected');
        }
        rt.add(SendRealtimeMessage(id, args.require('text')));
      case 'call':
        if (!isMcp ||
            !mcp.state.sessionFor(id).tools.any((tool) => tool.name == name)) {
          throw const FormatException('Unknown MCP tool');
        }
        mcp.add(
          McpToolCallRequested(
            tabId: id,
            toolName: name,
            arguments: resolveMcpArguments(
              args['arguments'] as AgentJson? ?? {},
              vars,
            ),
          ),
        );
      case 'inspect':
        if (isMcp) {
          final s = mcp.state.sessionFor(id);
          return {
            'status': s.status.name,
            'calling': s.calling,
            'tools': [
              for (final tool in s.tools)
                {'name': tool.name, 'schema': tool.inputSchema},
            ],
            'result': s.lastResult?.textBlocks,
            'failure': s.errorMessage,
          };
        }
        final s = rt.state.sessionFor(id);
        return {
          'connected': s.connected,
          'frames': [
            for (final f in s.frames.reversed.take(50))
              {'direction': f.direction.name, 'text': f.text},
          ],
        };
    }
    return {'dispatched': true};
  }
}
