// File-only review of upstream changes to a linked OpenAPI collection.
// Recheck the source tree when the user confirms, after every asynchronous gap.
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/core/utils/openapi/import_selection.dart';
import 'package:getman/core/utils/openapi/operation_sync.dart';
import 'package:getman/core/utils/openapi/spec_loader.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/features/collections/presentation/widgets/spec_import_preview.dart';
import 'package:getman/l10n/l10n.dart';

Future<void> showOpenApiSync(
  BuildContext context, {
  bool attach = false,
}) async {
  final bloc = context.read<CollectionsBloc>();
  final origin = CollectionActionOrigin.capture(context, bloc);
  final state = bloc.state;
  final links = state.library.operations;
  final roots = state.collections
      .where(
        (r) =>
            r.isFolder &&
            collectLeafIds(r).any((id) => links.containsKey(id) != attach),
      )
      .toList();
  final s = context.l10n;
  final title = attach ? s.specReviewAttach : s.migrationSync;
  if (roots.isEmpty) {
    showAppSnackBar(
      context,
      attach ? s.specReviewNoMatch : s.migrationNoSource,
    );
    return;
  }
  final attempt = FileImportAttempt(context);
  final root = await showResponsiveDialog<CollectionNodeEntity>(
    context,
    builder: (dialog) => ResponsiveDialogScaffold(
      title: Text(title),
      content: SizedBox(
        width: dialog.appLayout.dialogWidth,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: roots.length,
          itemBuilder: (_, i) => ListTile(
            title: Text(roots[i].name),
            subtitle: Text(s.chooseFile),
            leading: const Icon(Icons.folder_outlined),
            onTap: () => dismissCurrentDialog(dialog, roots[i]),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => dismissCurrentDialog(dialog),
          child: Text(s.cancel),
        ),
      ],
    ),
  );
  bool current() => attempt.current && origin.current();
  if (!context.mounted || !current() || root == null) return;
  try {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['yaml', 'yml', 'json'],
    );
    if (file == null || !context.mounted || !current()) return;
    final content = await readPickedFile(file);
    if (content == null) throw const FormatException();
    if (!context.mounted || !current()) return;
    final input = (root: root, baselines: links, spec: content);
    if (attach) {
      await _attach(context, input, origin, attempt);
      return;
    }
    final review = await compute(reviewOperationSync, input);
    final changes = review.changes;
    if (!context.mounted || !current()) return;
    if (changes.isEmpty && review.diagnostics.isEmpty) {
      showAppSnackBar(context, s.migrationNoDrift);
      return;
    }
    final ids = <String>{};
    final accepted = await showResponsiveDialog<Set<String>>(
      context,
      builder: (dialog) => StatefulBuilder(
        builder: (_, refresh) => ResponsiveDialogScaffold(
          title: Text('${s.migrationSync} · ${root.name}'),
          content: SizedBox(
            width: dialog.appLayout.dialogWidth,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: changes.length + 1,
              itemBuilder: (_, i) {
                if (i == 0) return SpecDiagnostics(review.diagnostics);
                final item = changes[i - 1];
                final label = switch (item.kind) {
                  Drift.ambiguous => s.migrationAmbiguous,
                  Drift.removed => s.migrationRemoved,
                  Drift.added => s.migrationAdded,
                  Drift.changed => s.migrationChanged,
                };
                return CheckboxListTile(
                  value: ids.contains(item.id),
                  title: Text(item.route),
                  subtitle: Text(
                    [
                      label,
                      if (item.fields.isNotEmpty) item.fields.join(', '),
                      if (item.kept.isNotEmpty)
                        '${s.migrationConflict} · ${item.kept.join(", ")}',
                    ].join('\n'),
                  ),
                  onChanged: item.kind == Drift.ambiguous
                      ? null
                      : (selected) => refresh(() {
                          if (selected ?? false) {
                            ids.add(item.id);
                          } else {
                            ids.remove(item.id);
                          }
                        }),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => dismissCurrentDialog(dialog),
              child: Text(s.cancel),
            ),
            TextButton(
              onPressed: ids.isEmpty
                  ? null
                  : () => dismissCurrentDialog(
                      dialog,
                      Set<String>.unmodifiable(ids),
                    ),
              child: Text('${s.migrationSync} (${ids.length})'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted ||
        accepted == null ||
        accepted.isEmpty ||
        !_checkReview(context, origin, attempt)) {
      return;
    }
    await ConfirmDialog.show(
      context,
      title: s.migrationSync,
      message: s.migrationApply,
      confirmLabel: s.migrationSync,
      destructive: false,
      onConfirm: () => unawaited(
        _applyReviewed(
          context,
          origin,
          attempt,
          input,
          () => applyOperationSync(
            root,
            changes.where((e) => accepted.contains(e.id)),
          ),
        ),
      ),
    );
  } on SpecYamlException catch (error) {
    if (context.mounted && current()) {
      showAppSnackBar(context, specYamlMessage(s, error));
    }
  } on Object {
    if (context.mounted && current()) {
      showAppSnackBar(context, s.importFailed(s.workUnsupported));
    }
  }
}

Future<void> _attach(
  BuildContext context,
  SyncInput input,
  CollectionActionOrigin origin,
  FileImportAttempt attempt,
) async {
  final s = context.l10n;
  String? base;
  await NamePromptDialog.show(
    context,
    title: s.specReviewBase,
    initialText: '{{baseUrl}}',
    confirmLabel: s.preview,
    hintText: 'https://api.example.org/v1',
    beforeConfirm: (_) async =>
        origin.current() && attempt.active ? null : s.migrationStale,
    onConfirm: (value) => base = value,
  );
  if (!context.mounted ||
      !attempt.current ||
      !origin.current() ||
      base == null) {
    return;
  }
  final plan = await compute(planAttachments, (input: input, baseUrl: base!));
  if (!context.mounted || !attempt.current || !origin.current()) return;
  await showAttachmentPreview(context, input, plan, origin.bloc);
}

Future<void> showAttachmentPreview(
  BuildContext context,
  SyncInput input,
  AttachmentPlan plan,
  CollectionsBloc bloc,
) async {
  final origin = CollectionActionOrigin.capture(context, bloc);
  final s = context.l10n;
  final selected = <String, OperationLink>{
    for (final m in plan.candidates)
      if (plan.unique.contains(m.id)) m.id: m,
  };
  final claimed = selected.values.map((m) => m.route).toSet();
  final attempt = FileImportAttempt(context);
  final accepted = await showResponsiveDialog<Map<String, String>>(
    context,
    builder: (dialog) => StatefulBuilder(
      builder: (_, refresh) => ResponsiveDialogScaffold(
        title: Text('${s.specReviewAttach} · ${input.root.name}'),
        content: SizedBox(
          width: dialog.appLayout.dialogWidth,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: plan.candidates.length + 1,
            itemBuilder: (_, index) {
              if (index == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SpecDiagnostics(plan.diagnostics),
                    if (plan.candidates.isEmpty) Text(s.specReviewNoMatch),
                  ],
                );
              }
              final m = plan.candidates[index - 1];
              final checked = selected[m.id] == m;
              final disabled =
                  !checked &&
                  (claimed.contains(m.route) || selected.containsKey(m.id));
              return CheckboxListTile(
                value: checked,
                title: Text(m.route),
                subtitle: Text(
                  [
                    m.name,
                    if (!plan.unique.contains(m.id)) s.specReviewChoose,
                  ].join('\n'),
                ),
                onChanged: disabled
                    ? null
                    : (value) => refresh(() {
                        if (value ?? false) {
                          selected[m.id] = m;
                          claimed.add(m.route);
                        } else {
                          selected.remove(m.id);
                          claimed.remove(m.route);
                        }
                      }),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => dismissCurrentDialog(dialog),
            child: Text(s.cancel),
          ),
          TextButton(
            onPressed: selected.isEmpty
                ? null
                : () => dismissCurrentDialog(
                    dialog,
                    selected.map((id, m) => MapEntry(id, m.baseline)),
                  ),
            child: Text('${s.specReviewAttach} (${selected.length})'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted ||
      accepted == null ||
      accepted.isEmpty ||
      !_checkReview(context, origin, attempt)) {
    return;
  }
  await ConfirmDialog.show(
    context,
    title: s.specReviewAttach,
    message: s.specReviewLinkConfirm,
    confirmLabel: s.specReviewAttach,
    destructive: false,
    onConfirm: () => unawaited(
      _applyReviewed(
        context,
        origin,
        attempt,
        input,
        () => (root: input.root, updated: accepted, detached: <String>{}),
      ),
    ),
  );
}

bool _checkReview(
  BuildContext context,
  CollectionActionOrigin origin,
  FileImportAttempt attempt,
) {
  if (!attempt.current || origin.bloc.isClosed) return false;
  if (origin.current()) return true;
  showAppSnackBar(context, context.l10n.migrationStale);
  return false;
}

Future<void> _applyReviewed(
  BuildContext context,
  CollectionActionOrigin origin,
  FileImportAttempt attempt,
  SyncInput input,
  SyncPatch Function() buildPatch,
) async {
  final bloc = origin.bloc;
  if (!context.mounted || !_checkReview(context, origin, attempt)) return;
  final stale = context.l10n.migrationStale;
  final links = input.baselines;
  bool sameLinks() => identical(bloc.state.library.operations, links);
  if (!sameLinks() ||
      !bloc.state.collections.any((r) => identical(r, input.root))) {
    showAppSnackBar(context, stale);
    return;
  }
  final patch = buildPatch();
  final error = await origin.confirm(
    stale,
    (current, accepted) => ApplyOpenApiSync(
      input.root,
      patch.root,
      patch.updated,
      patch.detached,
      canApply: () => current() && sameLinks(),
      accepted: accepted,
    ),
  );
  if (error != null && context.mounted && attempt.current && !bloc.isClosed) {
    showAppSnackBar(context, error);
  }
}
