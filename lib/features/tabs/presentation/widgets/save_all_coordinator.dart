// Save all (Cmd/Ctrl+Alt+S) updates each linked request once across panels.
// Leave conflicting versions open for individual Save. Count dirty unlinked
// tabs and stale links separately. Bulk save never opens a name prompt.
// See save_request_coordinator.dart for the single-request path.
//
// Widget-layer, not a TabsBloc event: saving writes to CollectionsBloc,
// which TabsBloc must not reach (see panel_close_coordinator.dart for the
// same pattern). planSaveAllTabs/saveAllSnackBarMessage are pure so tests
// need no widget pumping.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/save_request_coordinator.dart';
import 'package:getman/l10n/l10n.dart';

/// One planned save: the linked node to update and the config to write.
typedef SaveAllEntry = ({String nodeId, HttpRequestConfigEntity config});

/// `skippedCount` counts only dirty tabs with no surviving collection link.
typedef SaveAllPlan = ({
  List<SaveAllEntry> toSave,
  int skippedCount,
  bool hasConflicts,
});

/// Plan one update per dirty collection node with an unambiguous version.
SaveAllPlan planSaveAllTabs({
  required List<PanelEntity> panels,
  required Map<String, HttpRequestConfigEntity> savedConfigs,
  TabDirtyChecker dirtyChecker = const TabDirtyChecker(),
}) {
  return _planSaves(panels.expand((p) => p.tabs), savedConfigs, dirtyChecker);
}

SaveAllPlan _planSaves(
  Iterable<HttpRequestTabEntity> tabs,
  Map<String, HttpRequestConfigEntity> savedConfigs,
  TabDirtyChecker dirtyChecker,
) {
  final linked = <String, HttpRequestTabEntity>{};
  final conflicts = <String>{};
  var skipped = 0;
  for (final tab in tabs) {
    final nodeId = tab.collectionNodeId;
    if (nodeId == null || !savedConfigs.containsKey(nodeId)) {
      if (dirtyChecker(tab: tab, savedConfigs: savedConfigs)) skipped++;
      continue;
    }
    // Reopening a draft can leave the saved copy open too. Compare even
    // clean copies, or a second Save all would write the old version back.
    final first = linked.putIfAbsent(nodeId, () => tab);
    if (first.config != tab.config) conflicts.add(nodeId);
  }
  return (
    toSave: [
      for (final entry in linked.entries)
        if (!conflicts.contains(entry.key) &&
            dirtyChecker(tab: entry.value, savedConfigs: savedConfigs))
          (nodeId: entry.key, config: entry.value.config),
    ],
    skippedCount: skipped,
    hasConflicts: conflicts.isNotEmpty,
  );
}

/// 'Saved N requests · M unlinked tabs skipped' — the skip clause is omitted
/// when M is 0; a full no-op reads 'Nothing to save'.
String saveAllSnackBarMessage({
  required int savedCount,
  required int skippedCount,
  bool hasConflicts = false,
  bool destinationChanged = false,
  AppLocalizations? localizations,
}) {
  final strings = localizations ?? english;
  final summary = [
    if (savedCount > 0)
      strings.savedRequests(savedCount)
    else if (!hasConflicts && !destinationChanged)
      strings.nothingToSave,
    if (skippedCount > 0) strings.skippedTabs(skippedCount),
  ].join(' · ');
  return [
    if (summary.isNotEmpty) summary,
    if (hasConflicts) strings.saveAllConflicts,
    if (destinationChanged) strings.savedRequestChanged,
  ].join('\n');
}

// A second shortcut can see the optimistic tree as clean before the first
// write lands. Coalesce repeats but still allow a newly edited draft to save.
final _saving = Expando<({Object workspace, List<SaveAllEntry> entries})>();

void saveAllTabs(BuildContext context) => unawaited(_saveAll(context));

Future<void> _saveAll(BuildContext context) async {
  final tabs = context.read<TabsBloc>();
  final collections = context.read<CollectionsBloc>();
  final checker = context.read<TabDirtyChecker>();
  // Wait for queued edits to the draft, while keeping the destination the
  // user saw at the time of the shortcut.
  final workspace = collections.state.workspaceOpening;
  bool current() => identical(workspace, collections.state.workspaceOpening);
  final saved = collections.state.configById;
  final ready = Completer<List<PanelEntity>>();
  tabs.add(PrepareSaveAll(ready));
  final panels = await ready.future;
  if (!context.mounted || collections.isClosed) return;
  final plan = planSaveAllTabs(
    panels: panels,
    savedConfigs: saved,
    dirtyChecker: checker,
  );
  final entries = plan.toSave;
  if (!current()) {
    _report(context, plan, 0, destinationChanged: true);
    return;
  }
  final saving = _saving[collections];
  final pending = identical(saving?.workspace, workspace)
      ? saving?.entries
      : null;
  if (entries.isEmpty) {
    if (pending == null && !collections.state.saveFailed) {
      _report(context, plan, 0);
    }
    return;
  }
  // Some requests may have reached the tree already while others wait.
  if (pending != null && pending.toSet().containsAll(entries)) return;
  _saving[collections] = (workspace: workspace, entries: entries);
  try {
    final results = await Future.wait(
      entries.map((entry) {
        final accepted = Completer<bool>();
        collections.add(
          UpdateNodeRequest(
            entry.nodeId,
            entry.config,
            expectedConfig: saved[entry.nodeId],
            canSave: current,
            accepted: accepted,
          ),
        );
        return accepted.future;
      }),
    );
    final accepted = [
      for (final (i, entry) in entries.indexed)
        if (results[i]) entry,
    ];
    // A failed write already has a persistent notice and Retry. Avoid
    // reporting a successful save (or "Nothing to save") over that notice.
    if (accepted.isNotEmpty &&
        !await collections.confirmRequestSaves({
          for (final entry in accepted) entry.nodeId,
        })) {
      return;
    }
    if (!context.mounted ||
        !identical(_saving[collections]?.entries, entries)) {
      return;
    }
    if (!current()) {
      _report(context, plan, 0, destinationChanged: true);
      return;
    }
    final configs = collections.state.configById;
    final count = accepted.where((e) => configs[e.nodeId] == e.config).length;
    // A deleted destination now counts as unlinked, once per original tab.
    final summary = count == entries.length
        ? plan
        : planSaveAllTabs(
            panels: panels,
            savedConfigs: configs,
            dirtyChecker: checker,
          );
    final destinationChanged =
        count != entries.length &&
        entries.any(
          (e) => configs.containsKey(e.nodeId) && configs[e.nodeId] != e.config,
        );
    _report(context, summary, count, destinationChanged: destinationChanged);
  } finally {
    if (identical(_saving[collections]?.entries, entries)) {
      _saving[collections] = null;
    }
  }
}

/// Shell fallback when focus is outside RequestView. Only the editor can
/// link an unsaved request via the name prompt.
void saveFromShell(BuildContext context, HttpRequestTabEntity tab) {
  final collections = context.read<CollectionsBloc>();
  final plan = _planSaves(
    [tab],
    collections.state.configById,
    context.read<TabDirtyChecker>(),
  );
  // Save all ignores the built-in sample, but an explicit Save can still
  // add it to a collection from the editor.
  if (plan.skippedCount > 0 || tab.matchesSample) {
    showAppSnackBar(context, context.l10n.focusFirst);
  } else if (collections.state.configById.containsKey(tab.collectionNodeId)) {
    // Even a clean tab can have its first edit waiting in the tab queue.
    unawaited(saveTabToCollection(context, tab.tabId, fromShell: true));
  } else {
    _report(context, plan, 0);
  }
}

void _report(
  BuildContext context,
  SaveAllPlan plan,
  int savedCount, {
  bool destinationChanged = false,
}) {
  final attention = plan.hasConflicts || destinationChanged;
  showAppSnackBar(
    context,
    saveAllSnackBarMessage(
      localizations: context.l10n,
      savedCount: savedCount,
      skippedCount: plan.skippedCount,
      hasConflicts: plan.hasConflicts,
      destinationChanged: destinationChanged,
    ),
    routine: plan.skippedCount == 0 && !attention,
    duration: Duration(seconds: attention ? 5 : 2),
  );
}
