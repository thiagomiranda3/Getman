import 'package:integration_test/integration_test.dart';

import 'flows/auth_deep_test.dart' as auth_deep;
import 'flows/auth_test.dart' as auth;
import 'flows/body_types_test.dart' as body_types;
import 'flows/code_export_edits_test.dart' as code_export_edits;
import 'flows/code_gen_test.dart' as code_gen;
import 'flows/collections_context_menu_test.dart' as collections_context_menu;
import 'flows/collections_deep_test.dart' as collections_deep;
import 'flows/collections_test.dart' as collections;
import 'flows/command_palette_deep_test.dart' as command_palette_deep;
import 'flows/command_palette_test.dart' as command_palette;
import 'flows/cookies_test.dart' as cookies;
import 'flows/environments_deep_test.dart' as environments_deep;
import 'flows/environments_test.dart' as environments;
import 'flows/error_states_test.dart' as error_states;
import 'flows/extras_test.dart' as extras;
import 'flows/history_deep_test.dart' as history_deep;
import 'flows/history_management_test.dart' as history_management;
import 'flows/history_test.dart' as history;
import 'flows/json_fold_test.dart' as json_fold;
import 'flows/large_json_response_test.dart' as large_json_response;
import 'flows/mcp_test.dart' as mcp;
import 'flows/open_tabs_dropdown_test.dart' as open_tabs_dropdown;
import 'flows/panels_test.dart' as panels;
import 'flows/realtime_deep_test.dart' as realtime_deep;
import 'flows/realtime_sse_test.dart' as realtime_sse;
import 'flows/realtime_ws_test.dart' as realtime_ws;
import 'flows/request_config_deep_test.dart' as request_config_deep;
import 'flows/request_config_test.dart' as request_config;
import 'flows/request_send_test.dart' as request_send;
import 'flows/response_media_test.dart' as response_media;
import 'flows/response_views_deep_test.dart' as response_views_deep;
import 'flows/response_views_test.dart' as response_views;
import 'flows/responsive_test.dart' as responsive;
import 'flows/saved_examples_test.dart' as saved_examples;
import 'flows/scripts_jwt_test.dart' as scripts_jwt;
import 'flows/scripts_limits_test.dart' as scripts_limits;
import 'flows/scripts_ui_test.dart' as scripts_ui;
import 'flows/settings_network_test.dart' as settings_network;
import 'flows/settings_tabs_test.dart' as settings_tabs;
import 'flows/settings_test.dart' as settings;
import 'flows/shortcuts_help_test.dart' as shortcuts_help;
import 'flows/smoke_test.dart' as smoke;
import 'flows/tab_management_test.dart' as tab_management;
import 'flows/tab_shortcuts_test.dart' as tab_shortcuts;
import 'flows/tab_strip_double_click_test.dart' as tab_strip_double_click;
import 'flows/tabs_test.dart' as tabs;
import 'flows/theme_motion_send_test.dart' as theme_motion_send;
import 'flows/theme_stress_test.dart' as theme_stress;
import 'flows/tree_search_collapse_test.dart' as tree_search_collapse;
import 'flows/unresolved_vars_chip_test.dart' as unresolved_vars_chip;
import 'flows/url_enter_to_send_test.dart' as url_enter_to_send;
import 'flows/variable_substitution_test.dart' as variable_substitution;
import 'workspace_flows_test.dart' as workspace;

/// Aggregator: runs every flow in a **single** `flutter test` invocation, so
/// the macOS app is built and launched **once** and all cases run sequentially
/// in that one process (instead of rebuilding per file).
///
/// This is the entry point `run_macos.sh` uses. Each imported flow still has
/// its own `main()`, so you can also run a single flow on its own during
/// development (`fvm flutter test integration_test/flows/<name>_test.dart`).
///
/// To add a flow: create `flows/<name>_test.dart`, then import it here and call
/// its `main()` below.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Core round-trip + rendering.
  smoke.main();
  request_send.main();
  json_fold.main();
  large_json_response.main();
  variable_substitution.main();

  scripts_jwt.main();
  scripts_limits.main();
  scripts_ui.main();

  workspace.main();

  // Feature flows.
  tabs.main();
  tab_management.main();
  tab_shortcuts.main();
  tab_strip_double_click.main();
  open_tabs_dropdown.main();
  panels.main();
  request_config.main();
  request_config_deep.main();
  body_types.main();
  url_enter_to_send.main();
  unresolved_vars_chip.main();
  history.main();
  history_deep.main();
  history_management.main();
  collections.main();
  collections_deep.main();
  collections_context_menu.main();
  tree_search_collapse.main();
  saved_examples.main();
  environments.main();
  environments_deep.main();
  error_states.main();
  cookies.main();
  realtime_ws.main();
  realtime_sse.main();
  realtime_deep.main();
  mcp.main();
  auth.main();
  auth_deep.main();
  code_gen.main();
  code_export_edits.main();
  settings.main();
  settings_network.main();
  settings_tabs.main();
  response_views.main();
  response_views_deep.main();
  response_media.main();
  responsive.main();
  theme_stress.main();
  theme_motion_send.main();
  command_palette.main();
  command_palette_deep.main();
  shortcuts_help.main();
  extras.main();
}
