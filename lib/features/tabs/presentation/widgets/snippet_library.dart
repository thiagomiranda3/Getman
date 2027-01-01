// Local named snippets. Re-read the live tab before applying a change.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/editor_library_retry.dart';
import 'package:getman/features/tabs/presentation/widgets/tool_dialog.dart';
import 'package:getman/l10n/l10n.dart';

String _label(AppLocalizations s, SnippetKind kind) => switch (kind) {
  SnippetKind.body => s.body,
  SnippetKind.headers => s.headers,
  SnippetKind.pre => s.preRequest,
  SnippetKind.post => s.postResponse,
  SnippetKind.graphql => 'GraphQL',
};
Future<void> showSnippets(BuildContext context, String? id) async {
  final cubit = context.read<EditorLibraryCubit>();
  final s = context.l10n;
  await showDialogWithFeedback(
    context,
    builder: (ctx) => BlocBuilder<EditorLibraryCubit, LibraryState>(
      bloc: cubit,
      buildWhen: (p, n) =>
          p.data.snippets != n.data.snippets ||
          p.loadFailed != n.loadFailed ||
          p.saveFailed != n.saveFailed,
      builder: (ctx, state) {
        if (state.loadFailed) {
          return ToolDialog(s.workSnippets, [EditorLibraryRetry(cubit)]);
        }
        void remove(String name, Snippet item) {
          final undo = SnippetUndo();
          cubit.removeSnippet(name, item, undo);
          if (!undo.accepted) return;
          showAppSnackBar(
            ctx,
            s.workDeleted,
            duration: const Duration(seconds: 5),
            actionLabel: s.undo,
            onAction: undo.restore,
          );
        }

        Future<void> apply(Snippet item, {required bool replace}) async {
          if (id == null) return;
          final tab = liveTab(ctx, id);
          if (tab == null) return;
          await ConfirmDialog.show(
            ctx,
            title: _label(s, item.kind),
            message: s.workConfirmEdit,
            destructive: replace,
            confirmLabel: replace ? s.workReplace : s.workAppend,
            onConfirm: () {
              final live = liveTab(ctx, id);
              if (live == null || live.config != tab.config || live.isSending) {
                showAppSnackBar(ctx, s.workInvalid);
                return;
              }
              ctx.read<TabsBloc>().add(
                UpdateTab(
                  live.copyWith(
                    config: insertSnippet(live.config, item, replace: replace),
                  ),
                ),
              );
              Navigator.pop(ctx);
            },
          );
        }

        return ToolDialog(
          s.workSnippets,
          [
            Text(s.workSnippetWarn),
            if (state.saveFailed) EditorLibraryRetry(cubit),
            for (final e in state.data.snippets.entries)
              ExpansionTile(
                key: ValueKey(e.key),
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.all(ctx.appLayout.controlSpacing),
                expandedAlignment: AlignmentDirectional.centerStart,
                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                title: Text(e.key),
                subtitle: Text(_label(s, e.value.kind)),
                children: [
                  SelectableText(
                    e.value.text,
                    style: TextStyle(
                      fontFamily: ctx.appTypography.codeFontFamily,
                      fontSize: ctx.appLayout.fontSizeCode,
                    ),
                  ),
                  SizedBox(height: ctx.appLayout.controlSpacing),
                  Wrap(
                    key: ObjectKey(e.value),
                    spacing: ctx.appLayout.tabSpacing,
                    runSpacing: ctx.appLayout.tabSpacing,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (id != null) ...[
                        TextButton(
                          onPressed: () => apply(e.value, replace: false),
                          child: Text(s.workAppend),
                        ),
                        TextButton(
                          onPressed: () => apply(e.value, replace: true),
                          child: Text(s.workReplace),
                        ),
                      ],
                      IconButton(
                        tooltip: s.editSnippet,
                        onPressed: () {
                          if (cubit.state.data.snippets[e.key] == e.value) {
                            unawaited(_edit(ctx, id, cubit, name: e.key));
                          }
                        },
                        icon: const Icon(Icons.edit),
                      ),
                      IconButton(
                        tooltip: s.delete,
                        onPressed: () => remove(e.key, e.value),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                ],
              ),
          ],
          icon: Icons.code,
          actions: [
            FilledButton.icon(
              onPressed: () => unawaited(_edit(ctx, id, cubit)),
              icon: const Icon(Icons.add),
              label: Text(s.workNewSnippet),
            ),
          ],
        );
      },
    ),
  );
}

Future<void> _edit(
  BuildContext context,
  String? id,
  EditorLibraryCubit cubit, {
  String? name,
}) async {
  final s = context.l10n;
  final existing = cubit.state.data.snippets[name];
  final config = id == null ? null : liveTab(context, id)?.config;
  var kind = existing?.kind ?? SnippetKind.body;
  var title = name ?? '';
  var text = existing?.text ?? '';
  var generation = 0;
  var invalid = false;
  var conflict = false;
  await showResponsiveDialog<void>(
    context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => ToolDialog(
        name ?? s.workNewSnippet,
        [
          if (name == null || conflict)
            TextFormField(
              initialValue: title,
              decoration: InputDecoration(labelText: s.name),
              onChanged: (v) => title = v.trim(),
            ),
          DropdownButton<SnippetKind>(
            value: kind,
            isExpanded: true,
            items: [
              for (final k in SnippetKind.values)
                DropdownMenuItem(value: k, child: Text(_label(s, k))),
            ],
            onChanged: (v) => update(() => kind = v!),
          ),
          if (config != null)
            TextButton(
              onPressed: () => update(() {
                text = switch (kind) {
                  SnippetKind.headers =>
                    config.enabledHeaders.entries
                        .map((e) => '${e.key}: ${e.value}')
                        .join('\n'),
                  SnippetKind.pre => config.scripts.preRequest,
                  SnippetKind.post => config.scripts.postResponse,
                  _ => config.body,
                };
                generation++;
              }),
              child: Text(s.workCapture),
            ),
          TextFormField(
            key: ValueKey(generation),
            initialValue: text,
            onChanged: (v) => text = v,
            minLines: 5,
            maxLines: 12,
            decoration: InputDecoration(
              labelText: kind == SnippetKind.headers
                  ? '${s.header}: ${s.value}'
                  : s.value,
            ),
          ),
          if (conflict) Text(s.snippetChanged),
          if (invalid) Text(s.workInvalid),
        ],
        icon: Icons.code,
        actions: [
          FilledButton(
            onPressed: () {
              try {
                if (title.isEmpty ||
                    text.trim().isEmpty ||
                    title != name &&
                        cubit.state.data.snippets.containsKey(title)) {
                  throw const FormatException();
                }
                if (kind == SnippetKind.headers) snippetHeaders(text);
                if (name != null &&
                    title == name &&
                    (conflict || cubit.state.data.snippets[name] != existing)) {
                  update(() {
                    invalid = false;
                    conflict = true;
                  });
                  return;
                }
                cubit.snippet(title, (kind: kind, text: text));
                Navigator.pop(ctx);
              } on FormatException {
                update(() => invalid = true);
              }
            },
            child: Text(s.save),
          ),
        ],
      ),
    ),
  );
}
