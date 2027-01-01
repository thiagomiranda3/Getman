// Session boundary between the native listener, MCP tools and live editor.
import 'package:getman/features/mcp/domain/agent_events.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';

typedef AgentJson = Map<String, Object?>;
typedef AgentHandler = Future<AgentJson?> Function(AgentJson message);
typedef AgentEndpoint = ({String url, String token});

typedef AgentScope = ({bool full, bool control, List<String> ids});
typedef AgentPair = ({int port, String digest, AgentScope scope});

abstract interface class AgentServerRepository {
  bool get supported;
  Future<AgentPair?> pairing();
  Future<void> forget();
  Future<AgentEndpoint> start(
    AgentHandler handler, {
    AgentPair? resume,
    AgentScope? remember,
  });
  Future<void> stop();
}

abstract interface class AgentWorkspace {
  Stream<AgentChange> get changes;
  HttpRequestTabEntity? lookup(String id);
  String? get activeId;
  Iterable<HttpRequestTabEntity> get httpTabs;
  bool hasPendingEdit(String id);
  ScriptVariableSnapshot snapshot(HttpRequestTabEntity tab);
  Future<AgentJson> preflight(
    HttpRequestTabEntity tab,
    ScriptVariableSnapshot variables,
  );
  Future<AgentJson> compare(HttpRequestTabEntity tab);
  void focus(String id);
  String playground(String id);
  void send(HttpRequestTabEntity tab, ScriptVariableSnapshot variables);
}
