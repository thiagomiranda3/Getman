// Translates trusted commands into the editor's normal BLoC events.
// Reacquire the shell for each command. Never keep a dialog context alive.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/utils/code_gen_service.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/core/utils/postman/postman_collection_mapper.dart';
import 'package:getman/core/utils/request_conversion.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/domain/logic/credential_review.dart';
import 'package:getman/features/collections/domain/logic/workspace_search.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/features/collections/presentation/widgets/delete_node_with_undo.dart';
import 'package:getman/features/collections/presentation/widgets/smart_collection_actions.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/widgets/delete_environment_with_undo.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/mcp/domain/agent_commands.dart';
import 'package:getman/features/mcp/domain/agent_diagnostics.dart';
import 'package:getman/features/mcp/domain/agent_edits.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';
import 'package:getman/features/mcp/domain/mcp_argument_resolver.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_event.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_workspace.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/request_files.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/panel_close_coordinator.dart';
import 'package:getman/features/tabs/presentation/widgets/panel_rename_coordinator.dart';
import 'package:getman/features/tabs/presentation/widgets/save_request_coordinator.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:uuid/uuid.dart';

part 'package:getman/features/mcp/presentation/widgets/agent_collections_commands.dart';
part 'package:getman/features/mcp/presentation/widgets/agent_connections_commands.dart';
part 'package:getman/features/mcp/presentation/widgets/agent_library_commands.dart';
part 'package:getman/features/mcp/presentation/widgets/agent_preferences_commands.dart';
part 'package:getman/features/mcp/presentation/widgets/agent_search_commands.dart';
part 'package:getman/features/mcp/presentation/widgets/agent_tabs_commands.dart';
part 'package:getman/features/mcp/presentation/widgets/agent_workspace_commands.dart';

Future<AgentJson> executeDesktopCommand(
  AgentCommand command,
  AgentJson args,
  bool Function() active,
) async {
  final ctx = agentShellKey.currentContext;
  if (ctx == null || !active()) return {'error': 'Window unavailable'};
  try {
    final data = await _Editor(ctx, args, active).run(command);
    // Normal BLoC events publish their live state on the next microtask.
    await Future<void>.delayed(Duration.zero);
    return data;
  } on FormatException catch (e) {
    return {'error': e.message};
  }
}

class _Editor {
  new(this.ctx, this.args, this.active);
  final BuildContext ctx;
  final AgentJson args;
  final bool Function() active;
  static const uuid = Uuid();
  late final TabsBloc tabs = ctx.read<TabsBloc>();
  late final CollectionsBloc collections = ctx.read<CollectionsBloc>();
  late final SettingsBloc settings = ctx.read<SettingsBloc>();
  late final EditorLibraryCubit library = ctx.read<EditorLibraryCubit>();
  late final RequestJournal journal = ctx.read<RequestJournal>();
  late final workspace = EditorWorkspace(ctx);
  String get action => args.require('action');
  String get name => args.require('name');
  late final String _query = args.string('query')?.toLowerCase() ?? '';
  bool _matches(String value) =>
      _query.isEmpty || value.toLowerCase().contains(_query);
  HttpRequestTabEntity get tab =>
      workspace.lookup(args.require('tab')) ??
      (throw const FormatException('Tab not found'));
  Iterable<HttpRequestTabEntity> get all =>
      tabs.state.panels.expand((p) => p.tabs);
  CollectionNodeEntity node(String id) =>
      CollectionsTreeHelper.findNode(collections.state.collections, id) ??
      (throw const FormatException('Node not found'));
  PanelEntity panel() =>
      tabs.state.panels.byId(args.require('panel')) ??
      (throw const FormatException('Panel not found'));
  void guard() {
    if (!active() || !ctx.mounted) throw const FormatException('Session ended');
  }

  void ensureEditable(HttpRequestTabEntity t) {
    if (t.isSending) throw const FormatException('Request in progress');
  }

  static const ok = {'ok': true};
  static const AgentJson prompt = {
    'pendingDialog': true,
    'next': 'Review the Getman dialog before continuing',
  };

  Future<AgentJson> run(AgentCommand command) async {
    switch (command) {
      case AgentCommand.workspace:
        return _layout();
      case AgentCommand.newTab:
        return await _open(
          patchRequest(HttpRequestConfigEntity(id: uuid.v4()), args),
        );
      case AgentCommand.edit:
        final t = tab;
        ensureEditable(t);
        final next = patchRequest(t.config, args);
        if (next.kind != t.config.kind) {
          if (ctx.read<RealtimeBloc>().state.sessionFor(t.tabId).connected ||
              ctx.read<McpBloc>().state.sessionFor(t.tabId).session != null) {
            throw const FormatException('Disconnect first');
          }
        }
        tabs.add(UpdateTab(t.copyWith(config: next)));
        return {'tab': t.tabId, 'updated': next != t.config};
      case AgentCommand.request:
        final t = tab;
        return {
          ...requestData(t.config),
          'tab': t.tabId,
          'node': t.collectionNodeId,
          'history': [
            for (final r in t.responseHistory)
              {'entry': r.id, ...responseMetrics(r.response)},
          ],
        };
      case AgentCommand.response:
        final t = tab;
        return {
          ...diagnoseTab(t),
          if (t.response != null) 'response': readResponse(t.response!, args),
        };
      case AgentCommand.tab:
        return await _tab();
      case AgentCommand.panel:
        return await _panel();
      case AgentCommand.reopen:
        if (!tabs.canReopenClosedTab) {
          throw const FormatException('No closed tabs');
        }
        tabs.add(const ReopenClosedTab());
        await Future<void>.delayed(Duration.zero);
        return {'tab': tabs.state.activePanel?.activeTabId};
      case AgentCommand.unsplit:
        tabs.add(const SetSplitView(null));
        return ok;
      case AgentCommand.collections:
        return _list();
      case AgentCommand.node:
        return await _collection();
      case AgentCommand.save:
        return await _save();
      case AgentCommand.environments:
        return _environments();
      case AgentCommand.history:
        return await _history();
      case AgentCommand.library:
        return _snippets();
      case AgentCommand.settings:
        return await _settings();
      case AgentCommand.stream:
        return await _connection();
      case AgentCommand.importRequest:
        return await _importRequest();
      case AgentCommand.export:
        return await _export();
      case AgentCommand.wait:
        throw const FormatException('Use the session event stream');
      case AgentCommand.search:
        return await _search();
      case AgentCommand.organize:
        return await _organize();
      case AgentCommand.ui:
      case AgentCommand.screen:
      case AgentCommand.pointer:
      case AgentCommand.key:
      case AgentCommand.type:
        return await operateWindow(command, args, active);
    }
  }
}
