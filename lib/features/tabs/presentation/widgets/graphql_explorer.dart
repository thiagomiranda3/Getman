// Introspect only on user action. Search fields by prefix, descend through
// return types and generate a query without running the selected operation.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/graphql_schema.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/presentation/bloc/graph_editor_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/features/tabs/presentation/widgets/tool_dialog.dart';
import 'package:getman/l10n/l10n.dart';

Future<void> showGraph(BuildContext context, HttpRequestTabEntity tab) async {
  final s = context.l10n;
  final cancel = NetworkCancelHandle();
  GraphSchema? schema;
  var busy = false;
  var failed = false;
  var root = '';
  var filter = '';
  final path = <GraphField>[];
  final config = tab.config;
  final vars = currentVariables(context, tab);
  final effective = currentFolders(
    context,
    tab,
  ).apply(config).withBodyType(BodyType.graphql);
  final cache = context.read<GraphEditorCubit?>();
  final repo = context.read<TabsRepository>();
  try {
    await showResponsiveDialog<void>(
      context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final data = schema;
          final type = path.isEmpty ? root : path.last.target;
          final fields = data?.types[type] ?? const <GraphField>[];
          String query(List<GraphField> chain) =>
              graphOperation(data!.roots[root]!, chain, data);
          Future<void> load() async {
            update(() {
              busy = true;
              failed = false;
            });
            try {
              final request = effective.copyWith(
                method: 'POST',
                body: schemaQuery,
                graphqlVariables: '{}',
              );
              final response = await repo.sendRequest(
                request,
                envVars: vars,
                cancelHandle: cancel,
              );
              if (response.statusCode != 200 ||
                  response.body.length > 8 * 1024 * 1024) {
                throw const FormatException();
              }
              final parsed = await compute(parseSchema, response.body);
              if (parsed.roots.isEmpty) throw const FormatException();
              if (ctx.mounted) {
                if (cache != null &&
                    !cache.isClosed &&
                    liveTab(ctx, tab.tabId) != null) {
                  cache.loaded(
                    tab.tabId,
                    GraphEditorCubit.scope(effective, vars),
                    parsed,
                  );
                }
                update(() {
                  schema = parsed;
                  root = parsed.roots.keys.first;
                  busy = false;
                });
              }
            } on Object {
              if (ctx.mounted) {
                update(() {
                  failed = true;
                  busy = false;
                });
              }
            }
          }

          void use(List<GraphField> chain) {
            final text = query(chain);
            unawaited(
              ConfirmDialog.show(
                ctx,
                title: s.workUseQuery,
                message: '$text\n\n${s.workConfirmEdit}',
                confirmLabel: s.workUseQuery,
                onConfirm: () {
                  final live = liveTab(ctx, tab.tabId);
                  if (live == null || live.config != config || live.isSending) {
                    return;
                  }
                  ctx.read<TabsBloc>().add(
                    UpdateTab(
                      live.copyWith(
                        config: config
                            .withBodyType(BodyType.graphql)
                            .copyWith(body: text, method: 'POST'),
                      ),
                    ),
                  );
                  Navigator.pop(ctx);
                },
              ),
            );
          }

          return ToolDialog(
            s.workGraph,
            [
              if (data == null) ...[
                Text(s.workIntrospect),
                SelectableText(
                  config.url.split('?').first,
                  style: TextStyle(
                    fontFamily: ctx.appTypography.codeFontFamily,
                    fontSize: ctx.appLayout.fontSizeCode,
                  ),
                ),
                if (failed) Text(s.workGraphFail),
                if (busy) const LinearProgressIndicator(),
              ] else ...[
                Wrap(
                  spacing: ctx.appLayout.tabSpacing,
                  runSpacing: ctx.appLayout.tabSpacing,
                  children: [
                    for (final e in data.roots.entries)
                      ChoiceChip(
                        label: Text(e.value),
                        selected: root == e.key,
                        onSelected: (_) => update(() {
                          root = e.key;
                          path.clear();
                          filter = '';
                        }),
                      ),
                  ],
                ),
                if (path.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.arrow_back),
                    title: Text(path.map((f) => f.name).join(' → ')),
                    onTap: () => update(() {
                      path.removeLast();
                      filter = '';
                    }),
                  ),
                Text('$type · ${s.workFields}'),
                Autocomplete<String>(
                  key: ValueKey((root, path.length)),
                  optionsBuilder: (value) => value.text.trim().isEmpty
                      ? const <String>[]
                      : fields
                            .map((f) => f.name)
                            .where(
                              (name) => name.toLowerCase().startsWith(
                                value.text.trim().toLowerCase(),
                              ),
                            )
                            .take(10),
                  fieldViewBuilder: (context, controller, focus, submit) =>
                      TextField(
                        controller: controller,
                        focusNode: focus,
                        onSubmitted: (_) => submit(),
                        decoration: InputDecoration(
                          labelText: s.workSearch,
                          prefixIcon: const Icon(Icons.search),
                        ),
                        onChanged: (v) =>
                            update(() => filter = v.toLowerCase()),
                      ),
                  onSelected: (name) =>
                      update(() => filter = name.toLowerCase()),
                ),
                for (final field in fields.where(
                  (f) => f.name.toLowerCase().contains(filter),
                ))
                  ListTile(
                    title: Text('${field.name} · ${field.type}'),
                    subtitle: Text(
                      [
                        for (final a in field.args.entries)
                          '${a.key}: ${a.value}',
                        field.doc,
                      ].join('\n'),
                    ),
                    onTap: () => data.types.containsKey(field.target)
                        ? update(() {
                            path.add(field);
                            filter = '';
                          })
                        : use([...path, field]),
                    trailing: IconButton(
                      tooltip: s.workUseQuery,
                      icon: const Icon(Icons.add_box_outlined),
                      onPressed: () => use([...path, field]),
                    ),
                  ),
              ],
            ],
            icon: Icons.account_tree_outlined,
            actions: [
              if (data == null && !busy)
                FilledButton(onPressed: load, child: Text(s.workLoad)),
            ],
          );
        },
      ),
    );
  } finally {
    cancel.cancel();
  }
}
