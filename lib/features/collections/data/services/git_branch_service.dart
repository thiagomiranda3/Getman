// GitBranchService: composes GitService + WorkspaceSyncService into the
// switchTo/create/push/pull/stash/addRemote/fetch operations behind
// BranchService. Pure of dart:io — all git access goes through GitService.
//
// Gotchas: any op that reads/mutates the working tree first flushes the
// pending Hive -> disk mirror (_flushOrThrow) so git never runs over a stale
// tree; ops that also rewrite the tree (switchTo/pull/stash/popStash) also
// suspend mirroring for their duration (_runOnTree) so a concurrent edit
// isn't mirrored onto the wrong branch afterward. create/push/addRemote/
// dropStash/fetch deliberately skip the flush and/or suspension because they
// never rewrite the working tree — see the per-method comments before
// changing this.
import 'package:getman/core/git/git_service.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/domain/logic/workspace_paths.dart';

/// Composes [GitService] + [WorkspaceSyncService] into the branch/sync
/// operations. Pure of `dart:io` — all git access goes through [GitService].
class GitBranchService implements BranchService {
  new(this._git, this._sync);
  final GitService _git;
  final WorkspaceSyncService _sync;

  /// Runs the pending Hive → disk mirror to completion, and throws when it
  /// could not be written (revoked sandbox grant, unmounted drive, ...).
  ///
  /// Every op that reads or mutates the working tree goes through this first:
  /// running git over a tree that is missing the user's last edits would both
  /// mis-report the state and, on a checkout, silently lose those edits.
  Future<void> _flushOrThrow() async {
    if (!await _sync.flushPending()) {
      throw GitException(
        'Could not write the workspace to disk — aborting so git does not '
        'run over a stale tree. Check the workspace folder is writable.',
      );
    }
  }

  @override
  Future<BranchStatus> preview(String root) async {
    // The folder has yet to be approved. Only local metadata is needed.
    // Neither a failed inspection nor its raw diagnostic can be a preview.
    try {
      return await _readStatus(root, includeDetails: false);
    } on Object {
      throw GitException('Could not inspect the Git workspace.');
    }
  }

  @override
  Future<BranchStatus> status(String root) =>
      _readStatus(root, includeDetails: true);

  Future<BranchStatus> _readStatus(
    String root, {
    required bool includeDetails,
  }) async {
    if (!await _git.isAvailable()) return BranchStatus.none;
    if (!await _git.isRepo(root)) return BranchStatus.none;
    final current = await _git.currentBranch(root);
    final remotes = List<String>.unmodifiable(await _git.remoteNames(root));
    final ab = includeDetails ? await _git.aheadBehind(root) : AheadBehind.none;
    final stashes = includeDetails
        ? await _git.stashList(root)
        : const <StashEntry>[];
    return BranchStatus(
      isRepo: true,
      current: current,
      branches: includeDetails ? await _git.branches(root) : const [],
      ahead: ab.ahead,
      behind: ab.behind,
      hasRemote: remotes.isNotEmpty,
      remoteNames: remotes,
      stashes: [
        for (final s in stashes)
          StashInfo(index: s.index, oid: s.oid, message: s.message),
      ],
      // Durable rebase-paused signal: a halted pull leaves HEAD detached
      // (currentBranch == null), and the edge-delivered conflictToken bump is
      // lost if the branch chip was unmounted (or the app restarts). Every
      // status load re-reads this flag so the chip can always offer the
      // conflict resolver / abort while the rebase is paused.
      rebaseInProgress: await _git.isRebaseInProgress(root),
    );
  }

  @override
  Future<bool> isDirty(String root) async {
    await _flushOrThrow();
    // Count only workspace files (the set Review can actually commit).
    // Anything else — .DS_Store from a Finder visit, a hand-added README —
    // must not refuse branch switches with "You have uncommitted changes"
    // that REVIEW CHANGES then reports as empty (an uncommittable dead end).
    // Untracked unrelated files never block `git switch` anyway, and a
    // modified tracked one still surfaces via git's own checkout refusal.
    final status = await _git.status(root);
    return status.any((s) => isWorkspacePath(s.path));
  }

  /// Flushes the pending mirror, then runs [action] with mirroring **gated
  /// off**. Order matters: the flush lands the write armed *before* the op (or
  /// aborts). Concurrent edits stay local and pause automatic reloads so
  /// neither the edited tree nor the checked-out files are overwritten.
  Future<T> _runOnTree<T>(String root, Future<T> Function() action) async {
    await _flushOrThrow();
    return await _sync.withGitTreeChange(root, action);
  }

  @override
  Future<void> switchTo(String root, String branch) =>
      _runOnTree(root, () => _git.switchBranch(root, branch));

  // No suspension here: `git switch -c` creates the branch at HEAD, it never
  // rewrites the working tree — an edit made mid-create belongs on disk (on
  // the branch just created) and must still be mirrored. Suspending would
  // *drop* it: suspension discards the pending forest, and no reload follows a
  // create (nothing on disk changed), so the edit would live on in Hive while
  // disk silently diverged — until the next switch reloaded over it.
  @override
  Future<void> create(String root, String branch) async {
    await _flushOrThrow();
    await _git.createBranch(root, branch);
  }

  // No flush/suspension here, deliberately: adding a remote only writes to
  // `.git/config` — it never touches the working tree — so it cannot race a
  // pending mirror write (same rationale as `dropStash`/`fetch`).
  @override
  Future<void> addRemote(String root, String name, String url) =>
      _git.addRemote(root, name, url);

  @override
  Future<PullOutcome> pull(
    String root, {
    String? authorName,
    String? authorEmail,
  }) => _runOnTree(
    root,
    () => _git.pull(root, authorName: authorName, authorEmail: authorEmail),
  );

  // No suspension here: `git push` reads the working tree, it never rewrites
  // it — an edit made mid-push belongs on disk and must still be mirrored.
  @override
  Future<void> push(String root) async {
    await _flushOrThrow();
    await _git.push(root, setUpstream: !await _git.hasUpstream(root));
  }

  @override
  Future<void> stash(String root, String message) =>
      _runOnTree(root, () => _git.stashPush(root, message));

  @override
  Future<void> popStash(
    String root,
    StashInfo stash, {
    required String? expectedBranch,
  }) => _runOnTree(root, () async {
    // An external checkout can leave the same stash at the same index,
    // including while the mirror is flushing. Only POP writes to this branch.
    if (await _git.isRebaseInProgress(root) ||
        await _git.currentBranch(root) != expectedBranch) {
      throw StashChangedException();
    }
    await _git.stashPop(root, stash.index, expectedOid: stash.oid);
  });

  // No flush here, deliberately: `git stash drop` only mutates the stash ref —
  // it never touches the working tree — so a pending mirror write cannot race
  // it. This omission is intentional; do not "fix" it by adding a flush.
  @override
  Future<void> dropStash(String root, StashInfo stash) =>
      _git.stashDrop(root, stash.index, expectedOid: stash.oid);

  // No flush/suspension here, deliberately: `git fetch` only updates
  // remote-tracking refs — it never touches the working tree — so it cannot
  // race a pending mirror write.
  @override
  Future<void> fetch(String root) => _git.fetch(root);

  @override
  Future<void> fetchInBackground(String root) => _git.fetchInBackground(root);
}
