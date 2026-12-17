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
  final definitions = <String, Set<String>>{};
  final usage = <String, Set<String>>{};
  void track(
    String label,
    Map<String, String> vars,
    HttpRequestConfigEntity? c,
  ) {
    for (final key in vars.keys) {
      (definitions[key] ??= {}).add(label);
    }
    for (final key in references([
      ...vars.values,
      if (c != null) ...requestStrings(c),
    ])) {
      (usage[key] ??= {}).add(label);
    }
  }

  for (final env in envs) {
    track(env.name, env.variables, null);
  }
  for (final r in _walk(forest)) {
    track(r.path, r.node.variables, r.node.config);
  }
  for (final panel in panels) {
    for (final t in panel.tabs) {
      track(
        '${panel.name} / ${t.collectionName ?? t.config.url.split('?').first}',
        {},
        t.config,
      );
    }
  }
  final keys = {...definitions.keys, ...usage.keys}.toList()..sort();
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
              onConfirm: () {
                if (!identical(tabs.state.panels, panels) ||
                    !identical(environments.state.environments, envs) ||
                    !identical(collections.state.collections, forest)) {
                  showAppSnackBar(ctx, s.workInvalid);
                  return;
                }
                String key(String name) => name == from ? to : name;
                Map<String, String> changed(Map<String, String> vars) => vars
                    .map((k, v) => MapEntry(key(k), renameToken(v, from, to)));
                Set<String> secrets(Set<String> names) =>
                    names.map(key).toSet();
                final actions = <VoidCallback>[];
                try {
                  for (final env in envs) {
                    final next = env.copyWith(
                      variables: changed(env.variables),
                      secretKeys: secrets(env.secretKeys),
                    );
                    if (next != env) {
                      actions.add(
                        () => environments.add(
                          UpdateEnvironment(next, previous: env),
                        ),
                      );
                    }
                  }
                  for (final r in _walk(forest)) {
                    final node = r.node;
                    final c = node.config;
                    if (c != null) {
                      final next = renameReferences(c, from, to);
                      if (c != next) {
                        actions.add(
                          () =>
                              collections.add(UpdateNodeRequest(node.id, next)),
                        );
                      }
                    }
                    if (node.isFolder) {
                      final vars = changed(node.variables);
                      if (!mapEquals(vars, node.variables)) {
                        actions.add(
                          () => collections.add(
                            UpdateNodeVariables(
                              node.id,
                              vars,
                              secrets(node.secretKeys),
                            ),
                          ),
                        );
                      }
                    }
                  }
                  for (final t in panels.expand((p) => p.tabs)) {
                    final next = renameReferences(t.config, from, to);
                    if (next != t.config) {
                      if (t.isSending) throw const FormatException();
                      actions.add(
                        () => tabs.add(UpdateTab(t.copyWith(config: next))),
                      );
                    }
                  }
                } on FormatException {
                  showAppSnackBar(ctx, s.workInvalid);
                  return;
                }
                for (final action in actions) {
                  action();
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
