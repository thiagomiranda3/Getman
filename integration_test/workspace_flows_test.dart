// Focused local entry point for multi-feature desktop journeys.
import 'package:integration_test/integration_test.dart';

import 'flows/agent_control_test.dart' as agent_control;
import 'flows/collection_library_test.dart' as collections;
import 'flows/workflow_tools_test.dart' as tools;
import 'flows/workspace_continuity_test.dart' as continuity;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  agent_control.main();
  collections.main();
  tools.main();
  continuity.main();
}
