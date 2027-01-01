// Settings control for the git-friendly workspace folder: choose/reload/
// disconnect, plus a macOS reconnect prompt when a connected path has no
// stored security-scoped bookmark. Lives in the collections feature (it
// coordinates CollectionsBloc + WorkspaceSyncService); the settings dialog
// just embeds it. Desktop/mobile only.
//
// Gotcha: CHOOSE FOLDER and RELOAD FROM DISK follow the same flush →
// suspended-read discipline as GitBranchService/BranchSyncListener:
// flushPending() first (abort on false — disk is stale), then the disk read
// and any ReplaceCollections dispatch inside withMirroringSuspended, so a
// debounced/in-flight mirror write can't race the directory walk and the
// freshly imported forest isn't immediately mirrored back over files the
// user may have just hand-edited.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/settings_section.dart';
import 'package:getman/core/utils/workspace/workspace_bookmark.dart';
import 'package:getman/core/utils/workspace/workspace_picker.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/l10n/l10n.dart';

/// Settings control for the git-friendly workspace folder. Lives in the
/// collections feature (it coordinates CollectionsBloc + the sync service); the
/// settings dialog just embeds it. Desktop/mobile only.
class WorkspaceSettingsTile extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final theme = Theme.of(context);

    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (p, n) =>
          p.settings.workspacePath != n.settings.workspacePath ||
          p.settings.workspaceBookmark != n.settings.workspaceBookmark,
      builder: (context, state) {
        final path = state.settings.workspacePath;
        // macOS: a connected folder with no stored security-scoped bookmark
        // (e.g. connected before this feature) cannot be written after a
        // relaunch under the sandbox until it is reconnected once.
        final needsReconnect =
            WorkspaceBookmarks.supported &&
            path != null &&
            state.settings.workspaceBookmark == null;
        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: layout.inputPadding,
            vertical: layout.tabSpacing,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SettingsSectionHeading(
                Icons.folder_outlined,
                context.l10n.workspace,
              ),
              SizedBox(height: layout.tabSpacing),
              if (kIsWeb)
                Text(
                  context.l10n.nativeOnly,
                  style: settingsDescriptionStyle(context),
                )
              else ...[
                Text(
                  path ?? context.l10n.noWorkspace,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: settingsDescriptionStyle(context),
                ),
                if (needsReconnect) ...[
                  SizedBox(height: layout.tabSpacing),
                  Text(
                    context.l10n.reconnect,
                    style: TextStyle(
                      fontSize: layout.fontSizeSmall,
                      fontWeight: context.appTypography.titleWeight,
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],
                SizedBox(height: layout.tabSpacing),
                Wrap(
                  spacing: layout.tabSpacing,
                  children: [
                    TextButton(
                      onPressed: () => _choose(context),
                      child: Text(context.l10n.chooseFolder),
                    ),
                    if (path != null) WorkspaceReloadButton(path),
                    if (path != null)
                      TextButton(
                        onPressed: () => context.read<SettingsBloc>().add(
                          const UpdateWorkspacePath(null),
                        ),
                        child: Text(context.l10n.disconnect),
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  static Future<bool> _saveLocal(
    CollectionsBloc collections,
    ScaffoldMessengerState messenger,
    AppLocalizations strings, {
    bool Function()? canReport,
  }) async {
    try {
      await collections.flushPendingSaves();
      return true;
    } on PersistenceFailure {
      if (messenger.mounted && canReport?.call() != false) {
        showAppSnackBarVia(messenger, strings.persistenceLocal);
      }
      return false;
    }
  }

  /// The dispatch publishes the incoming tree before its first await.
  /// Capture that tree after the bloc's microtasks. A newer edit made while
  /// the local save lands was suppressed by the suspension, so keep both
  /// copies and let the user decide what to import.
  static Future<bool> _finishImport(
    String path,
    WorkspaceSyncService sync,
    CollectionsBloc collections,
    SettingsBloc settings,
    ScaffoldMessengerState messenger,
    AppLocalizations strings, {
    bool Function()? canReport,
    bool Function()? connected,
  }) async {
    await Future<void>.delayed(Duration.zero);
    final applied = collections.state.collections;
    final saved = await _saveLocal(
      collections,
      messenger,
      strings,
      canReport: canReport,
    );
    if (connected?.call() == false) return false;
    if (!saved || !identical(applied, collections.state.collections)) {
      if (settings.state.settings.workspacePath == path) {
        sync.pauseWorkspace(path);
      }
      if (saved && messenger.mounted && canReport?.call() != false) {
        showAppSnackBarVia(messenger, strings.persistenceChanged);
      }
      return false;
    }
    sync.acceptReload(path);
    return true;
  }

  // Git may start during the folder picker, a confirmation or a save.
  // Check again at every handoff before inspecting or replacing either copy.
  static bool _busy(BuildContext context, WorkspaceSyncService sync) {
    if (!context.mounted) return true;
    if (!sync.isMirroringSuspended) return false;
    showAppSnackBar(context, context.l10n.gitBusy);
    return true;
  }

  Future<void> _choose(BuildContext context) async {
    final sync = context.read<WorkspaceSyncService>();
    if (_busy(context, sync)) return;
    final picked = await pickWorkspaceDirectory();
    if (picked == null || !context.mounted || _busy(context, sync)) return;

    final collections = context.read<CollectionsBloc>();
    final settings = context.read<SettingsBloc>();
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.l10n;

    // Land any pending mirror write first: re-picking the CURRENTLY
    // connected folder (e.g. to restore a macOS bookmark) while a
    // debounced/in-flight write is still rewriting it would let the read
    // below walk a half-written tree and import a mixed old/new forest.
    // A failed flush only poisons THAT root — mirrors never target any
    // other folder — so it aborts only when re-picking the same path.
    // Vetoing a DIFFERENT folder would wedge the user: the flush failing
    // usually means the old folder is unwritable, which is exactly when
    // they need to switch away from it.
    final currentPath = settings.state.settings.workspacePath;
    final flushed = await sync.flushPending();
    if (!flushed && picked.path == currentPath && !sync.isPaused(picked.path)) {
      showAppSnackBarVia(messenger, strings.workspaceWriteFailed);
      return;
    }

    if (!await _saveLocal(collections, messenger, strings)) return;
    if (!context.mounted || _busy(context, sync)) return;
    final before = collections.state.collections;
    List<CollectionNodeEntity> onDisk;
    try {
      // Suspended so an edit landing while `read` walks the folder cannot
      // arm a mirror write that races the directory walk (reachable when
      // re-picking the currently connected folder — mirrors only ever
      // target the connected root).
      onDisk = await sync.withMirroringSuspended(
        () => sync.readForReload(picked.path),
      );
    } on Object catch (_) {
      // A failed read must never masquerade as an empty workspace — the
      // empty-folder branch would overwrite the folder's existing content
      // with the current collections.
      if (context.mounted &&
          ModalRoute.isCurrentOf(context) != false &&
          currentPath == settings.state.settings.workspacePath) {
        showAppSnackBarVia(messenger, strings.folderFailed);
      }
      return;
    }
    if (!context.mounted || _busy(context, sync)) return;

    bool isCurrent() {
      if (_busy(context, sync) ||
          currentPath != settings.state.settings.workspacePath) {
        return false;
      }
      if (identical(before, collections.state.collections)) return true;
      if (currentPath != null) sync.pauseWorkspace(currentPath);
      showAppSnackBarVia(messenger, strings.persistenceChanged);
      return false;
    }

    void connect() {
      settings.add(UpdateWorkspacePath(picked.path, bookmark: picked.bookmark));
    }

    if (onDisk.isNotEmpty) {
      unawaited(
        ConfirmDialog.show(
          context,
          title: strings.importWorkspace,
          message: strings.replaceCollections(onDisk.length),
          confirmLabel: strings.importAction,
          onConfirm: () {
            if (!isCurrent()) return;
            // The import dispatch runs with mirroring suspended, like
            // BranchSyncListener's post-git reload: CollectionsBloc's state
            // change would otherwise be mirrored straight back over the
            // files just imported — an immediate rewrite of content the
            // user may have hand-edited on disk.
            unawaited(
              sync.withMirroringSuspended(() async {
                // Overlay app-only data (secret values, examples) — a no-op
                // for a foreign folder, but reconnecting the same folder
                // (e.g. to restore a macOS bookmark) must not wipe them.
                collections.add(
                  ReplaceCollections(
                    CollectionsTreeHelper.overlayLocalOnly(
                      onDisk,
                      collections.state.collections,
                    ),
                  ),
                );
                connect();
                final saved = await _finishImport(
                  picked.path,
                  sync,
                  collections,
                  settings,
                  messenger,
                  strings,
                );
                if (saved && messenger.mounted) {
                  showAppSnackBarVia(messenger, strings.connectedWorkspace);
                }
              }),
            );
          },
        ),
      );
    } else {
      // A folder that looks empty can contain a separate workspace under
      // one of our destination slugs. Leave the current connection intact.
      if (!isCurrent()) return;
      final issue = await sync.exportIssue(picked.path, before);
      if (!isCurrent()) return;
      if (issue != null) {
        showAppSnackBarVia(
          messenger,
          issue == WorkspaceMirrorIssue.overlap
              ? strings.workspaceOverlap
              : strings.folderFailed,
        );
        return;
      }
      sync
        ..acceptReload(picked.path)
        ..scheduleMirror(picked.path, collections.state.collections);
      connect();
      // Let the connection update settle before verifying the first export.
      await Future<void>.delayed(Duration.zero);
      if (!await sync.flushPending()) return;
      if (messenger.mounted) {
        showAppSnackBarVia(messenger, strings.connectedWorkspace);
      }
    }
  }
}

/// Both Settings and the workspace pause notice own their reload for one
/// uninterrupted visit. The confirmation itself may cover the button.
class WorkspaceReloadButton extends StatefulWidget {
  const new(this.path, {this.style, super.key});
  final String path;
  final ButtonStyle? style;

  @override
  State<WorkspaceReloadButton> createState() => _WorkspaceReloadButtonState();
}

enum _ReloadPhase { idle, pending, confirming, retired }

class _WorkspaceReloadButtonState extends State<WorkspaceReloadButton> {
  _ReloadPhase _phase = _ReloadPhase.idle;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_phase == _ReloadPhase.pending &&
        ModalRoute.isCurrentOf(context) == false) {
      _phase = _ReloadPhase.retired;
    }
  }

  @override
  Widget build(BuildContext context) => TextButton(
    style: widget.style,
    onPressed: _phase == _ReloadPhase.idle ? _run : null,
    child: Text(context.l10n.reloadDisk),
  );

  Future<void> _run() async {
    if (_phase != _ReloadPhase.idle) return;
    setState(() => _phase = _ReloadPhase.pending);
    try {
      await _reload(widget.path);
    } finally {
      if (mounted) setState(() => _phase = _ReloadPhase.idle);
    }
  }

  Future<void> _reload(String path) async {
    final owner = ModalRoute.of(context);
    final sync = context.read<WorkspaceSyncService>();
    final connection = sync.connection;
    final collections = context.read<CollectionsBloc>();
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.l10n;
    final settings = context.read<SettingsBloc>();
    final before = collections.state.collections;
    final paused = sync.isPaused(path);

    bool connected() =>
        sync.connection == connection &&
        settings.state.settings.workspacePath == path;
    bool active() =>
        mounted &&
        _phase == _ReloadPhase.pending &&
        owner?.isCurrent != false &&
        connected();
    bool available() {
      if (!active() || WorkspaceSettingsTile._busy(context, sync)) return false;
      // A pause that appeared after the original click needs its own
      // review. A prior unpaused reload did not authorize replacing edits.
      if (!paused && sync.isPaused(path)) {
        showAppSnackBarVia(messenger, strings.persistenceChanged);
        return false;
      }
      return true;
    }

    if (!available()) return;
    if (paused) {
      var accepted = false;
      _phase = _ReloadPhase.confirming;
      await ConfirmDialog.show(
        context,
        title: strings.importWorkspace,
        message: strings.persistenceReplace,
        confirmLabel: strings.importAction,
        onConfirm: () => accepted = true,
      );
      _phase = _ReloadPhase.pending;
      if (!accepted || !available()) return;
    }
    // Land any pending mirror write first, or abort: reading while a
    // debounced/in-flight write is still rewriting the tree would import a
    // mixed old/new forest — which the next mirror would then write back
    // over the user's newest edit.
    final flushed = await sync.flushPending();
    if (!available()) return;
    if (!flushed && !(paused && sync.isPaused(path))) {
      showAppSnackBarVia(messenger, strings.reloadWriteFailed);
      return;
    }
    if (!await WorkspaceSettingsTile._saveLocal(
      collections,
      messenger,
      strings,
      canReport: active,
    )) {
      return;
    }
    if (!available()) return;
    if (!identical(before, collections.state.collections)) {
      showAppSnackBarVia(messenger, strings.persistenceChanged);
      return;
    }
    // The disk read + ReplaceCollections dispatch run with mirroring gated
    // off, same as BranchSyncListener's post-git reload: an edit landing
    // while `read` walks the workspace would arm a mirror of the pre-reload
    // forest, and the CollectionsBloc state change below would otherwise be
    // mirrored straight back over files the user may have just hand-edited
    // (a reload → mirror → reload loop). A null result means nothing was
    // replaced (failed read or torn-down tile).
    final reloaded = await sync.withMirroringSuspended<int?>(() async {
      final List<CollectionNodeEntity> onDisk;
      try {
        onDisk = await sync.readForReload(path);
      } on Object catch (_) {
        // A failed read (e.g. one malformed .req.json) must never masquerade
        // as an empty workspace: ReplaceCollections(const []) would wipe the
        // in-app tree, and the next mirror would delete the files on disk
        // too.
        if (connected() && !identical(before, collections.state.collections)) {
          sync.pauseWorkspace(path);
        }
        if (active()) showAppSnackBarVia(messenger, strings.reloadReadFailed);
        return null;
      }
      if (!connected()) return null;
      if (!identical(before, collections.state.collections)) {
        sync.pauseWorkspace(path);
        if (active()) showAppSnackBarVia(messenger, strings.persistenceChanged);
        return null;
      }
      if (!active()) return null;
      collections.add(
        ReplaceCollections(
          CollectionsTreeHelper.overlayLocalOnly(
            onDisk,
            collections.state.collections,
          ),
        ),
      );
      final saved = await WorkspaceSettingsTile._finishImport(
        path,
        sync,
        collections,
        settings,
        messenger,
        strings,
        canReport: active,
        connected: connected,
      );
      return saved ? onDisk.length : null;
    });
    if (reloaded == null || !active()) return;
    showAppSnackBarVia(messenger, strings.reloaded(reloaded));
  }
}
