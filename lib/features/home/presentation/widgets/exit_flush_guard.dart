// Drain debounced tab, collection and workspace writes before process exit or
// installer handoff. A failed save leaves the editor live and retryable.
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
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/l10n/l10n.dart';

typedef _FlushResult = ({bool local, bool workspace});

class ExitFlushGuard extends StatefulWidget {
  const new({required this.child, this.flushStorage, super.key});

  /// An installer may never bypass a failed save or close the live blocs.
  static Future<void> beforeUpdate(BuildContext context) async {
    final owner = context.findAncestorStateOfType<_ExitFlushGuardState>();
    if (owner == null) throw StateError('Missing exit persistence guard');
    final result = await owner._flushAll();
    if (!result.local || !result.workspace) {
      throw const PersistenceFailure('Could not save before update');
    }
  }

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
    final result = await _flushAll();
    if (result.local && result.workspace) return AppExitResponse.exit;
    // The guard is above MaterialApp. Use the mounted shell for its
    // Navigator, localization and theme, even when Settings is open.
    final page = _surface.currentContext;
    if (page == null || !page.mounted) return AppExitResponse.cancel;
    final strings = page.l10n;
    var confirmed = false;
    await ConfirmDialog.show(
      page,
      title: strings.persistenceExitTitle,
      message: result.local
          ? strings.persistenceExitFolder
          : strings.persistenceExitLocal,
      confirmLabel: strings.persistenceQuit,
      cancelLabel: strings.persistenceStay,
      onConfirm: () => confirmed = true,
    );
    return confirmed ? AppExitResponse.exit : AppExitResponse.cancel;
  }

  Future<bool> _attempt(Future<void> Function() save) async {
    try {
      await save().timeout(_timeout);
      return true;
    } on Object {
      // Storage and folder errors can include paths and request contents.
      return false;
    }
  }

  Future<_FlushResult> _flushAll() async {
    final request = ++_latest;
    final tabs = context.read<TabsBloc>();
    final collections = context.read<CollectionsBloc>();
    final workspace = context.read<WorkspaceSyncService>();
    final settings = context.read<SettingsBloc?>();
    final path = settings?.state.settings.workspacePath;
    final drainWorker = widget.flushStorage;
    final started = Stopwatch()..start();
    while (true) {
      final beforeTabs = tabs.state;
      var beforeTree = collections.state;
      final results = await Future.wait([
        _attempt(tabs.flushPendingSaves),
        _attempt(collections.flushPendingSaves),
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
      ]);
      final folder = results[2];
      if (!folder &&
          path != null &&
          settings?.state.settings.workspacePath == path) {
        // A timeout has no service error yet. Persist the pause before a
        // user can choose to quit, so boot cannot discard a newer local edit.
        if (workspace.issue.value == null) workspace.pauseWorkspace(path);
        if (results[1] && !beforeTree.library.workspacePaused) {
          results[1] = await _attempt(collections.flushPendingSaves);
          beforeTree = collections.state;
        }
      }
      // Still flush the successful writes if any sibling failed.
      final worker = drainWorker == null || await _attempt(drainWorker);
      final changed =
          !identical(beforeTabs.panels, tabs.state.panels) ||
          beforeTabs.activePanelId != tabs.state.activePanelId ||
          !identical(beforeTree.collections, collections.state.collections) ||
          !identical(beforeTree.library, collections.state.library);
      final local = results[0] && results[1] && worker;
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
                  collections.state.saveFailed),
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
  const new({super.key});

  @override
  State<SaveFailureNotice> createState() => _SaveFailureNoticeState();
}

class _SaveFailureNoticeState extends State<SaveFailureNotice> {
  bool _retrying = false;

  Future<void> _retry(
    _ExitFlushGuardState owner,
    WorkspaceSyncService workspace,
  ) async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      workspace.retryMirror(
        context.read<SettingsBloc?>()?.state.settings.workspacePath,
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
    if (owner == null) return const SizedBox.shrink();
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
        if (!local && !folder) return const SizedBox.shrink();
        final strings = context.l10n;
        final colors = Theme.of(context).colorScheme;
        final layout = context.appLayout;
        final message = local
            ? strings.persistenceLocal
            : switch (issue) {
                WorkspaceMirrorIssue.credentials => strings.credentialBlocked,
                WorkspaceMirrorIssue.reload => strings.persistenceReload,
                _ => strings.persistenceFolder,
              };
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
                    if (!local && issue == WorkspaceMirrorIssue.credentials)
                      TextButton(
                        style: actionStyle,
                        onPressed: () => reviewCredentials(
                          context,
                          context.read<CollectionsBloc>().state.collections,
                        ),
                        child: Text(strings.credentialTitle),
                      )
                    else if (!local &&
                        issue == WorkspaceMirrorIssue.reload &&
                        path != null)
                      TextButton(
                        style: actionStyle,
                        onPressed: () =>
                            WorkspaceSettingsTile.reload(context, path),
                        child: Text(strings.reloadDisk),
                      )
                    else
                      TextButton(
                        style: actionStyle,
                        onPressed: _retrying
                            ? null
                            : () => _retry(owner, workspace),
                        child: Text(strings.persistenceRetry),
                      ),
                    if (folder && !local)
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
      },
    );
  }
}
