// Settings control for the git-friendly workspace folder: choose/reload/
// disconnect, plus a macOS reconnect prompt when a connected path has no
// stored security-scoped bookmark. Lives in the collections feature (it
// coordinates CollectionsBloc + WorkspaceSyncService); the settings dialog
// just embeds it. Desktop/mobile only.
//
// CHOOSE FOLDER inspects only local files and Git metadata. Revalidate after
// consent before committing an import/export. Only read an active mirror
// after draining it. The gate covers ReplaceCollections and its listeners,
// never the confirmation dialog (it would drop unrelated edits).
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
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/widgets/reviewed_collections.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_read_message.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_target.dart';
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
          p.settings.workspaceBookmark != n.settings.workspaceBookmark ||
          p.workspaceAccessFailed != n.workspaceAccessFailed,
      builder: (context, state) {
        final path = state.settings.workspacePath;
        // A saved bookmark may fail to resolve on this launch. Keep it
        // intact and offer the same reconnect action as a legacy folder.
        final needsReconnect =
            WorkspaceBookmarks.supported &&
            path != null &&
            path.isNotEmpty &&
            (state.settings.workspaceBookmark == null ||
                state.workspaceAccessFailed);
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
                WorkspaceActions._all(
                  path,
                  canReload: !state.workspaceAccessFailed,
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
    required List<CollectionNodeEntity> before,
    required List<CollectionNodeEntity> onDisk,
    bool Function()? canReport,
    bool Function()? connected,
    VoidCallback? connect,
    bool protectUntilConnected = false,
  }) async {
    final previous = settings.state.activeWorkspacePath;
    final connection = sync.connection;
    final imported = await replaceReviewedCollections(
      collections,
      before: before,
      next: CollectionsTreeHelper.overlayLocalOnly(onDisk, before),
      protectUntilConnected: protectUntilConnected,
    );
    if (sync.connection != connection ||
        settings.state.activeWorkspacePath != previous) {
      return false;
    }
    if (!imported) {
      // A new target must not take over after a late edit. An edit in
      // the old folder may have missed its mirror while the gate was up.
      if (previous != null) sync.pauseWorkspace(previous);
      if (messenger.mounted && canReport?.call() != false) {
        showAppSnackBarVia(messenger, strings.persistenceChanged);
      }
      return false;
    }
    final applied = collections.state.collections;
    if (connect != null) {
      connect();
      await Future<void>.delayed(Duration.zero);
    }
    final saved = await _saveLocal(
      collections,
      messenger,
      strings,
      canReport: canReport,
    );
    if (connected?.call() == false) return false;
    if (!saved || !identical(applied, collections.state.collections)) {
      if (settings.state.activeWorkspacePath == path) {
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

  static Future<void> _choose(_FolderChoice choice) async {
    final context = choice.context;
    final sync = context.read<WorkspaceSyncService>();
    final branches = context.read<BranchService>();
    final collections = context.read<CollectionsBloc>();
    final settings = context.read<SettingsBloc>();
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.l10n;
    final currentPath = settings.state.activeWorkspacePath;
    final connection = sync.connection;
    final before = collections.state.collections;

    bool isCurrent() {
      if (!choice.active ||
          sync.connection != connection ||
          currentPath != settings.state.activeWorkspacePath) {
        return false;
      }
      if (sync.isMirroringSuspended) {
        showAppSnackBarVia(messenger, strings.gitBusy);
        return false;
      }
      if (identical(before, collections.state.collections)) return true;
      showAppSnackBarVia(messenger, strings.workspacePreviewChanged);
      return false;
    }

    if (!isCurrent()) return;
    final picked = await pickWorkspaceDirectory();
    if (picked == null || !isCurrent()) return;
    final path = picked.path;

    // Drain before inspecting the active folder (e.g. restoring a macOS
    // bookmark). A different target must be selectable even when the old
    // folder is unwritable. Do not force a save just to preview another root.
    Future<bool> drain() async {
      final flushed = await sync.flushPending();
      if (!isCurrent()) return false;
      if (!flushed && path == currentPath && !sync.isPaused(path)) {
        showAppSnackBarVia(messenger, strings.workspaceWriteFailed);
        return false;
      }
      return true;
    }

    if (path == currentPath && !await drain()) return;
    Future<({String revision, int count, BranchStatus git})> preview() async {
      final (snapshot, git) = await (
        sync.inspect(path),
        branches.preview(path),
      ).wait;
      // Keep only the summary while the question is open.
      return (
        revision: snapshot.revision,
        count: snapshot.forest.length,
        git: git,
      );
    }

    void failed() {
      if (!choice.active ||
          sync.connection != connection ||
          settings.state.activeWorkspacePath != currentPath) {
        return;
      }
      if (path == currentPath) sync.pauseWorkspace(path);
      showAppSnackBarVia(messenger, strings.folderFailed);
    }

    final ({String revision, int count, BranchStatus git}) shown;
    try {
      shown = await preview();
    } on Object {
      failed();
      return;
    }
    if (!context.mounted || !isCurrent()) return;

    // A separate workspace can live under a matching slug, out of sight
    // of the parent manifest. Check before asking and again after consent.
    Future<bool> canExport() async {
      final issue = await sync.exportIssue(path, before);
      if (!isCurrent()) return false;
      if (issue == null) return true;
      showAppSnackBarVia(
        messenger,
        issue == WorkspaceMirrorIssue.overlap
            ? strings.workspaceOverlap
            : strings.folderFailed,
      );
      return false;
    }

    final importing = shown.count > 0;
    if (!importing && !await canExport()) return;
    if (!context.mounted || !isCurrent()) return;
    var accepted = false;
    choice.reviewing = true;
    await ConfirmDialog.show(
      context,
      title: importing ? strings.importWorkspace : strings.exportWorkspace,
      message: [
        if (importing)
          strings.replaceCollections(shown.count)
        else
          strings.writeCollections,
        workspaceTarget(strings, path, shown.git),
        [
          strings.workspaceMirrorInfo,
          if (shown.git.hasRemote) strings.workspaceFetchInfo,
        ].join(' '),
      ].join('\n\n'),
      confirmLabel: importing ? strings.importAction : strings.exportAction,
      destructive: importing,
      onConfirm: () => accepted = true,
    );
    choice.reviewing = false;
    if (!accepted || !isCurrent()) return;
    if (!await _saveLocal(
          collections,
          messenger,
          strings,
          canReport: () => choice.active,
        ) ||
        !isCurrent() ||
        !await drain()) {
      return;
    }

    // Compare the actual files, not the generated model IDs. Duplicate IDs
    // in otherwise valid merged workspaces are assigned afresh by each read.
    final List<CollectionNodeEntity> onDisk;
    try {
      final (snapshot, git) = await (
        sync.inspect(path),
        branches.preview(path),
      ).wait;
      if (!isCurrent()) return;
      if (snapshot.revision != shown.revision ||
          git != shown.git ||
          snapshot.forest.length != shown.count) {
        if (path == currentPath) sync.pauseWorkspace(path);
        showAppSnackBarVia(messenger, strings.workspacePreviewChanged);
        return;
      }
      onDisk = snapshot.forest;
    } on Object {
      failed();
      return;
    }

    void connect() {
      settings.add(UpdateWorkspacePath(path, bookmark: picked.bookmark));
    }

    final replacing = settings.state.replacesWorkspace(path, picked.bookmark);
    if (importing) {
      // An import must never mirror itself over the files just read. Preserve
      // local-only examples and secret values when reconnecting the same IDs.
      final saved = await sync.withMirroringSuspended(() {
        return _finishImport(
          path,
          sync,
          collections,
          settings,
          messenger,
          strings,
          before: before,
          onDisk: onDisk,
          connect: connect,
          protectUntilConnected: replacing,
          canReport: () => choice.active,
        );
      });
      if (!saved) return;
    } else {
      if (!await canExport()) return;
      sync
        ..acceptReload(path, changingGrant: replacing)
        ..scheduleMirror(path, before);
      connect();
      // Let the connection update settle before verifying the first export.
      await Future<void>.delayed(Duration.zero);
      if (!await sync.flushPending()) return;
    }
    if (messenger.mounted && choice.active) {
      showAppSnackBarVia(messenger, strings.connectedWorkspace);
    }
  }

  // Git may start during the confirmation or a save.
  // Check again at every handoff before inspecting or replacing either copy.
  static bool _busy(BuildContext context, WorkspaceSyncService sync) {
    if (!context.mounted) return true;
    if (!sync.isMirroringSuspended) return false;
    showAppSnackBar(context, context.l10n.gitBusy);
    return true;
  }

  /// Shared by Settings and the workspace pause notice. A paused folder
  /// always requires explicit consent before replacing the local tree.
  static Future<void> _reload(_FolderChoice choice, String path) async {
    final context = choice.context;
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
        settings.state.activeWorkspacePath == path;
    bool active() => choice.active && connected();
    bool available() {
      if (!active() || _busy(context, sync)) return false;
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
      choice.reviewing = true;
      await ConfirmDialog.show(
        context,
        title: strings.importWorkspace,
        message: strings.persistenceReplace,
        confirmLabel: strings.importAction,
        onConfirm: () => accepted = true,
      );
      choice.reviewing = false;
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
    if (!await _saveLocal(collections, messenger, strings, canReport: active)) {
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
      } on Object catch (error) {
        // A failed read (e.g. one malformed .req.json) must never masquerade
        // as an empty workspace: ReplaceCollections(const []) would wipe the
        // in-app tree, and the next mirror would delete the files on disk
        // too.
        if (connected() && !identical(before, collections.state.collections)) {
          sync.pauseWorkspace(path);
        }
        if (active()) {
          showWorkspaceReadFailure(
            messenger,
            strings,
            strings.reloadReadFailed,
            error,
          );
        }
        return null;
      }
      if (!connected()) return null;
      if (!identical(before, collections.state.collections)) {
        sync.pauseWorkspace(path);
        if (active()) showAppSnackBarVia(messenger, strings.persistenceChanged);
        return null;
      }
      if (!active()) return null;
      final saved = await _finishImport(
        path,
        sync,
        collections,
        settings,
        messenger,
        strings,
        before: before,
        onDisk: onDisk,
        canReport: active,
        connected: connected,
      );
      return saved ? onDisk.length : null;
    });
    if (reloaded == null || !active()) return;
    showAppSnackBarVia(messenger, strings.reloaded(reloaded));
  }
}

/// One uninterrupted visit to Settings or the pause notice. A route may
/// remain mounted during its closing animation, or return after a dialog.
class _FolderChoice {
  new(this.context) : _owner = ModalRoute.of(context);

  final BuildContext context;
  final ModalRoute<dynamic>? _owner;
  bool reviewing = false;
  bool interrupted = false;

  bool get active =>
      context.mounted && !interrupted && _owner?.isCurrent != false;
}

/// Keep one picker/reload at a time, including slow local volume reads.
class WorkspaceActions extends StatefulWidget {
  const new _all(this.path, {required this.canReload})
    : style = null,
      singleAction = false;
  const new reload(String this.path, {this.style, super.key})
    : canReload = true,
      singleAction = true;
  const new choose({this.style, super.key})
    : path = null,
      canReload = false,
      singleAction = true;
  final String? path;
  final ButtonStyle? style;
  final bool canReload;
  final bool singleAction;

  @override
  State<WorkspaceActions> createState() => _WorkspaceActionsState();
}

class _WorkspaceActionsState extends State<WorkspaceActions> {
  _FolderChoice? _choice;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The import/export confirmation intentionally covers Settings.
    final choice = _choice;
    if (choice != null &&
        !choice.reviewing &&
        ModalRoute.isCurrentOf(context) == false) {
      choice.interrupted = true;
    }
  }

  Future<void> _run(Future<void> Function(_FolderChoice) action) async {
    if (_choice != null) return;
    final choice = _FolderChoice(context);
    setState(() => _choice = choice);
    try {
      await action(choice);
    } finally {
      if (mounted) setState(() => _choice = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.path;
    final busy = _choice != null;
    final reload = path == null || !widget.canReload
        ? null
        : TextButton(
            style: widget.style,
            onPressed: busy
                ? null
                : () => _run(
                    (choice) => WorkspaceSettingsTile._reload(choice, path),
                  ),
            child: Text(context.l10n.reloadDisk),
          );
    final choose = TextButton(
      style: widget.style,
      onPressed: busy ? null : () => _run(WorkspaceSettingsTile._choose),
      child: Text(context.l10n.chooseFolder),
    );
    if (widget.singleAction) return reload ?? choose;
    return Wrap(
      spacing: context.appLayout.tabSpacing,
      children: [
        choose,
        ?reload,
        if (path != null)
          TextButton(
            onPressed: busy
                ? null
                : () => context.read<SettingsBloc>().add(
                    const UpdateWorkspacePath(null),
                  ),
            child: Text(context.l10n.disconnect),
          ),
      ],
    );
  }
}
