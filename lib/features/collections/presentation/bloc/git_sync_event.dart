// GitSyncBloc events: workspace, visibility, manual branch and stash actions,
// local reads, fetch, and the resolver's reload signal.
import 'package:equatable/equatable.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';

abstract class GitSyncEvent extends Equatable {
  const new();
  @override
  List<Object?> get props => [];
}

/// The selected workspace changed, even when the sidebar is not mounted.
/// A null or empty path disconnects the previous session.
class GitWorkspaceChanged extends GitSyncEvent {
  const new(this.root);
  final String? root;

  @override
  List<Object?> get props => [root];
}

/// Automatic work belongs to the visible, focused workspace. Explicit
/// actions and reload signals do not depend on the chip being on screen.
class BranchPollingChanged extends GitSyncEvent {
  const new(this.root, {required this.owner, required this.enabled});
  final String root;

  /// Opaque subscription identity. During a sidebar-to-drawer transition
  /// the old chip can dispose after its replacement starts polling.
  final Object owner;
  final bool enabled;

  @override
  List<Object?> get props => [root, owner, enabled];
}

sealed class GitOperation extends GitSyncEvent {
  const new(this.root);
  final String root;
}

class LoadBranchStatus extends GitOperation {
  const new(super.root, {this.silent = false});
  final bool silent;
  @override
  List<Object?> get props => [root, silent];
}

class SwitchBranch extends GitOperation {
  const new(super.root, this.branch);
  final String branch;
  @override
  List<Object?> get props => [root, branch];
}

class CreateBranch extends GitOperation {
  const new(super.root, this.branch);
  final String branch;
  @override
  List<Object?> get props => [root, branch];
}

class PullChanges extends GitOperation {
  const new(super.root, {this.authorName, this.authorEmail, this.addRemoteUrl});

  /// Getman-owned commit identity from Settings (see
  /// `GitService.commit`) — threaded through so a rebase that needs to
  /// create a commit still succeeds without a configured OS git identity.
  final String? authorName;
  final String? authorEmail;

  /// When non-null (and non-blank), the bloc adds this URL as the `origin`
  /// remote before pulling — set from the add-remote prompt when the repo
  /// had no remote configured yet.
  final String? addRemoteUrl;
  @override
  List<Object?> get props => [root, authorName, authorEmail, addRemoteUrl];
}

class PushChanges extends GitOperation {
  const new(super.root, {this.addRemoteUrl});

  /// When non-null (and non-blank), the bloc adds this URL as the `origin`
  /// remote before pushing — set from the add-remote prompt when the repo
  /// had no remote configured yet.
  final String? addRemoteUrl;
  @override
  List<Object?> get props => [root, addRemoteUrl];
}

class StashChanges extends GitOperation {
  const new(super.root, this.message);
  final String message;
  @override
  List<Object?> get props => [root, message];
}

class PopStash extends GitOperation {
  const new(super.root, this.stash, {required this.expectedBranch});
  final StashInfo stash;
  final String? expectedBranch;
  @override
  List<Object?> get props => [root, stash, expectedBranch];
}

class DropStash extends GitOperation {
  const new(super.root, this.stash);
  final StashInfo stash;
  @override
  List<Object?> get props => [root, stash];
}

/// `git fetch` — updates remote-tracking refs without touching the working
/// tree. [silent] marks a background auto-fetch tick: a failure (e.g. offline)
/// is logged and swallowed rather than surfaced as an error status, so the
/// branch chip never nags the user for a routine connectivity hiccup. A
/// manual FETCH menu selection leaves it `false` so a real failure (e.g. auth)
/// still shows the GIT ERROR dialog.
class FetchRemote extends GitOperation {
  const new(super.root, {this.silent = false, this.addRemoteUrl});
  final bool silent;

  /// When non-null (and non-blank), the bloc adds this URL as the `origin`
  /// remote before fetching — set from the add-remote prompt when the repo
  /// had no remote configured yet.
  final String? addRemoteUrl;
  @override
  List<Object?> get props => [root, silent, addRemoteUrl];
}

/// Dispatched by the conflict resolver after it finishes a rebase
/// (RESOLVE & CONTINUE reaches `RebaseStep.done`). Bumps `reloadToken` so
/// `BranchSyncListener` reloads the merged tree from disk — without this the
/// resolved files sit on disk while the app's Hive tree stays pre-pull, and
/// the next edit's debounced mirror silently reverts the merge.
class ConflictsResolved extends GitOperation {
  const new(super.root);
  @override
  List<Object?> get props => [root];
}
