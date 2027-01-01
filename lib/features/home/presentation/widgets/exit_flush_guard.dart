// Drain editor, preference, environment and workspace writes before process
// exit or installer handoff. A failed save keeps the editor open for retry.
// Hide is best effort. Only an explicit exit can offer to quit anyway.
import 'dart:async';
import 'dart:ui';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/widgets/credential_review_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_settings_tile.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/settings/domain/repositories/backup_repository.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/widgets/backup_settings_tile.dart';
import 'package:getman/features/settings/presentation/widgets/settings_controls.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/l10n/l10n.dart';

typedef _FlushResult = ({bool local, bool workspace});

class ExitFlushGuard extends StatefulWidget {
  const new({required this.child, this.flushStorage, super.key});

  /// An installer may never bypass a failed save or close the live blocs.
  static Future<void> beforeUpdate(BuildContext context) async {
    final owner = context.findAncestorStateOfType<_ExitFlushGuardState>();
    if (owner == null) throw StateError('Missing exit persistence guard');
    final result = await owner._flushAll(commitDraft: true);
    if (!owner.mounted ||
        !result.local ||
        !result.workspace ||
        _restoreAtRisk(owner.context)) {
      throw const PersistenceFailure('Could not save before update');
    }
  }

  static bool _restoreAtRisk(BuildContext context) =>
      BackupSettingsTile.cancellationUnconfirmed(
        context.read<BackupRepository?>(),
      );

  static String updateFailureMessage(BuildContext context) =>
      _restoreAtRisk(context)
      ? context.l10n.cancelRestoreUpdateBlocked
      : context.l10n.updateSaveFailed;

  final Widget child;
  final Future<void> Function()? flushStorage;

  @override
  State<ExitFlushGuard> createState() => _ExitFlushGuardState();
}

class _ExitFlushGuardState extends State<ExitFlushGuard> {
  // A disconnected network folder must not leave an exit request pending
  // indefinitely. A timeout is a failed acknowledgement, never a success.
  static const _timeout = Duration(seconds: 8);
  final GlobalKey _surface = GlobalKey(debugLabel: 'Save recovery');
  // Worker failures and timeouts have no bloc emission of their own.
  final _confirmed = ValueNotifier<_FlushResult>((
    local: true,
    workspace: true,
  ));
  int _latest = 0;
  AppLifecycleListener? _listener;
  Future<AppExitResponse>? _exit;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(
      onExitRequested: () =>
          _exit ??= _requestExit().whenComplete(() => _exit = null),
      onHide: () => unawaited(_flushAll()),
    );
  }

  @override
  void dispose() {
    _listener?.dispose();
    _confirmed.dispose();
    super.dispose();
  }

  Future<AppExitResponse> _requestExit() async {
    final result = await _flushAll(commitDraft: true);
    if (!mounted) return AppExitResponse.cancel;
    final restore = ExitFlushGuard._restoreAtRisk(context);
    if (result.local && result.workspace && !restore) {
      return AppExitResponse.exit;
    }
    // The guard is above MaterialApp. Use the mounted shell for its
    // Navigator, localization and theme, even when Settings is open.
    final page = _surface.currentContext;
    if (page == null || !page.mounted) return AppExitResponse.cancel;
    final strings = page.l10n;
    var confirmed = false;
    await ConfirmDialog.show(
      page,
      title: restore
          ? strings.cancelRestoreExitTitle
          : strings.persistenceExitTitle,
      message: [
        if (restore) strings.cancelRestoreExitWarning,
        if (!result.local)
          strings.persistenceExitLocal
        else if (!result.workspace)
          strings.persistenceExitFolder,
      ].join('\n\n'),
      confirmLabel: strings.persistenceQuit,
      cancelLabel: strings.persistenceStay,
      onConfirm: () => confirmed = true,
    );
    if (!confirmed || !mounted) return AppExitResponse.cancel;
    // Consent to quit despite an unrelated write failure does not include
    // a new risk of restoring the backup.
    if (!restore && ExitFlushGuard._restoreAtRisk(context)) {
      return AppExitResponse.cancel;
    }
    return AppExitResponse.exit;
  }

  static Future<bool> _attempt(Future<void> Function()? save) async {
    if (save == null) return true;
    try {
      await save().timeout(_timeout);
      return true;
    } on Object {
      // Storage and folder errors can include paths and request contents.
      return false;
    }
  }

  // A watch can fail without replacing its list while the worker drains.
  static bool _preferenceFailure(
    SettingsBloc? settings,
    EnvironmentsBloc? environments,
    EditorLibraryCubit? library,
  ) =>
      settings?.state.saveFailed == true ||
      library?.state.saveFailed == true ||
      environments?.state.saveFailed == true ||
      environments?.state.loadFailed == true;

  Future<_FlushResult> _flushAll({bool commitDraft = false}) async {
    final request = ++_latest;
    final tabs = context.read<TabsBloc>();
    final collections = context.read<CollectionsBloc>();
    final workspace = context.read<WorkspaceSyncService>();
    final settings = context.read<SettingsBloc?>();
    final environments = context.read<EnvironmentsBloc?>();
    final library = context.read<EditorLibraryCubit?>();
    // Hide and retry drain committed changes only. A request can finish
    // while a history limit is half typed, even after the window returns.
    if (commitDraft) SettingsNumberField.flushFocused(settings);
    final drainWorker = widget.flushStorage;
    // Observe a known cancellation alongside the other saves so a slow
    // worker does not add a second timeout to the same exit decision.
    final backups = commitDraft ? context.read<BackupRepository?>() : null;
    var cancellation = BackupSettingsTile.waitForCancellation(
      backups,
      _timeout,
    );
    final started = Stopwatch()..start();
    while (true) {
      final beforeTabs = tabs.state;
      var beforeTree = collections.state;
      final beforeSettings = settings?.state.settings;
      final beforeEnvironments = environments?.state.environments;
      final beforeLibrary = library?.state.data;
      final path = settings?.state.activeWorkspacePath;
      var (
        tabsSaved,
        treeSaved,
        settingsSaved,
        environmentsSaved,
        librarySaved,
        folder,
      ) = await (
        _attempt(tabs.flushPendingSaves),
        _attempt(collections.flushPendingSaves),
        _attempt(settings?.flushPendingSaves),
        _attempt(environments?.flushPendingSaves),
        _attempt(library?.flushPendingSaves),
        // On the next boot the folder wins over Hive. An unacknowledged
        // mirror can therefore lose an edit even after a local save.
        _attempt(() async {
          if (await workspace.flushPending()) return;
          // A deliberately paused pair is already recoverable locally.
          // Git still sees a failed flush until the pause is resolved.
          if (beforeTree.library.workspacePaused &&
              workspace.issue.value == WorkspaceMirrorIssue.reload) {
            return;
          }
          throw const PersistenceFailure('Workspace mirror failed');
        }),
      ).wait;
      if (!folder &&
          path != null &&
          settings?.state.activeWorkspacePath == path) {
        // A timeout has no service error yet. Persist the pause before a
        // user can choose to quit, so boot cannot discard a newer local edit.
        if (workspace.issue.value == null) workspace.pauseWorkspace(path);
        if (treeSaved && !beforeTree.library.workspacePaused) {
          treeSaved = await _attempt(collections.flushPendingSaves);
          beforeTree = collections.state;
        }
      }
      // Still flush the successful writes if any sibling failed.
      final worker = await _attempt(drainWorker);
      // A cancellation can start while any of the saves above is pending.
      // It lives outside the worker. Wait before testing for later edits.
      cancellation ??= BackupSettingsTile.waitForCancellation(
        backups,
        _timeout,
      );
      if (cancellation != null) await cancellation;
      final changed =
          (commitDraft && SettingsNumberField.flushFocused(settings)) ||
          !identical(beforeTabs.panels, tabs.state.panels) ||
          beforeTabs.activePanelId != tabs.state.activePanelId ||
          !identical(beforeTree.collections, collections.state.collections) ||
          !identical(beforeTree.library, collections.state.library) ||
          !identical(beforeSettings, settings?.state.settings) ||
          !identical(beforeLibrary, library?.state.data) ||
          !identical(beforeEnvironments, environments?.state.environments);
      final preferenceFailure = _preferenceFailure(
        settings,
        environments,
        library,
      );
      final local = [
        tabsSaved,
        treeSaved,
        settingsSaved,
        environmentsSaved,
        librarySaved,
        !preferenceFailure,
        worker,
      ].every((confirmed) => confirmed);
      // Another edit may have arrived while a different queue was busy.
      if (changed && local && folder && started.elapsed < _timeout && mounted) {
        continue;
      }
      final complete = local && !changed;
      if (mounted && request == _latest) {
        _confirmed.value = (
          local:
              worker &&
              (complete ||
                  tabs.state.saveFailed ||
                  collections.state.saveFailed ||
                  preferenceFailure),
          workspace: folder || path == null || workspace.issue.value != null,
        );
      }
      return (local: complete, workspace: folder);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// One persistent, live notice for an unresolved save. It stays out of the
/// snackbar queue so it cannot obscure errors or consume an undo action.
class SaveFailureNotice extends StatefulWidget {
  const new({this.preferencesOnly = false, super.key});
  // A modal barrier prevents interaction with the underlying page. Carry
  // the same notice into the open editor without replacing its fields.
  final bool preferencesOnly;

  @override
  State<SaveFailureNotice> createState() => _SaveFailureNoticeState();
}

class _SaveFailureNoticeState extends State<SaveFailureNotice> {
  bool _retrying = false;

  Future<void> _retry(_ExitFlushGuardState? owner) async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      if (owner == null) {
        await Future.wait([
          _ExitFlushGuardState._attempt(
            context.read<SettingsBloc?>()?.flushPendingSaves,
          ),
          _ExitFlushGuardState._attempt(
            context.read<EnvironmentsBloc?>()?.flushPendingSaves,
          ),
        ]);
        return;
      }
      final library = context.read<EditorLibraryCubit?>();
      if (library?.state.loadFailed == true) {
        await _ExitFlushGuardState._attempt(library?.retryLoad);
        if (!mounted) return;
      }
      context.read<WorkspaceSyncService>().retryMirror(
        context.read<SettingsBloc?>()?.state.activeWorkspacePath,
        context.read<CollectionsBloc>().state.collections,
      );
      await owner._flushAll();
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final owner = context.findAncestorStateOfType<_ExitFlushGuardState>();
    final settingsFailed = context.select<SettingsBloc?, bool>(
      (b) => b?.state.saveFailed ?? false,
    );
    final env = context.select<EnvironmentsBloc?, ({bool read, bool write})>(
      (b) => (
        read: b?.state.loadFailed ?? false,
        write: b?.state.saveFailed ?? false,
      ),
    );
    final strings = context.l10n;
    final preference = switch ((settingsFailed, env.write, env.read)) {
      (true, false, false) => strings.persistenceSettings,
      (false, true, _) => strings.persistenceEnvironments,
      (false, false, true) => strings.persistenceEnvironmentRead,
      (false, false, false) => null,
      _ => strings.persistenceLocal,
    };
    if (widget.preferencesOnly) {
      if (preference == null) {
        return const SizedBox.shrink();
      }
      return _bar(context, preference);
    }
    if (owner == null) return const SizedBox.shrink();
    final library = context
        .select<EditorLibraryCubit?, ({bool read, bool write})>(
          (b) => (
            read: b?.state.loadFailed ?? false,
            write: b?.state.saveFailed ?? false,
          ),
        );
    final notice =
        preference ??
        switch (library) {
          (read: true, write: _) => strings.editorLibraryRead,
          (read: _, write: true) => strings.editorLibraryWrite,
          _ => null,
        };
    final tabsFailed = context.select<TabsBloc, bool>(
      // A failed initial read already offers retry in the empty editor.
      (b) => b.state.saveFailed && !b.state.workspaceUnread,
    );
    final treeFailed = context.select<CollectionsBloc, bool>(
      (b) => b.state.saveFailed,
    );
    final path = context.select<SettingsBloc?, String?>(
      (b) => b?.state.settings.workspacePath,
    );
    final reconnect = context.select<SettingsBloc?, bool>(
      (b) => b?.state.workspaceAccessFailed ?? false,
    );
    final workspace = context.read<WorkspaceSyncService>();
    return ListenableBuilder(
      key: owner._surface,
      listenable: Listenable.merge([owner._confirmed, workspace.issue]),
      builder: (context, _) {
        final issue = workspace.issue.value;
        final local = tabsFailed || treeFailed || !owner._confirmed.value.local;
        final folder =
            path != null &&
            (issue != null || !owner._confirmed.value.workspace);
        if (!local &&
            notice != null &&
            ModalRoute.isCurrentOf(context) != false) {
          return _bar(context, notice, owner: owner);
        }
        if (!local && !folder) return const SizedBox.shrink();
        final message = local
            ? strings.persistenceLocal
            : switch (issue) {
                WorkspaceMirrorIssue.credentials => strings.credentialBlocked,
                WorkspaceMirrorIssue.reload => strings.persistenceReload,
                WorkspaceMirrorIssue.overlap => strings.workspaceOverlap,
                _ => strings.persistenceFolder,
              };
        return _bar(
          context,
          message,
          owner: owner,
          path: folder && !local ? path : null,
          reconnect: reconnect,
          issue: local ? null : issue,
        );
      },
    );
  }

  Widget _bar(
    BuildContext context,
    String message, {
    _ExitFlushGuardState? owner,
    WorkspaceMirrorIssue? issue,
    String? path,
    bool reconnect = false,
  }) {
    final strings = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final layout = context.appLayout;
    final actionStyle = TextButton.styleFrom(
      foregroundColor: colors.onErrorContainer,
    );
    return Material(
      color: colors.errorContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: layout.inputPadding),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: layout.tabSpacing,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: TextStyle(color: colors.onErrorContainer),
                  ),
                ),
                if (issue == WorkspaceMirrorIssue.credentials)
                  TextButton(
                    style: actionStyle,
                    onPressed: () => reviewCredentials(
                      context,
                      context.read<CollectionsBloc>().state.collections,
                    ),
                    child: Text(strings.credentialTitle),
                  )
                else if (reconnect && path != null)
                  WorkspaceActions.choose(style: actionStyle)
                else if (issue == WorkspaceMirrorIssue.reload && path != null)
                  WorkspaceActions.reload(path, style: actionStyle)
                else
                  TextButton(
                    style: actionStyle,
                    onPressed: _retrying ? null : () => _retry(owner),
                    child: Text(strings.persistenceRetry),
                  ),
                if (path != null)
                  TextButton(
                    style: actionStyle,
                    onPressed: () => context.read<SettingsBloc>().add(
                      const UpdateWorkspacePath(null),
                    ),
                    child: Text(strings.disconnect),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
