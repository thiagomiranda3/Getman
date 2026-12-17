// Collections-header chip: current branch + ahead/behind counts, with a menu
// for switch/new-branch/pull/push/stashes/PRs/fetch. Auto-fetches remotes
// every kAutoFetchInterval and refreshes on WorkspaceSyncService.mirrored.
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

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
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
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/l10n/l10n.dart';

/// How often the chip auto-fetches remote-tracking refs in the background, so
/// ahead/behind counts stay fresh without the user remembering to pull.
/// `@visibleForTesting` so a test can assert the interval without waiting for
/// it to elapse for real.
@visibleForTesting
const Duration kAutoFetchInterval = Duration(minutes: 5);

/// Collections-header chip: current branch + ahead/behind, opening the branch
/// and sync menu. Hidden on web, without a workspace, or when the workspace is
/// not a git repo (the Review dialog owns `git init`).
///
/// Stateful only to load the initial branch status: dispatch
/// [LoadBranchStatus] in a post-frame callback and refresh it whenever the
/// Hive → disk mirror lands (mirroring `ReviewChangesButton`).
class BranchChip extends StatefulWidget {
  const BranchChip({super.key});

  @override
  State<BranchChip> createState() => _BranchChipState();
}

class _BranchChipState extends State<BranchChip> {
  StreamSubscription<String>? _mirrorSub;
  Timer? _fetchTimer;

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
    // Git state must be re-read after the debounced Hive → disk write lands,
    // otherwise the ahead/behind counts lag the working tree.
    _mirrorSub = context.read<WorkspaceSyncService>().mirrored.listen(_refresh);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final root = context.read<SettingsBloc>().state.settings.workspacePath;
      if (root != null && root.isNotEmpty) {
        _refresh(root);
        _fetchSilently(root);
      }
    });
    // Keeps ahead/behind counts fresh without the user remembering to pull.
    // Silent: a routine offline tick must never surface a GIT ERROR dialog.
    _fetchTimer = Timer.periodic(kAutoFetchInterval, (_) {
      if (!mounted) return;
      final root = context.read<SettingsBloc>().state.settings.workspacePath;
      if (root != null && root.isNotEmpty) _fetchSilently(root);
    });
  }

  @override
  void dispose() {
    unawaited(_mirrorSub?.cancel());
    _fetchTimer?.cancel();
    super.dispose();
  }

  void _refresh(String root) {
    if (!mounted) return;
    context.read<GitSyncBloc>().add(LoadBranchStatus(root));
  }

  void _fetchSilently(String root) {
    if (!mounted) return;
    context.read<GitSyncBloc>().add(FetchRemote(root, silent: true));
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();

    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (p, n) => p.settings.workspacePath != n.settings.workspacePath,
      builder: (context, settingsState) {
        final root = settingsState.settings.workspacePath;
        if (root == null || root.isEmpty) return const SizedBox.shrink();

        return BlocConsumer<GitSyncBloc, GitSyncState>(
          listenWhen: (p, n) =>
              (p.errorMessage != n.errorMessage && n.errorMessage != null) ||
              p.conflictToken != n.conflictToken,
          listener: (context, state) {
            // A pull halted on conflicts — open the resolver. Checked first
            // and separately from the error path below: a conflicted pull is
            // NOT an error state (see GitSyncBloc._onPull), so this is the
            // only signal for it. `_lastConflictToken` is always seeded by
            // the builder below before the first stream event can arrive, so
            // it is never null here.
            if (state.conflictToken != _lastConflictToken) {
              _lastConflictToken = state.conflictToken;
              unawaited(ConflictResolutionDialog.show(context, root: root));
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
            final branch = state.branch;
            if (!branch.isRepo) return const SizedBox.shrink();
            // A paused rebase detaches HEAD (current == null) — hiding the
            // chip here would make the resolver AND the branch menu
            // unreachable (the conflictToken bump is edge-delivered and may
            // already be consumed after a remount or app restart). The
            // durable flag keeps a way back on screen.
            if (branch.rebaseInProgress) {
              return _rebasePausedChip(context, root, state);
            }
            if (branch.current == null) return const SizedBox.shrink();
            return _chip(context, root, state);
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
      tooltip: context.l10n.branchSync,
      position: PopupMenuPosition.under,
      offset: Offset(0, layout.tabSpacing),
      enabled: !state.isBusy,
      onSelected: (value) => _onSelected(context, root, branch, value),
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
        if (!_abortingViaChip) return;
        if (conflictState.status == ConflictStatus.done) {
          _abortingViaChip = false;
          showAppSnackBar(context, context.l10n.aborted);
          // The abort restored the pre-pull tree (which already matches
          // Hive — nothing to reload); only the branch status must be
          // re-read so this chip flips back to the normal one.
          _refresh(root);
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
        tooltip: context.l10n.pausedHint,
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
              // ConflictBloc silently DROPS events while an op is in flight
              // (_dropWhileBusy). Arming _abortingViaChip for a dropped event
              // would leave it stuck true, and the next unrelated done/error
              // transition would fire a phantom "Rebase aborted." — so tell
              // the user to retry instead of dispatching into the void.
              if (conflictBloc.state.isBusy) {
                showAppSnackBar(
                  context,
                  context.l10n.gitRunning,
                );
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
    BranchStatus branch,
    String value,
  ) {
    final bloc = context.read<GitSyncBloc>();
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
            onConfirm: (name) => bloc.add(CreateBranch(root, name)),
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
        if (url.trim().isEmpty) return;
        onUrl(url.trim());
      },
    );
  }

  /// A switch was refused because the tree is dirty: offer the two ways out.
  void _promptDirty(BuildContext context, String root) {
    final bloc = context.read<GitSyncBloc>();
    unawaited(
      showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(context.l10n.uncommittedTitle),
          content: Text(
            context.l10n.commitFirst,
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                unawaited(ReviewChangesDialog.show(context, root: root));
              },
              child: Text(context.l10n.reviewMenu),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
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
