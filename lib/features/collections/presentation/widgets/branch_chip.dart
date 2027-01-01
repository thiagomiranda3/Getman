// Collections-header chip: current branch + ahead/behind counts, with a menu
// for switch/new-branch/pull/push/stashes/PRs/fetch. Reports foreground
// visibility and workspace mirror writes to GitSyncBloc for quiet polling.
// Hidden on web, without a workspace, or when the workspace isn't a git repo.
//
// Gotcha: a pull halted on conflicts opens ConflictResolutionDialog exactly
// once per bump of GitSyncState.conflictToken, tracked via
// _lastConflictToken (seeded from bloc state on first build, not read in
// initState — GitSyncBloc may not be provided above this chip yet). That
// token is edge-delivered: if the chip is unmounted when it bumps (HISTORY
// tab, closed drawer), the seed consumes it silently — so the durable
// BranchStatus.rebaseInProgress flag renders a REBASE PAUSED chip (even with
// current == null, i.e. detached HEAD mid-rebase) that keeps the resolver
// and abort reachable after any remount or app restart.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/presentation/bloc/conflict_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/conflict_event.dart';
import 'package:getman/features/collections/presentation/bloc/conflict_state.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_state.dart';
import 'package:getman/features/collections/presentation/widgets/conflict_resolution_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/pull_requests_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/review_changes_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/stash_list_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_target.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/l10n/l10n.dart';

export 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart'
    show kAutoFetchInterval;

/// Collections-header chip: current branch + ahead/behind, opening the branch
/// and sync menu. Hidden on web, without a workspace, or when the workspace is
/// not a git repo (the Review dialog owns `git init`).
///
/// Automatic refresh is active only while the chip's view is visible,
/// focused and on stage. GitSyncBloc retains the cadence across remounts.
class BranchChip extends StatefulWidget {
  const new({super.key});

  @override
  State<BranchChip> createState() => _BranchChipState();
}

class _BranchChipState extends State<BranchChip> with WidgetsBindingObserver {
  StreamSubscription<String>? _mirrorSub;
  GitSyncBloc? _git;
  String? _root;
  int? _viewId;
  bool _focused = true;
  bool _onStage = true;
  bool _polling = false;
  final _watcher = Object();

  // Tracked locally (not derived from `previous` inside the listener, which
  // BlocConsumer doesn't expose) so the resolver opens exactly once per bump.
  // Seeded from `state.conflictToken` on the first BlocConsumer build (not
  // read from GitSyncBloc directly in initState — the workspace may not have
  // a git repo yet, or GitSyncBloc may not even be provided above this chip
  // in a screen that never renders it) so a BranchChip remount after an
  // earlier, already-resolved conflict doesn't replay a stale open.
  int? _lastConflictToken;

  // True between the REBASE PAUSED chip's ABORT REBASE confirm and the
  // abort's terminal ConflictBloc state, so the chip's ConflictBloc listener
  // only reacts to the abort *it* dispatched — never to transitions driven by
  // an open ConflictResolutionDialog (which handles its own completion).
  bool _abortingViaChip = false;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) return;
    WidgetsBinding.instance.addObserver(this);
    _mirrorSub = context.read<WorkspaceSyncService>().mirrored.listen((root) {
      if (!mounted || root != _root) return;
      if (context.read<SettingsBloc>().state.settings.workspacePath != root) {
        return;
      }
      _git?.add(LoadBranchStatus(root, silent: true));
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (kIsWeb) return;
    _onStage = TickerMode.valuesOf(context).enabled;
    final viewId = View.maybeOf(context)?.viewId;
    if (viewId != _viewId) {
      _viewId = viewId;
      _focused = true;
    }
    _bindWorkspace(context.read<SettingsBloc>().state.settings.workspacePath);
  }

  void _bindWorkspace(String? path) {
    final root = path?.isEmpty == true ? null : path;
    if (root != _root) {
      _root = root;
      _abortingViaChip = false;
      _lastConflictToken = null;
      _polling = false;
      if (root != null) _git = context.read<GitSyncBloc>();
      _git?.add(GitWorkspaceChanged(root));
      // A remount can miss a mirror write or an externally paused rebase.
      // Read the local branch again without resetting the remote cooldown.
      if (root != null && _git?.state.root == root) {
        _git?.add(LoadBranchStatus(root, silent: true));
      }
    }
    _syncActivity();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncActivity();

  @override
  void didChangeViewFocus(ui.ViewFocusEvent event) {
    if (_viewId != event.viewId) return;
    _focused = event.state == ui.ViewFocusState.focused;
    _syncActivity();
  }

  void _syncActivity() {
    final root = _root;
    if (root == null) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final active =
        _onStage &&
        _focused &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
    if (active == _polling) return;
    _polling = active;
    _git?.add(BranchPollingChanged(root, owner: _watcher, enabled: active));
  }

  @override
  void dispose() {
    if (!kIsWeb) WidgetsBinding.instance.removeObserver(this);
    unawaited(_mirrorSub?.cancel());
    final root = _root;
    final git = _git;
    if (root != null && git != null && !git.isClosed && _polling) {
      git.add(BranchPollingChanged(root, owner: _watcher, enabled: false));
    }
    super.dispose();
  }

  // A menu or prompt must retain the target it was opened on. Omit counts,
  // stashes and other branches, which may change while a menu is in use.
  Object _menuTarget(GitSyncState state) => (
    state.connection,
    BranchStatus(
      isRepo: state.branch.isRepo,
      current: state.branch.current,
      hasRemote: state.branch.hasRemote,
      remoteNames: state.branch.remoteNames,
      rebaseInProgress: state.branch.rebaseInProgress,
    ),
  );

  // The context belongs to the keyed target, including after a prompt
  // is confirmed. Reading Settings also closes the pre-rebuild gap between
  // a workspace change and disposal of the old menu.
  bool _current(BuildContext context, String root) =>
      context.mounted &&
      context.read<SettingsBloc>().state.settings.workspacePath == root &&
      context.read<GitSyncBloc>().state.root == root;

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();

    return BlocConsumer<SettingsBloc, SettingsState>(
      listenWhen: (p, n) =>
          p.settings.workspacePath != n.settings.workspacePath,
      listener: (_, state) => _bindWorkspace(state.settings.workspacePath),
      buildWhen: (p, n) => p.settings.workspacePath != n.settings.workspacePath,
      builder: (context, settingsState) {
        final root = settingsState.settings.workspacePath;
        if (root == null || root.isEmpty) return const SizedBox.shrink();

        return BlocConsumer<GitSyncBloc, GitSyncState>(
          key: ValueKey(root),
          buildWhen: (p, n) =>
              p.connection != n.connection ||
              p.branch != n.branch ||
              p.isBusy != n.isBusy,
          listenWhen: (p, n) =>
              (p.errorMessage != n.errorMessage && n.errorMessage != null) ||
              (p.status != n.status &&
                  n.status == GitSyncStatus.targetChanged) ||
              p.conflictToken != n.conflictToken,
          listener: (context, state) {
            if (state.root != root ||
                !_current(context, root) ||
                state.connection !=
                    context.read<GitSyncBloc>().state.connection) {
              return;
            }
            // A pull halted on conflicts — open the resolver. Checked first
            // and separately from the error path below: a conflicted pull is
            // NOT an error state, so the token is its only signal.
            // `_lastConflictToken` is always seeded by
            // the builder below before the first stream event can arrive, so
            // it is never null here.
            if (state.conflictToken != _lastConflictToken) {
              _lastConflictToken = state.conflictToken;
              unawaited(ConflictResolutionDialog.show(context, root: root));
              return;
            }
            if (state.status == GitSyncStatus.targetChanged) {
              showAppSnackBar(context, context.l10n.gitActionCanceled);
              return;
            }
            final message = state.errorMessage;
            if (message == null) return;
            if (message.contains('uncommitted changes')) {
              _promptDirty(context, root);
            } else {
              _showError(context, message);
            }
          },
          builder: (context, state) {
            // Seed on the first build from `bloc.state` (not a separate
            // `.read()` — this callback already has it) so a later real bump
            // is the only thing that can ever pop the dialog.
            _lastConflictToken ??= state.conflictToken;
            if (state.root != root) return const SizedBox.shrink();
            final branch = state.branch;
            if (!branch.isRepo) return const SizedBox.shrink();
            // A paused rebase detaches HEAD (current == null) — hiding the
            // chip here would make the resolver AND the branch menu
            // unreachable (the conflictToken bump is edge-delivered and may
            // already be consumed after a remount or app restart). The
            // durable flag keeps a way back on screen.
            if (!branch.rebaseInProgress && branch.current == null) {
              return const SizedBox.shrink();
            }
            return Builder(
              key: ValueKey(_menuTarget(state)),
              builder: (context) => branch.rebaseInProgress
                  ? _rebasePausedChip(context, root, state)
                  : _chip(context, root, state),
            );
          },
        );
      },
    );
  }

  Widget _chip(BuildContext context, String root, GitSyncState state) {
    final layout = context.appLayout;
    final theme = Theme.of(context);
    final branch = state.branch;

    return PopupMenuButton<String>(
      key: const ValueKey('branch_chip'),
      tooltip: [
        context.l10n.branchSync,
        workspaceTarget(context.l10n, root, branch),
      ].join('\n'),
      position: PopupMenuPosition.under,
      offset: Offset(0, layout.tabSpacing),
      enabled: !state.isBusy,
      onSelected: (value) => _onSelected(context, root, state, value),
      itemBuilder: (context) => [
        for (final b in branch.branches)
          PopupMenuItem<String>(
            height: layout.controlHeight,
            value: 'switch:$b',
            child: Row(
              children: [
                Icon(
                  b == branch.current ? Icons.check : null,
                  size: layout.smallIconSize,
                ),
                SizedBox(width: layout.tabSpacing),
                Flexible(child: Text(b, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
        PopupMenuDivider(height: layout.controlSpacing),
        PopupMenuItem<String>(
          height: layout.controlHeight,
          value: 'new',
          child: Text(context.l10n.newBranchMenu),
        ),
        PopupMenuDivider(height: layout.controlSpacing),
        PopupMenuItem<String>(
          height: layout.controlHeight,
          key: const ValueKey('branch_menu_pull'),
          value: 'pull',
          child: Text(context.l10n.pull),
        ),
        PopupMenuItem<String>(
          height: layout.controlHeight,
          key: const ValueKey('branch_menu_push'),
          value: 'push',
          child: Text(context.l10n.push),
        ),
        PopupMenuItem<String>(
          height: layout.controlHeight,
          value: 'stashes',
          child: Text(context.l10n.stashCount(branch.stashCount)),
        ),
        PopupMenuItem<String>(
          height: layout.controlHeight,
          value: 'prs',
          child: Text(context.l10n.pullRequestsMenu),
        ),
        PopupMenuItem<String>(
          height: layout.controlHeight,
          key: const ValueKey('branch_menu_fetch'),
          value: 'fetch',
          child: Text(context.l10n.fetch),
        ),
      ],
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: layout.tabSpacing,
          vertical: layout.inputPaddingVertical,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.call_split, size: layout.smallIconSize),
            SizedBox(width: layout.tabSpacing),
            Flexible(
              child: Text(
                branch.current!,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: layout.fontSizeSmall,
                  fontWeight: context.appTypography.titleWeight,
                ),
              ),
            ),
            if (branch.ahead > 0)
              Text(
                ' ↑${branch.ahead}',
                style: TextStyle(
                  fontSize: layout.fontSizeSmall,
                  color: theme.colorScheme.primary,
                ),
              ),
            if (branch.behind > 0)
              Text(
                ' ↓${branch.behind}',
                style: TextStyle(
                  fontSize: layout.fontSizeSmall,
                  color: theme.colorScheme.primary,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Rendered instead of [_chip] while a rebase is paused mid-conflict
  /// (`BranchStatus.rebaseInProgress`) — HEAD is detached then, so the normal
  /// chip's `current == null` guard would blank the whole branch UI and leave
  /// the user wedged until they reach for a terminal. Offers the two ways
  /// out: the conflict resolver (same open path as the conflictToken
  /// listener) and aborting the rebase.
  Widget _rebasePausedChip(
    BuildContext context,
    String root,
    GitSyncState state,
  ) {
    final layout = context.appLayout;
    final theme = Theme.of(context);

    return BlocListener<ConflictBloc, ConflictState>(
      listenWhen: (p, n) => p.status != n.status,
      listener: (context, conflictState) {
        // Only the abort dispatched from THIS chip's menu — a transition
        // driven by an open ConflictResolutionDialog is that dialog's to
        // handle (it pops, snackbars, and refreshes on its own).
        if (!_abortingViaChip || !_current(context, root)) return;
        if (conflictState.status == ConflictStatus.done) {
          _abortingViaChip = false;
          showAppSnackBar(context, context.l10n.aborted);
          // The abort restored the pre-pull tree (which already matches
          // Hive — nothing to reload); only the branch status must be
          // re-read so this chip flips back to the normal one.
          context.read<GitSyncBloc>().add(LoadBranchStatus(root));
        } else if (conflictState.status == ConflictStatus.error) {
          _abortingViaChip = false;
          _showError(
            context,
            conflictState.errorMessage ?? context.l10n.abortFailed,
          );
        }
      },
      child: PopupMenuButton<String>(
        key: const ValueKey('rebase_paused_chip'),
        tooltip: [
          context.l10n.pausedHint,
          workspaceTarget(
            context.l10n,
            root,
            state.branch,
            includeRebase: false,
          ),
        ].join('\n'),
        enabled: !state.isBusy,
        onSelected: (value) => _onRebaseAction(context, root, value),
        itemBuilder: (context) => [
          PopupMenuItem<String>(
            key: const ValueKey('rebase_menu_resolve'),
            value: 'resolve',
            child: Text(context.l10n.resolveConflicts),
          ),
          PopupMenuItem<String>(
            key: const ValueKey('rebase_menu_abort'),
            value: 'abort',
            child: Text(context.l10n.abortRebase),
          ),
        ],
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: layout.tabSpacing),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.warning_amber,
                size: layout.smallIconSize,
                color: theme.colorScheme.error,
              ),
              SizedBox(width: layout.tabSpacing),
              Text(
                context.l10n.paused,
                style: TextStyle(
                  fontSize: layout.fontSizeSmall,
                  fontWeight: context.appTypography.titleWeight,
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _onRebaseAction(BuildContext context, String root, String value) {
    if (!_current(context, root)) return;
    switch (value) {
      case 'resolve':
        // Same open path the conflictToken listener uses — the dialog
        // dispatches LoadConflicts itself and owns the resolve/abort flows
        // from there.
        unawaited(ConflictResolutionDialog.show(context, root: root));
      case 'abort':
        final conflictBloc = context.read<ConflictBloc>();
        unawaited(
          ConfirmDialog.show(
            context,
            title: context.l10n.abortRebase,
            message: context.l10n.abortQuestion,
            confirmLabel: context.l10n.abortRebase,
            onConfirm: () {
              if (!_current(context, root)) return;
              // ConflictBloc silently DROPS events while an op is in flight
              // (_dropWhileBusy). Arming _abortingViaChip for a dropped event
              // would leave it stuck true, and the next unrelated done/error
              // transition would fire a phantom "Rebase aborted." — so tell
              // the user to retry instead of dispatching into the void.
              if (conflictBloc.state.isBusy) {
                showAppSnackBar(context, context.l10n.gitRunning);
                return;
              }
              _abortingViaChip = true;
              conflictBloc.add(AbortRebase(root));
            },
          ),
        );
    }
  }

  void _onSelected(
    BuildContext context,
    String root,
    GitSyncState shown,
    String value,
  ) {
    if (!_current(context, root)) return;
    final bloc = context.read<GitSyncBloc>();
    if (_menuTarget(shown) != _menuTarget(bloc.state)) return;
    final branch = shown.branch;
    if (value.startsWith('switch:')) {
      bloc.add(SwitchBranch(root, value.substring('switch:'.length)));
      return;
    }
    switch (value) {
      case 'new':
        unawaited(
          NamePromptDialog.show(
            context,
            title: context.l10n.newBranch,
            hintText: 'feat/my-change',
            confirmLabel: context.l10n.create,
            onConfirm: (name) {
              if (_current(context, root)) bloc.add(CreateBranch(root, name));
            },
          ),
        );
      case 'pull':
        final identity = context.read<SettingsBloc>().state.settings;
        if (branch.hasRemote) {
          bloc.add(
            PullChanges(
              root,
              authorName: identity.gitUserName,
              authorEmail: identity.gitUserEmail,
            ),
          );
        } else {
          unawaited(
            _promptAddRemote(
              context,
              root,
              onUrl: (url) => bloc.add(
                PullChanges(
                  root,
                  authorName: identity.gitUserName,
                  authorEmail: identity.gitUserEmail,
                  addRemoteUrl: url,
                ),
              ),
            ),
          );
        }
      case 'push':
        if (branch.hasRemote) {
          bloc.add(PushChanges(root));
        } else {
          unawaited(
            _promptAddRemote(
              context,
              root,
              onUrl: (url) => bloc.add(PushChanges(root, addRemoteUrl: url)),
            ),
          );
        }
      case 'stashes':
        unawaited(StashListDialog.show(context, root: root));
      case 'prs':
        unawaited(PullRequestsDialog.show(context, root: root));
      case 'fetch':
        if (branch.hasRemote) {
          bloc.add(FetchRemote(root));
        } else {
          unawaited(
            _promptAddRemote(
              context,
              root,
              onUrl: (url) => bloc.add(FetchRemote(root, addRemoteUrl: url)),
            ),
          );
        }
    }
  }

  /// Prompts for a remote URL (used when the repo has none yet) and, on
  /// confirm, invokes [onUrl] with the trimmed value — the caller dispatches
  /// the actual pull/push/fetch event carrying `addRemoteUrl` so the bloc
  /// adds `origin` before performing the action.
  Future<void> _promptAddRemote(
    BuildContext context,
    String root, {
    required void Function(String url) onUrl,
  }) {
    return NamePromptDialog.show(
      context,
      title: context.l10n.addRemote,
      hintText: 'https://github.com/you/repo.git',
      confirmLabel: context.l10n.addRemote,
      onConfirm: (url) {
        if (url.trim().isEmpty || !_current(context, root)) return;
        onUrl(url.trim());
      },
    );
  }

  /// A switch was refused because the tree is dirty: offer the two ways out.
  void _promptDirty(BuildContext context, String root) {
    final bloc = context.read<GitSyncBloc>();
    final target = _menuTarget(bloc.state);
    bool current() =>
        _current(context, root) && _menuTarget(bloc.state) == target;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(context.l10n.uncommittedTitle),
          content: Text(context.l10n.commitFirst),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                if (!current()) return;
                unawaited(ReviewChangesDialog.show(context, root: root));
              },
              child: Text(context.l10n.reviewMenu),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                if (!current()) return;
                bloc.add(StashChanges(root, 'Getman WIP'));
              },
              child: Text(context.l10n.stashChanges),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(context.l10n.cancel),
            ),
          ],
        ),
      ),
    );
  }

  void _showError(BuildContext context, String message) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          key: const ValueKey('branch_error_dialog'),
          title: Text(context.l10n.gitError),
          content: SingleChildScrollView(child: Text(message)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(context.l10n.close),
            ),
          ],
        ),
      ),
    );
  }
}
