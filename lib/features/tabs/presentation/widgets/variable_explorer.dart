// Workspace template index. Never display values. Validate every proposed
// replacement before dispatching writes to tabs, environments or collections.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/tool_dialog.dart';
import 'package:getman/l10n/l10n.dart';

Iterable<({CollectionNodeEntity node, String path})> _walk(
  List<CollectionNodeEntity> forest, [
  String parent = '',
]) sync* {
  for (final node in forest) {
    final path = parent + node.name;
    yield (node: node, path: path);
    yield* _walk(node.children, '$path / ');
  }
}

Future<void> showVariables(BuildContext context) async {
  final tabs = context.read<TabsBloc>();
  final collections = context.read<CollectionsBloc>();
  final environments = context.read<EnvironmentsBloc>();
  final s = context.l10n;
  final forest = collections.state.collections;
  final envs = environments.state.environments;
  final panels = tabs.state.panels;
  // Never include tabs' media buffers, history or live execution state.
  final input = (
    forest: forest,
    envs: envs,
    tabs: [
      for (final panel in panels)
        for (final t in panel.tabs)
          (
            id: t.tabId,
            panel: panel.name,
            name: t.collectionName,
            config: t.config,
            sending: t.isSending,
          ),
    ],
  );
  final (keys, definitions, usage) = await compute(
    _indexVariables,
    input,
    debugLabel: 'variables.index',
  );
  if (!context.mounted) return;
  var filter = '';
  await showResponsiveDialog<void>(
    context,
    builder: (dialog) => StatefulBuilder(
      builder: (ctx, update) {
        void rename(String from, String to) {
          if (to.isEmpty ||
              keys.contains(to) ||
              EnvironmentResolver.isDynamic(to) ||
              to.contains(RegExp('[{}]'))) {
            showAppSnackBar(ctx, s.workInvalid);
            return;
          }
          unawaited(
            ConfirmDialog.show(
              ctx,
              title: '$from → $to',
              message: s.workRenameHint,
              confirmLabel: s.rename,
              onConfirm: () async {
                final plan = await compute(_planRename, (
                  input,
                  from,
                  to,
                ), debugLabel: 'variables.rename');
                if (!ctx.mounted || ModalRoute.of(ctx)?.isCurrent != true) {
                  return;
                }
                if (plan == null ||
                    !identical(tabs.state.panels, panels) ||
                    !identical(environments.state.environments, envs) ||
                    !identical(collections.state.collections, forest)) {
                  showAppSnackBar(ctx, s.workInvalid);
                  return;
                }
                plan.environments.forEach(environments.add);
                plan.nodes.forEach(collections.add);
                for (final t in panels.expand((p) => p.tabs)) {
                  final next = plan.tabs[t.tabId];
                  if (next != null) {
                    tabs.add(UpdateTab(t.copyWith(config: next)));
                  }
                }
                Navigator.pop(ctx);
              },
            ),
          );
        }

        final matches = keys.where((n) => n.toLowerCase().contains(filter));
        return ToolDialog(s.workVariables, [
          TextField(
            decoration: InputDecoration(
              labelText: s.workSearch,
              prefixIcon: const Icon(Icons.search),
            ),
            onChanged: (v) => update(() => filter = v.toLowerCase()),
          ),
          if (matches.isEmpty)
            Text(s.noMatches, style: Theme.of(ctx).textTheme.bodySmall),
          for (final name in matches)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(name),
              subtitle: Text(
                '${s.workReferences} · ${usage[name]?.length ?? 0}',
              ),
              children: [
                if (definitions.containsKey(name))
                  ListTile(
                    title: Text(s.workDefined),
                    subtitle: Text(definitions[name]!.join('\n')),
                  ),
                if (usage.containsKey(name))
                  ListTile(
                    title: Text(s.workReferences),
                    subtitle: Text(usage[name]!.join('\n')),
                  ),
                TextButton(
                  onPressed: () => unawaited(
                    NamePromptDialog.show(
                      ctx,
                      title: s.rename,
                      initialText: name,
                      onConfirm: (to) => rename(name, to.trim()),
                    ),
                  ),
                  child: Text(s.rename),
                ),
              ],
            ),
        ], icon: Icons.data_object);
      },
    ),
  );
}

typedef _Workspace = ({
  List<EnvironmentEntity> envs,
  List<CollectionNodeEntity> forest,
  List<
    ({
      String id,
      String panel,
      String? name,
      HttpRequestConfigEntity config,
      bool sending,
    })
  >
  tabs,
});

typedef _Locations = Map<String, Set<String>>;

// Bulk operations address keys across the entire workspace. Collect every
// definition first, so a literal transform-like name declared later wins too.
// Neither this inventory nor the references index stores variable values.
Map<String, String> _names(_Workspace input) => {
  for (final env in input.envs) ...{
    for (final key in env.variables.keys) key: '',
    for (final key in env.restricted.keys) key: '',
  },
  for (final r in _walk(input.forest))
    for (final key in r.node.variables.keys) key: '',
};

(List<String>, _Locations, _Locations) _indexVariables(_Workspace input) {
  final (:forest, :envs, tabs: _) = input;
  final names = _names(input);
  final definitions = <String, Set<String>>{};
  final usage = <String, Set<String>>{};
  void track(
    String label,
    Map<String, String> vars,
    HttpRequestConfigEntity? c, [
    Iterable<String> defaults = const [],
  ]) {
    for (final key in vars.keys) {
      (definitions[key] ??= {}).add(label);
    }
    for (final key in references([
      ...vars.values,
      ...defaults,
      if (c != null) ...requestStrings(c),
    ], variables: names)) {
      (usage[key] ??= {}).add(label);
    }
  }

  for (final env in envs) {
    track(env.name, env.previewVariables, null);
  }
  for (final r in _walk(forest)) {
    final defaults = r.node.folderDefaults;
    track(r.path, r.node.variables, r.node.config, [
      ...defaults.auth.values,
      ...defaults.headers.keys,
      ...defaults.headers.values,
      defaults.preRequest,
      defaults.postResponse,
    ]);
  }
  for (final t in input.tabs) {
    track(
      '${t.panel} / ${t.name ?? t.config.url.split('?').first}',
      {},
      t.config,
    );
  }
  final keys = {...definitions.keys, ...usage.keys}.toList()..sort();
  return (keys, definitions, usage);
}

typedef _RenamePlan = ({
  List<UpdateEnvironment> environments,
  List<CollectionsEvent> nodes,
  Map<String, HttpRequestConfigEntity> tabs,
});

// No live events are dispatched until every edit has been validated and
// the caller has confirmed the original workspace snapshot is still current.
_RenamePlan? _planRename((_Workspace, String, String) args) {
  final (input, from, to) = args;
  final names = _names(input);
  if (names.containsKey(to)) return null;
  String rename(String value) => renameToken(value, from, to, variables: names);
  String key(String name) => name == from ? to : name;
  Map<String, String> changed(Map<String, String> vars) =>
      vars.map((k, v) => MapEntry(key(k), rename(v)));
  Set<String> secrets(Set<String> names) => names.map(key).toSet();
  final environments = <UpdateEnvironment>[];
  final nodes = <CollectionsEvent>[];
  final tabs = <String, HttpRequestConfigEntity>{};
  try {
    for (final env in input.envs) {
      final next = env.copyWith(
        variables: changed(env.variables),
        restricted: env.restricted.map((k, v) => MapEntry(key(k), v)),
        secretKeys: secrets(env.secretKeys),
      );
      if (next != env) environments.add(UpdateEnvironment(next, previous: env));
    }
    for (final r in _walk(input.forest)) {
      final node = r.node;
      final c = node.config;
      if (c != null) {
        final next = renameReferences(c, from, to, variables: names);
        if (c != next) nodes.add(UpdateNodeRequest(node.id, next));
      }
      if (node.isFolder) {
        final defaults = node.folderDefaults;
        if (!defaults.isEmpty) {
          final headers = defaults.headers.map(
            (k, v) => MapEntry(rename(k), rename(v)),
          );
          if (headers.length != defaults.headers.length) return null;
          final next = defaults.copyWith(
            auth: defaults.auth.map((k, v) => MapEntry(k, rename(v))),
            headers: headers,
            preRequest: rename(defaults.preRequest),
            postResponse: rename(defaults.postResponse),
          );
          if (next != defaults) nodes.add(UpdateFolderDefaults(node.id, next));
        }
        final vars = changed(node.variables);
        if (!mapEquals(vars, node.variables)) {
          nodes.add(
            UpdateNodeVariables(node.id, vars, secrets(node.secretKeys)),
          );
        }
      }
    }
    for (final t in input.tabs) {
      final next = renameReferences(t.config, from, to, variables: names);
      if (next != t.config) {
        if (t.sending) return null;
        tabs[t.id] = next;
      }
    }
  } on FormatException {
    return null;
  }
  return (environments: environments, nodes: nodes, tabs: tabs);
}
