// Explicit metric allowlist. Never serialize configs, arbitrary error strings,
// paths, headers, console messages, user test names or response data.
import 'package:getman/core/network/http_methods.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';

String agentMethod(HttpRequestTabEntity tab) =>
    HttpMethods.all.contains(tab.config.method) ? tab.config.method : 'other';

AgentJson responseMetrics(HttpResponseEntity response) => {
  'status': response.statusCode,
  'durationMs': response.durationMs,
  'bytes': knownResponseSizeBytes(response),
};

AgentJson diagnoseTab(HttpRequestTabEntity tab) {
  final outcome = tab.scriptExecutionResult;
  final error = outcome?.error;
  final tests = [
    ...?outcome?.preRequest?.tests,
    ...?outcome?.postResponse?.tests,
  ];
  return {
    'method': agentMethod(tab),
    'auth': tab.config.authConfig.type.name,
    'bodyType': tab.config.bodyType.name,
    'sending': tab.isSending,
    'phase': tab.scriptExecutionPhase.name,
    'viewingHistory': tab.viewedHistoryEntryId != null,
    if (tab.response case final response?)
      'displayedResponse': {
        ...responseMetrics(response),
        'cumulativeTimingUs': response.timingUs,
      },
    'lastExecution': {
      if (tab.networkFailure != null)
        'networkFailure': tab.networkFailure!.name,
      if (outcome != null) 'receivedResponse': outcome.response != null,
      if (error != null)
        'scriptError': {
          'phase': error.phase.name,
          'kind': error.kind.name,
          'line': error.line,
        },
      'tests': tests.length,
      'failedTests': tests.where((t) => !t.passed).length,
      'hopStatuses': [
        if (tab.inspection != null)
          for (final h in tab.inspection!.hops) h.status,
      ],
    },
  };
}
