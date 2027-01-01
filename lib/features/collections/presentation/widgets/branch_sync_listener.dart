// Reloads the collections tree from disk after a git op (branch switch,
// pull, stash, pop) changes files under the app, and carries along any open
// tabs whose linked request is untouched so they show the new version.
// Widget-layer coordinator — GitSyncBloc must not depend on
// CollectionsBloc/TabsBloc — same shape as WorkspaceSyncListener.
//
// Gotcha: the disk read + ReplaceCollections dispatch run inside
// WorkspaceSyncService.withAutomaticReload to close two races: a live
// edit landing mid-read, and CollectionsBloc's own state change re-
// triggering WorkspaceSyncListener's mirror (a reload -> mirror -> reload
// loop). This relies on CollectionsBloc emitting synchronously before its
// awaited save — see the inline comment before changing that ordering.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/navigation/app_messenger.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_state.dart';
import 'package:getman/features/collections/presentation/widgets/reviewed_collections.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_sync_listener.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/l10n/l10n.dart';

/// Reloads the collections tree from disk after a git operation changed the
/// files under the app (branch switch, pull, stash, pop), and brings untouched
/// open tabs along so a pulled request shows its new version.
///
/// This is a widget-layer coordinator by design: GitSyncBloc must not depend on
/// CollectionsBloc/TabsBloc (no bloc→bloc coupling), so the widget that holds
/// them does the wiring — same shape as [WorkspaceSyncListener].
class BranchSyncListener extends StatefulWidget {
  const new({required this.child, super.key});
  final Widget child;

  @override
  State<BranchSyncListener> createState() => _BranchSyncListenerState();
}

class _BranchSyncListenerState extends State<BranchSyncListener> {
  @override
  void initState() {
    super.initState();
    _bindWorkspace(context.read<SettingsBloc>().state);
  }

  // The sidebar may be unmounted (history, closed drawer). A disconnect
  // still has to invalidate every in-flight operation and pending reload.
  void _bindWorkspace(SettingsState settings) {
    context.read<GitSyncBloc>().add(
      GitWorkspaceChanged(settings.settings.workspacePath),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<GitSyncBloc, GitSyncState>(
      listenWhen: (prev, next) => prev.reloadToken != next.reloadToken,
      listener: (context, state) async {
        final settings = context.read<SettingsBloc>();
        final path = settings.state.settings.workspacePath;
        final git = context.read<GitSyncBloc>();
        final sync = context.read<WorkspaceSyncService>();
        final connection = sync.connection;
        bool current() =>
            mounted &&
            sync.connection == connection &&
            settings.state.settings.workspacePath == path &&
            git.state.root == path &&
            git.state.connection == state.connection;
        if (path == null || path.isEmpty || state.root != path || !current()) {
          return;
        }
        final collections = context.read<CollectionsBloc>();
        final tabs = context.read<TabsBloc>();
        // A local save during the command predates the snapshot below.
        // Only an explicit, reviewed import may replace that version.
        sync.protectPendingEdit(path);
        if (sync.isPaused(path) || sync.isMirroringSuspended) return;
        // Captured before the awaits below — the listener context may be gone
        // by the time a failed read needs to surface its snackbar. maybeOf,
        // NOT of: this listener mounts ABOVE MaterialApp in main.dart, so no
        // ScaffoldMessenger ancestor exists there and `.of` would throw on
        // EVERY reload. Production reaches the app's root messenger via
        // appMessengerKey instead; only if that too is absent (first-frame
        // edge, bare test harness) does the failure degrade to debugPrint
        // (same contract as WorkspaceSyncListener's boot-import failure path).
        final messenger =
            ScaffoldMessenger.maybeOf(context) ?? appMessengerKey.currentState;
        final strings = messenger?.context.l10n ?? english;
        // Snapshot the saved configs *before* the reload so we can tell open
        // tabs that were untouched (safe to refresh) from those the user has
        // edited (must not be clobbered).
        final before = collections.state.collections;
        final beforeIndex = collections.state.configById;
        // The disk read runs *inside* the suspension, not before it.
        // GitBranchService resumes mirroring the moment git returns, so the
        // window this listener opens starts there: while `read` walks the
        // workspace (a recursive dir scan + a JSON parse per file — slow on a
        // big tree or a cold FS), Hive still holds the OLD branch's forest
        // while disk holds the NEW one. An edit landing in that window would
        // arm a mirror of the old forest and write it onto the new branch.
        //
        // The suspension also covers the hand-off that follows: the
        // CollectionsBloc state change is seen by WorkspaceSyncListener, which
        // would otherwise mirror this very forest straight back onto the files
        // git just wrote — a reload → mirror → reload loop.
        await sync.withAutomaticReload(() async {
          final List<CollectionNodeEntity> onDisk;
          try {
            onDisk = await sync.readForReload(path);
          } on Object catch (_) {
            if (!current()) return;
            if (!identical(collections.state.collections, before)) {
              sync.pauseWorkspace(path);
            }
            // A failed read must not break the session — but it must not be
            // SILENT either: Hive now holds a tree that no longer matches
            // disk, and a resumed mirror would overwrite the pulled/switched
            // files with it (deleting teammates' new requests). sync.read has
            // already blocked mirroring for this root until a reload
            // succeeds; tell the user how to unwedge it.
            final failureMessage = strings.reloadFailed;
            if (messenger != null) {
              showAppSnackBarVia(messenger, failureMessage);
            } else {
              debugPrint(failureMessage);
            }
            return;
          }
          if (!current() || sync.isPaused(path)) return;
          // The user edited the old branch while the new one was being read.
          // Keep both copies. A later explicit reload can resolve the pause.
          if (!identical(collections.state.collections, before)) {
            sync.pauseWorkspace(path);
            return;
          }
          sync.acceptReload(path);
          // Secret variable values (masked to '' on disk) and saved examples
          // exist only in the app — carry them over or every git op wipes
          // them.
          final applied = await replaceReviewedCollections(
            collections,
            before: before,
            next: CollectionsTreeHelper.overlayLocalOnly(onDisk, before),
          );
          if (!applied && current()) sync.pauseWorkspace(path);
        });
        if (!current() || sync.isPaused(path)) {
          return;
        }
        // The tree is now the pulled/switched version. Bring untouched open
        // tabs along so "pull → my open request updates" holds; tabs with
        // unsaved edits are deliberately left as-is (never clobbered). Outside
        // the suspension: UpdateTab touches the tabs box, not the collections
        // mirror, so it can't feed the reload→mirror loop above.
        for (final refreshed in tabsToRefreshAfterReload(
          tabs.state.panels,
          beforeIndex,
          collections.state.configById,
        )) {
          tabs.add(UpdateTab(refreshed));
        }
      },
      child: BlocListener<SettingsBloc, SettingsState>(
        listenWhen: (p, n) =>
            p.settings.workspacePath != n.settings.workspacePath,
        listener: (_, settings) => _bindWorkspace(settings),
        child: widget.child,
      ),
    );
  }
}

/// Pure reconciliation: given every open tab (across [panels]) and the saved
/// request configs keyed by collection-node id *before* and *after* a git
/// reload, returns the tab entities whose linked request changed upstream and
/// that had **no local edits** — updated to the new config. Tabs that were
/// edited, unlinked, or whose node was deleted upstream are left out.
///
/// "Untouched" mirrors `TabDirtyChecker`: a clean tab's config equals what was
/// saved before the pull. `HttpRequestConfigEntity` equality excludes `id`, so
/// the comparison is on the request signature; the pulled config keeps the
/// same persisted `id`, so linkage (e.g. local script approvals) survives the
/// refresh.
@visibleForTesting
List<HttpRequestTabEntity> tabsToRefreshAfterReload(
  List<PanelEntity> panels,
  Map<String, HttpRequestConfigEntity> before,
  Map<String, HttpRequestConfigEntity> after,
) {
  final out = <HttpRequestTabEntity>[];
  for (final panel in panels) {
    for (final tab in panel.tabs) {
      final nodeId = tab.collectionNodeId;
      if (nodeId == null) continue; // unlinked tab — nothing to track
      final saved = after[nodeId];
      if (saved == null) continue; // node deleted upstream — leave the tab
      final previouslySaved = before[nodeId];
      final untouched =
          previouslySaved != null && tab.config == previouslySaved;
      if (untouched && tab.config != saved) {
        out.add(tab.copyWith(config: saved));
      }
    }
  }
  return out;
}
