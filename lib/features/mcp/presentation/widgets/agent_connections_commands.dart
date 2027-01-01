// Live WebSocket, SSE and MCP session controls.
part of 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';

extension _ConnectionsCommands on _Editor {
  Future<AgentJson> _connection() async {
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
        final s = rt.state.sessionFor(id);
        if (c.kind != RequestKind.webSocket || !s.connected) {
          throw const FormatException('WebSocket disconnected');
        }
        final accepted = Completer<bool>();
        rt.add(
          SendRealtimeMessage(
            id,
            args.require('text'),
            connectionKey: s.connectionKey,
            accepted: accepted,
          ),
        );
        if (!await accepted.future) {
          throw const FormatException('WebSocket disconnected');
        }
      case 'call':
        final s = mcp.state.sessionFor(id);
        if (!isMcp || !s.tools.any((tool) => tool.name == name)) {
          throw const FormatException('Unknown MCP tool');
        }
        if (s.calling) throw const FormatException('MCP call in progress');
        final accepted = Completer<bool>();
        mcp.add(
          McpToolCallRequested(
            tabId: id,
            toolName: name,
            connectionKey: s.connectionKey,
            accepted: accepted,
            arguments: resolveMcpArguments(
              args['arguments'] as AgentJson? ?? {},
              vars,
            ),
          ),
        );
        if (!await accepted.future) {
          if (mcp.state.sessionFor(id).calling) {
            throw const FormatException('MCP call in progress');
          }
          throw const FormatException('MCP session changed');
        }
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
