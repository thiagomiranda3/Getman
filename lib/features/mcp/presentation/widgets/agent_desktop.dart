// Translates trusted commands into the editor's normal BLoC events.
// Reacquire the shell for each command. Never keep a dialog context alive.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/utils/code_gen_service.dart';
import 'package:getman/core/utils/curl_utils.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/core/utils/postman/postman_collection_mapper.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/domain/logic/workspace_search.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/delete_node_with_undo.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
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
import 'package:getman/l10n/l10n.dart';
import 'package:uuid/uuid.dart';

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
  _Editor(this.ctx, this.args, this.active);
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
        return _open(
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
        return _tab();
      case AgentCommand.panel:
        return _panel();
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
        return _collection();
      case AgentCommand.save:
        return _save();
      case AgentCommand.environments:
        return _environments();
      case AgentCommand.history:
        return _history();
      case AgentCommand.library:
        return _snippets();
      case AgentCommand.settings:
        return _settings();
      case AgentCommand.stream:
        return _connection();
      case AgentCommand.importRequest:
        return _importRequest();
      case AgentCommand.export:
        return _export();
      case AgentCommand.wait:
        throw const FormatException('Use the session event stream');
      case AgentCommand.search:
        return _search();
      case AgentCommand.organize:
        return _organize();
      case AgentCommand.ui:
      case AgentCommand.screen:
      case AgentCommand.pointer:
      case AgentCommand.key:
      case AgentCommand.type:
        return operateWindow(command, args, active);
    }
  }

  Future<AgentJson> _search() async {
    final state = collections.state;
    final saved = args.containsKey('name');
    final query = saved ? state.library.smart[name] : args.string('query');
    if (query == null || query.trim().isEmpty) {
      throw const FormatException('Missing query or unknown smart collection');
    }
    final hits = await compute<WorkspaceQuery, List<SearchHit>>(
      searchWorkspace,
      (
        text: query,
        savedOnly: saved,
        roots: state.collections,
        tags: state.library.tags,
        tabs: saved ? [] : all.toList(),
        history: saved ? [] : ctx.read<HistoryBloc>().state.history,
      ),
    );
    return args.page(
      'results',
      hits.map(
        (h) => <String, Object?>{
          'source': h.source.name,
          'id': h.id,
          'node': h.node,
          'title': h.title,
          'method': h.method,
          'tags': h.tags.toList(),
        },
      ),
    );
  }

  AgentJson _organize() {
    final library = collections.state.library;
    switch (action) {
      case 'tags':
        final n = node(args.require('node'));
        final tags = args['tags'] as List<Object?>?;
        if (tags == null) return {'tags': library.tags[n.id]?.toList() ?? []};
        collections.add(SetNodeTags(n.id, tags.cast<String>().toSet()));
      case 'smart':
        return {'smart': library.smart};
      case 'save_smart':
        collections.add(SaveSmartCollection(name, args.require('query')));
      case 'remove_smart':
        final label = name;
        final filter = library.smart[label];
        if (filter == null) {
          throw const FormatException('Unknown smart collection');
        }
        final bloc = collections;
        bloc.add(SaveSmartCollection(label, null));
        showAppSnackBar(
          ctx,
          ctx.l10n.deletedNamed(label),
          actionLabel: ctx.l10n.undo,
          duration: const Duration(seconds: 5),
          onAction: () => bloc.add(SaveSmartCollection(label, filter)),
        );
      case 'trash':
        return {
          'trash': [
            for (final item in library.trash.values)
              {
                'node': item.node.id,
                'name': item.node.name,
                'deletedAt': item.deletedAt,
              },
          ],
        };
      case 'restore':
        final t = library.trash[args.require('node')];
        if (t == null || !canRestore(collections.state.collections, t.node)) {
          throw const FormatException('Missing or conflicting deleted item');
        }
        collections.add(
          RestoreNodeSubtree(
            node: t.node,
            ancestorIds: t.ancestors,
            siblingIndex: t.index,
          ),
        );
    }
    return ok;
  }

  AgentJson _layout() {
    final s = tabs.state;
    return {
      'activePanel': s.activePanelId,
      'activeTab': s.activePanel?.activeTabId,
      'splitLeft': s.splitLeftId,
      'splitRight': s.splitRightId,
      'panels': [
        for (final p in s.panels)
          {
            'panel': p.id,
            'name': p.name,
            'activeTab': p.activeTabId,
            'tabs': [
              for (final t in p.tabs)
                {
                  'tab': t.tabId,
                  'method': t.config.method,
                  'protocol': t.config.kind.name,
                  'url': t.config.url,
                  'node': t.collectionNodeId,
                  'name': t.collectionName,
                  'group': library.state.data.groups[t.tabId],
                  'pinned': t.isPinned,
                  'playground': t.playground != null,
                  'sending': t.isSending,
                },
            ],
          },
      ],
    };
  }

  Future<AgentJson> _open(
    HttpRequestConfigEntity c, {
    CollectionNodeEntity? linked,
  }) async {
    final id = linked?.id;
    tabs.add(
      AddTab(
        config: c,
        collectionNodeId: id,
        collectionName: linked?.name,
        response: c.statusCode == null
            ? null
            : HttpResponseEntity(
                statusCode: c.statusCode!,
                body: c.responseBody ?? '',
                headers: c.responseHeaders ?? const {},
                durationMs: c.durationMs ?? 0,
              ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    final created = all.firstWhereOrNull(
      (t) => id == null ? t.config.id == c.id : t.collectionNodeId == id,
    );
    if (created == null) throw const FormatException('Could not open tab');
    return {'tab': created.tabId, 'node': id};
  }

  Future<AgentJson> _panel() async {
    if (action == 'create') {
      final before = tabs.state.panels.map((p) => p.id).toSet();
      tabs.add(AddPanel(name: args.string('name')));
      await Future<void>.delayed(Duration.zero);
      final added = tabs.state.panels.firstWhere((p) => !before.contains(p.id));
      return {'panel': added.id, 'name': added.name};
    }
    final p = panel();
    switch (action) {
      case 'rename':
        tabs.add(RenamePanel(p.id, name));
      case 'activate':
        tabs.add(SetActivePanel(p.id));
      case 'reorder':
        tabs.add(
          ReorderPanels(
            tabs.state.panels.indexOf(p),
            args.index(tabs.state.panels.length),
          ),
        );
      case 'close':
        if (tabs.state.panels.length == 1) {
          throw const FormatException('Keep at least one panel');
        }
        unawaited(closePanelWithSavePrompt(ctx, p.id));
        return prompt;
    }
    return ok;
  }

  Future<AgentJson> _tab() async {
    final t = tab;
    final id = t.tabId;
    switch (action) {
      case 'close':
        if (ctx.read<TabDirtyChecker>()(
          tab: t,
          savedConfigs: collections.state.configById,
        )) {
          final s = ctx.l10n;
          unawaited(
            ConfirmDialog.show(
              ctx,
              title: s.unsaved,
              message: s.closeWarning,
              confirmLabel: s.closeAnyway,
              onConfirm: () {
                if (active() && workspace.lookup(id)?.config == t.config) {
                  tabs.add(RemoveTab(id));
                }
              },
            ),
          );
          return prompt;
        }
        tabs.add(RemoveTab(id));
      case 'duplicate':
        return _open(requestOnly(t.config).withId(uuid.v4()));
      case 'pin':
      case 'unpin':
        if (t.isPinned != (action == 'pin')) tabs.add(ToggleTabPin(id));
      case 'move':
        if (t.playground != null) {
          throw const FormatException('Save the Playground first');
        }
        tabs.add(MoveTabToPanel(id, panel().id));
      case 'reorder':
        final owner = tabs.state.panels.firstWhere(
          (p) => p.tabs.byId(id) != null,
        );
        final index = args.index(owner.tabs.length);
        if (owner.tabs[index].isPinned != t.isPinned) {
          throw const FormatException('Cannot cross pin boundary');
        }
        tabs.add(ReorderTabs(owner.tabs.indexOf(t), index, panelId: owner.id));
      case 'split':
        if (tabs.state.tabs.length < 2 || tabs.state.tabs.byId(id) == null) {
          throw const FormatException('Need two tabs in the active panel');
        }
        tabs.add(SetSplitView(id));
      case 'group':
        final group =
            args.string('name') ??
            (throw const FormatException('Missing name'));
        library.group(
          id,
          group.isEmpty ? null : group,
          library.state.data.colors[group] ?? 0,
        );
      case 'cancel':
        tabs.add(CancelRequest(id));
      case 'history':
        final entry = args.require('entry');
        if (!t.responseHistory.any((e) => e.id == entry)) {
          throw const FormatException('Unknown history entry');
        }
        tabs.add(ViewResponseHistoryEntry(tabId: id, entryId: entry));
      case 'baseline':
        final r = t.response;
        if (r == null || !canSetBaseline(r)) {
          throw const FormatException('No comparable response');
        }
        await journal.setBaseline(t.config.id, r);
      case 'checkpoint':
        await journal.checkpoint(t.config, name: args.string('name'));
      case 'revisions':
      case 'restore':
        final revisions = await journal.revisions(t.config.id);
        if (action == 'revisions') {
          return {
            'revisions': [
              for (final r in revisions)
                {
                  'name': r.name,
                  'timestamp': r.capturedAt,
                  'method': r.config.method,
                  'url': r.config.url,
                },
            ],
          };
        }
        guard();
        if (workspace.lookup(id)?.config != t.config) {
          throw const FormatException('Request changed');
        }
        ensureEditable(t);
        tabs.add(
          RestoreRevision(id, revisions[args.index(revisions.length)].config),
        );
      case 'apply_playground':
        ensureEditable(t);
        if (t.playground == null ||
            workspace.lookup(t.playground!.tabId)?.isSending != false) {
          throw const FormatException('No editable source');
        }
        tabs.add(ApplyPlayground(id));
      case 'revert':
        ensureEditable(t);
        final c = collections.state.configById[t.collectionNodeId];
        if (c == null) throw const FormatException('No saved request');
        tabs.add(RevertTab(tabId: id, savedConfig: c));
    }
    return ok;
  }

  String? _parent() {
    final parent = args.string('parent');
    if (parent != null && !node(parent).isFolder) {
      throw const FormatException('Parent is not a folder');
    }
    return parent;
  }

  bool _matches(String value) =>
      value.toLowerCase().contains(args.string('query')?.toLowerCase() ?? '');
  AgentJson _list() {
    final parent = _parent();
    Iterable<AgentJson> walk(
      List<CollectionNodeEntity> nodes,
      String? parentId,
    ) sync* {
      for (final n in nodes) {
        if (_matches(n.name)) {
          yield {
            'node': n.id,
            'parent': parentId,
            'name': n.name,
            'folder': n.isFolder,
            'favorite': n.isFavorite,
            if (n.config != null) 'method': n.config!.method,
          };
        }
        if (parent == null) yield* walk(n.children, n.id);
      }
    }

    return args.page(
      'nodes',
      walk(
        parent == null ? collections.state.collections : node(parent).children,
        parent,
      ),
    );
  }

  Future<AgentJson> _collection() async {
    if (action == 'create_folder') {
      final id = uuid.v4();
      collections.add(AddFolder(name, parentId: _parent(), id: id));
      await Future<void>.delayed(Duration.zero);
      return {'node': node(id).id};
    }
    final n = node(args.require('node'));
    final id = n.id;
    final example = args.containsKey('example')
        ? n.examples.firstWhereOrNull((e) => e.id == args['example']) ??
              (throw const FormatException('Unknown example'))
        : null;
    switch (action) {
      case 'inspect':
        return {
          'node': id,
          'name': n.name,
          'folder': n.isFolder,
          'description': n.description,
          'favorite': n.isFavorite,
          'variables': n.variables,
          'secretKeys': n.secretKeys.toList(),
          if (n.config != null) 'request': requestData(n.config!),
          'examples': [
            for (final e in n.examples)
              {'example': e.id, 'name': e.name, 'status': e.config.statusCode},
          ],
        };
      case 'open':
        if (example != null) return _open(example.config.withId(uuid.v4()));
        if (n.config == null) throw const FormatException('Choose a request');
        return _open(n.config!, linked: n);
      case 'rename':
        collections.add(RenameNode(id, name));
        for (final t in all.where((t) => t.collectionNodeId == id)) {
          tabs.add(UpdateTab(t.copyWith(collectionName: name)));
        }
      case 'move':
        final parent = _parent();
        if (parent != null &&
            (parent == id ||
                CollectionsTreeHelper.findNode(n.children, parent) != null)) {
          throw const FormatException('Circular move');
        }
        collections.add(MoveNode(id, parent));
      case 'delete':
        deleteNodeWithUndo(ctx, n);
        if (n.isFolder) return prompt;
      case 'favorite':
      case 'unfavorite':
        if (n.isFavorite != (action == 'favorite')) {
          collections.add(ToggleFavorite(id));
        }
      case 'describe':
        collections.add(
          UpdateNodeDescription(
            id,
            args.string('text') ??
                (throw const FormatException('Missing text')),
          ),
        );
      case 'variables':
        if (!n.isFolder) throw const FormatException('Choose a folder');
        final updated = args.variables(n.variables, n.secretKeys);
        collections.add(
          UpdateNodeVariables(id, updated.values, updated.secrets),
        );
      case 'save_example':
        final t = tab;
        final r = t.response;
        if (n.isFolder || r == null || !canSetBaseline(r)) {
          throw const FormatException('Need a request and a text response');
        }
        final exampleId = uuid.v4();
        collections.add(
          SaveExampleToNode(
            id,
            SavedExampleEntity(
              id: exampleId,
              name: name,
              capturedAt: DateTime.now(),
              config: t.config.copyWith(
                statusCode: r.statusCode,
                responseHeaders: r.headers,
                responseBody: r.body,
                durationMs: r.durationMs,
              ),
            ),
          ),
        );
        return {'example': exampleId};
      case 'rename_example':
        if (example == null) throw const FormatException('Missing example');
        collections.add(RenameExample(id, example.id, name));
      case 'delete_example':
        if (example == null) throw const FormatException('Missing example');
        final bloc = collections;
        bloc.add(DeleteExample(id, example.id));
        showAppSnackBar(
          ctx,
          ctx.l10n.deletedNamed(example.name),
          actionLabel: ctx.l10n.undo,
          duration: const Duration(seconds: 5),
          onAction: () => bloc.add(
            RestoreExample(
              nodeId: id,
              example: example,
              exampleIndex: n.examples.indexOf(example),
            ),
          ),
        );
    }
    return ok;
  }

  Future<AgentJson> _save() async {
    final t = tab;
    ensureEditable(t);
    final existing = t.collectionNodeId;
    if (!args.containsKey('name')) {
      if (existing == null || node(existing).config == null) {
        throw const FormatException('Provide name to save as new');
      }
      if (args.containsKey('parent')) {
        throw const FormatException('Use collection move to change parent');
      }
      collections.add(UpdateNodeRequest(existing, t.config));
      return {'node': existing, 'tab': t.tabId};
    }
    final id = uuid.v4();
    final c = existing == null ? t.config : t.config.withId(uuid.v4());
    collections.add(
      SaveRequestToCollection(name, c, id: id, parentId: _parent()),
    );
    if (existing == null) {
      tabs.add(
        UpdateTab(t.copyWith(collectionName: name, collectionNodeId: id)),
      );
    }
    await Future<void>.delayed(Duration.zero);
    return {'node': node(id).id, 'linked': existing == null};
  }

  AgentJson _environments() {
    final envs = ctx.read<EnvironmentsBloc>();
    final list = envs.state.environments;
    final selected = settings.state.settings.activeEnvironmentId;
    if (action == 'list') {
      return {
        'active': selected,
        'environments': [
          for (final e in list) {'environment': e.id, 'name': e.name},
        ],
      };
    }
    if (action == 'create') {
      final vars = args.variables({}, {});
      final env = EnvironmentEntity(
        name: name,
        variables: vars.values,
        secretKeys: vars.secrets,
      );
      envs.add(AddEnvironment(env));
      return {'environment': env.id};
    }
    final id = args.string('environment');
    final env = list.firstWhereOrNull((e) => e.id == id);
    if (action == 'activate' && (env != null || id == null)) {
      settings.add(UpdateActiveEnvironmentId(id));
      return ok;
    }
    if (env == null) throw const FormatException('Environment not found');
    switch (action) {
      case 'inspect':
        return {
          'name': env.name,
          'variables': env.variables,
          'secretKeys': env.secretKeys.toList(),
        };
      case 'edit':
        final vars = args.variables(env.variables, env.secretKeys);
        envs.add(
          UpdateEnvironment(
            env.copyWith(
              name: args.containsKey('name') ? name : null,
              variables: vars.values,
              secretKeys: vars.secrets,
            ),
            previous: env,
          ),
        );
      case 'delete':
        final s = ctx.l10n;
        final messenger = ScaffoldMessenger.of(ctx);
        unawaited(
          ConfirmDialog.show(
            ctx,
            title: s.deleteEnvQuestion,
            message: s.deleteEnvWarning(env.name),
            onConfirm: () {
              if (!active() || !envs.state.environments.contains(env)) return;
              final wasActive =
                  settings.state.settings.activeEnvironmentId == id;
              envs.add(DeleteEnvironment(env.id));
              if (wasActive) {
                settings.add(const UpdateActiveEnvironmentId(null));
              }
              showAppSnackBarVia(
                messenger,
                s.deletedNamed(env.name),
                actionLabel: s.undo,
                duration: const Duration(seconds: 5),
                onAction: () {
                  envs.add(AddEnvironment(env));
                  if (wasActive) {
                    settings.add(UpdateActiveEnvironmentId(env.id));
                  }
                },
              );
            },
          ),
        );
        return prompt;
    }
    return ok;
  }

  Future<AgentJson> _history() async {
    final history = ctx.read<HistoryBloc>().state.history;
    if (action == 'list') {
      return args.page(
        'history',
        history
            .where((c) => _matches(c.url))
            .map(
              (c) => <String, Object?>{
                'entry': c.id,
                'method': c.method,
                'url': c.url,
                'status': c.statusCode,
                'sentAt': c.sentAt?.toIso8601String(),
              },
            ),
      );
    }
    final c = history.firstWhereOrNull((c) => c.id == args['entry']);
    if (c == null) throw const FormatException('History entry not found');
    return _open(c.withId(uuid.v4()));
  }

  Future<AgentJson> _importRequest() async {
    final text = args.require('text');
    if (action == 'curl') {
      final c = CurlUtils.parse(text, id: uuid.v4());
      if (c == null ||
          c.bodyFilePath != null ||
          c.formFields.any((f) => f.isFile)) {
        throw const FormatException('Expected cURL without local files');
      }
      return _open(c);
    }
    final data = readRequests((
      har: action == 'har',
      text: text,
      sensitive: false,
    ));
    if (data.items.isEmpty) {
      throw const FormatException('No supported requests');
    }
    final index = args.containsKey('index') ? args.index(data.items.length) : 0;
    final item = data.items[index];
    return {
      ...await _open(item.config),
      'available': data.items.length,
      'skipped': data.skipped,
      'name': item.name,
    };
  }

  AgentJson _export() {
    if (action == 'postman') {
      return {
        'text': PostmanCollectionMapper.toJson(node(args.require('node'))),
      };
    }
    final t = tab;
    if (t.config.kind != RequestKind.http) {
      throw const FormatException('HTTP only');
    }
    if (action == 'http') {
      return {
        'text': writeHttp([(name: t.displayTitle, config: t.config)]),
      };
    }
    final target = CodeGenTarget.values.byName(action);
    final vars = workspace.snapshot(t).resolved;
    return {
      'text': CodeGenService.generate(
        t.config,
        target,
        resolve: (s) =>
            args['resolve'] == true ? EnvironmentResolver.resolve(s, vars) : s,
      ),
    };
  }

  AgentJson _snippets() {
    final snippets = library.state.data.snippets;
    if (action == 'list') {
      return {
        'snippets': [
          for (final entry in snippets.entries)
            {
              'name': entry.key,
              'kind': entry.value.kind.name,
              'text': entry.value.text,
            },
        ],
      };
    }
    if (action == 'save') {
      library.snippet(name, (
        kind: SnippetKind.values.byName(args.require('kind')),
        text: args.require('text'),
      ));
    } else {
      final item = snippets[name];
      if (item == null) throw const FormatException('Unknown snippet');
      if (action == 'delete') {
        final label = name;
        final cubit = library..snippet(label, null);
        showAppSnackBar(
          ctx,
          ctx.l10n.deletedNamed(label),
          actionLabel: ctx.l10n.undo,
          duration: const Duration(seconds: 5),
          onAction: () => cubit.snippet(label, item),
        );
        return ok;
      }
      final t = tab;
      ensureEditable(t);
      tabs.add(
        UpdateTab(
          t.copyWith(config: insertSnippet(t.config, item, replace: false)),
        ),
      );
    }
    return ok;
  }

  Future<AgentJson> _settings() async {
    final theme = args.string('theme');
    if (theme != null && !appThemes.containsKey(theme)) {
      throw const FormatException('Unknown theme');
    }
    if (theme != null) settings.add(UpdateThemeId(theme));
    final lang = args.string('language');
    if (lang != null) {
      settings.add(UpdateLanguageCode(lang == 'system' ? null : lang));
    }
    if (args['dark'] case final bool v) {
      settings.add(UpdateDarkMode(isDarkMode: v));
    }
    if (args['compact'] case final bool v) {
      settings.add(UpdateCompactMode(isCompactMode: v));
    }
    if (args['zen'] case final bool v) {
      if (library.state.zen != v) library.toggleZen();
    }
    await Future<void>.delayed(Duration.zero);
    guard();
    final s = settings.state.settings;
    return {
      'theme': s.themeId,
      'themes': appThemes.keys.toList(),
      'language': s.languageCode ?? 'system',
      'dark': s.isDarkMode,
      'compact': s.isCompactMode,
      'zen': library.state.zen,
    };
  }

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
