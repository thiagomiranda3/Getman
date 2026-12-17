// A web build cannot host an inbound TCP listener.
import 'package:getman/features/mcp/domain/agent_server.dart';

AgentServerRepository createAgentServer({String? profilePath}) =>
    _Unsupported();

class _Unsupported implements AgentServerRepository {
  @override
  bool get supported => false;
  @override
  Future<AgentPair?> pairing() async => null;
  @override
  Future<void> forget() async {}
  @override
  Future<AgentEndpoint> start(
    AgentHandler handler, {
    AgentPair? resume,
    AgentScope? remember,
  }) => throw UnsupportedError('MCP server');
  @override
  Future<void> stop() async {}
}
