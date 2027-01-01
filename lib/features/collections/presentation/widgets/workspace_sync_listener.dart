// Widget-layer coordinator between CollectionsBloc and the on-disk workspace:
// mirrors collection changes to disk (WorkspaceSyncService.scheduleMirror)
// AND — fix for finding M3 — imports the workspace from disk ONCE, before the
// first mirror of a session. Without the boot import, launching the app
// mirrored Hive straight over a workspace that git changed while Getman was
// closed (e.g. `git pull` in a terminal): the ~1s debounced mirror's orphan
// reconciliation deleted the teammate's new files before any human could
// trigger the documented "explicit reload".
//
// Gotchas: the boot import must wait for a LOADED CollectionsBloc emission
// (isLoading=false) — importing against the pre-load empty tree would feed
// overlayLocalOnly an empty "current" forest and drop app-only data (saved
// examples, secret values). The import runs inside withAutomaticReload
// with the same synchronous-emit + zero-timer yield discipline as
// BranchSyncListener (see the comment there before changing CollectionsBloc's
// emit ordering). A failed boot read follows BranchSyncListener's contract:
// WorkspaceSyncService.read has already sticky-blocked mirroring for the root
// (isReloadBlocked) and nothing is wiped. Only the root already connected at
// construction time is gated: a workspace connected mid-session via
// WorkspaceSettingsTile imports before connecting, so its ReplaceCollections
// must (and does) still mirror normally.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/app_messenger.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/domain/logic/credential_review.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/collections/presentation/widgets/reviewed_collections.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_read_message.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/l10n/l10n.dart';

/// Mirrors collection changes to the on-disk workspace when one is configured,
/// and imports the workspace from disk once per session BEFORE the first
/// mirror (disk may have been changed by git while the app was closed — the
/// mirror's orphan reconciliation would otherwise delete those changes).
///
/// Reads the workspace path from [SettingsBloc] and delegates to
/// [WorkspaceSyncService] — keeping CollectionsBloc unaware of the filesystem
/// (the coordinating widget holds all three, per the bloc-coupling rule).
///
/// Boot-import gate: the root connected at construction time (settings load
/// synchronously at boot, so the seeded [SettingsBloc] state is authoritative
/// here) must be read from disk and merged into Hive before any mirror to it
/// is allowed. The merge is `overlayLocalOnly(onDisk, current)` — the exact
/// disk-wins merge `BranchSyncListener` and the settings tile use, carrying
/// app-only data (saved examples, secret values) over the disk forest. A root
/// connected LATER via the settings tile was imported by the tile before the
/// path changed, so a path other than the boot root is never gated.
class WorkspaceSyncListener extends StatefulWidget {
  const new({required this.child, super.key});
  final Widget child;

  @override
  State<WorkspaceSyncListener> createState() => _WorkspaceSyncListenerState();
}

class _WorkspaceSyncListenerState extends State<WorkspaceSyncListener> {
  /// The workspace root that was already connected when this widget mounted
  /// (i.e. at app boot) and has not yet been imported from disk. Mirroring to
  /// it is suppressed until the import completes. Null when no workspace was
  /// connected at boot, or once the import starts. Further notifications
  /// must reach the service while the disk scan is still in flight.
  String? _pendingBootImportRoot;
  late final WorkspaceSyncService _sync;
  late final CollectionsBloc _collections;
  late final SettingsBloc _settings;
  late Object _opening;

  @override
  void initState() {
    super.initState();
    _sync = context.read<WorkspaceSyncService>();
    _collections = context.read<CollectionsBloc>();
    _opening = _collections.state.workspaceOpening;
    _sync.issue.addListener(_persistPause);
    _settings = context.read<SettingsBloc>();
    final settings = _settings.state;
    final path = settings.activeWorkspacePath;
    _pendingBootImportRoot = (path == null || path.isEmpty) ? null : path;
    if (settings.workspaceAccessFailed || settings.workspaceChangePending) {
      _collections.add(const CollectionWorkspaceChanged(pauseOnEdit: true));
    }
  }

  @override
  void dispose() {
    _sync.issue.removeListener(_persistPause);
    super.dispose();
  }

  void _persistPause({bool preferencesSaved = false}) {
    if (_collections.isClosed) return;
    final paused = _sync.issue.value != null;
    // Forget the old mirror immediately, but do not lift its durable
    // protection just because workspaceChanged cleared the live issue.
    if (!paused && _settings.state.workspaceChangePending) return;
    _collections.add(
      SetWorkspacePaused(paused, preferencesSaved: preferencesSaved),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocListener(
      listeners: [
        BlocListener<SettingsBloc, SettingsState>(
          listenWhen: (p, n) =>
              p.settings.workspacePath != n.settings.workspacePath ||
              p.settings.workspaceBookmark != n.settings.workspaceBookmark ||
              p.workspaceAccessFailed != n.workspaceAccessFailed,
          listener: (context, state) {
            _pendingBootImportRoot = null;
            final changing = state.workspaceChangePending;
            final pendingMirror =
                changing &&
                state.activeWorkspacePath == null &&
                _sync.hasPendingMirror;
            _sync.workspaceChanged(state.activeWorkspacePath);
            if (!_collections.isClosed) {
              _collections.add(
                CollectionWorkspaceChanged(
                  pauseOnEdit: state.workspaceAccessFailed || changing,
                ),
              );
              if (pendingMirror) {
                _collections.add(const SetWorkspacePaused(true));
              }
            }
          },
        ),
        BlocListener<SettingsBloc, SettingsState>(
          listenWhen: (previous, next) =>
              previous.workspaceChangePending && !next.workspaceChangePending,
          listener: (_, _) => _persistPause(preferencesSaved: true),
        ),
      ],
      child: BlocListener<CollectionsBloc, CollectionsState>(
        listenWhen: (prev, next) =>
            !identical(prev.workspaceOpening, next.workspaceOpening),
        listener: (context, state) {
          final messenger =
              ScaffoldMessenger.maybeOf(context) ??
              appMessengerKey.currentState;
          if (messenger != null) dismissAppAction(messenger, _opening);
          _opening = state.workspaceOpening;
        },
        child: BlocListener<CollectionsBloc, CollectionsState>(
          listenWhen: (prev, next) =>
              prev.collections != next.collections ||
              prev.isLoading != next.isLoading ||
              (_pendingBootImportRoot != null &&
                  prev.saveFailed &&
                  !next.saveFailed),
          listener: _onCollections,
          child: widget.child,
        ),
      ),
    );
  }

  void _onCollections(BuildContext context, CollectionsState state) {
    final settings = _settings.state;
    final path = settings.activeWorkspacePath;
    // A change and a folder choice can reach their two blocs in the same
    // turn, before CollectionWorkspaceChanged can protect the first edit.
    if (settings.workspaceChangePending &&
        !state.library.workspacePaused &&
        !state.isLoading) {
      _collections.add(const SetWorkspacePaused(true));
    }
    if (path == null || path.isEmpty) {
      if (settings.workspaceChangePending) return;
      final saved = settings.settings.workspacePath;
      if (settings.workspaceAccessFailed && saved != null && saved.isNotEmpty) {
        // Remember a divergence without ever opening the saved folder.
        if (state.library.workspacePaused && !_sync.isPaused(saved)) {
          _sync.pauseWorkspace(saved);
        }
        return;
      }
      // Portable backups intentionally omit the workspace connection.
      if (state.library.workspacePaused && !state.isLoading) {
        _collections.add(const SetWorkspacePaused(false));
      }
      return;
    }
    // A checkout may already own the folder before boot receives its
    // first tree. Let the service protect new edits during that scan too.
    if (path != _pendingBootImportRoot || _sync.isMirroringSuspended) {
      _pendingBootImportRoot = null;
      _sync.scheduleMirror(path, state.collections);
      return;
    }
    // Neither an unread box nor an edit made while it is unavailable is a
    // safe baseline for a disk-wins import. Wait for recovery, or preserve
    // both versions until the user chooses one.
    if (state.library.workspacePaused ||
        ((state.saveFailed || state.isLoading) &&
            state.collections.isNotEmpty)) {
      _pendingBootImportRoot = null;
      _sync.pauseWorkspace(path);
      return;
    }
    if (state.isLoading || state.saveFailed) return;
    unawaited(_runBootImport(context, path));
  }

  /// Disk → Hive import of the boot-connected workspace, mirroring
  /// `BranchSyncListener`'s reload discipline: the read AND the
  /// ReplaceCollections hand-off run inside
  /// [WorkspaceSyncService.withAutomaticReload], and a
  /// zero-duration yield lets the bloc's synchronous emit reach listeners
  /// before mirroring resumes (see BranchSyncListener before changing this).
  Future<void> _runBootImport(BuildContext context, String root) async {
    _pendingBootImportRoot = null;
    // Everything the awaits below need is read from the context up front —
    // the listener context must not be touched after an await.
    final sync = context.read<WorkspaceSyncService>();
    final collections = context.read<CollectionsBloc>();
    final settings = context.read<SettingsBloc>();
    final before = collections.state.collections;
    final connection = sync.connection;
    bool current() =>
        mounted &&
        sync.connection == connection &&
        settings.state.activeWorkspacePath == root;
    // maybeOf, not of: in production this widget sits ABOVE MaterialApp, so
    // there is no ScaffoldMessenger ancestor — reach the app's root messenger
    // via appMessengerKey instead, degrading to a log only if that too is
    // absent. (Tests host it under a Scaffold and assert the snackbar.)
    final messenger =
        ScaffoldMessenger.maybeOf(context) ?? appMessengerKey.currentState;
    final strings = messenger?.context.l10n ?? english;
    await sync.withAutomaticReload(() async {
      final List<CollectionNodeEntity> onDisk;
      try {
        onDisk = await sync.readForReload(root);
      } on Object catch (error) {
        if (!current()) return;
        if (!identical(collections.state.collections, before)) {
          sync.pauseWorkspace(root);
        }
        // Same contract as BranchSyncListener's failed reload: nothing is
        // wiped (the in-app tree is left as loaded from Hive) and sync.read
        // has already sticky-blocked mirroring for this root, so the stale
        // forest can never be written over the files on disk.
        showWorkspaceReadFailure(
          messenger,
          strings,
          strings.bootReadFailed,
          error,
        );
        return;
      }
      // The read can be slow (recursive dir scan + JSON parse per file).
      // If the workspace was disconnected or switched while it ran, this
      // result belongs to a root that is no longer connected — importing it
      // would clobber the tree the settings tile just installed.
      if (!current() || sync.isPaused(root)) return;
      if (!identical(collections.state.collections, before)) {
        sync.pauseWorkspace(root);
        return;
      }
      sync.acceptReload(root);
      final merged = CollectionsTreeHelper.sort(
        CollectionsTreeHelper.overlayLocalOnly(
          onDisk,
          collections.state.collections,
        ),
      );
      // The common boot (disk == Hive, no external git activity) needs no
      // replace at all — skip the redundant emission + Hive write.
      if (listEquals(merged, collections.state.collections)) return;
      // A blocked mirror left local edits that a boot import would lose.
      // Keep both versions until the user picks a workspace again.
      if (CredentialReview.scan(collections.state.collections).isNotEmpty) {
        settings.add(const UpdateWorkspacePath(null));
        if (messenger != null) {
          showAppSnackBarVia(messenger, strings.credentialDiverged);
        }
        return;
      }
      final applied = await replaceReviewedCollections(
        collections,
        before: before,
        next: merged,
      );
      if (!applied && current()) sync.pauseWorkspace(root);
    });
  }
}
