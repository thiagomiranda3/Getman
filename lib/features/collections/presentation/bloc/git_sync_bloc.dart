// GitSyncBloc: drives branch/stash/remote sync over BranchService,
// surfacing every failure in state (never only logged). Droppable while
// busy/loading (_dropWhileBusy) since a second op would race git against a
// working tree the first is mid-way through changing. _onPull bypasses the
// uniform _run helper because PullOutcome decides which token to bump:
// reloadToken on a clean pull, conflictToken (never reloadToken) when the
// rebase halted on a conflict. _onResolved is the one never-dropped event:
// while another op is in flight it bumps reloadToken WITHOUT emitting
// busy/ready, so the in-flight op's busy guard survives (see its comment).
import 'dart:developer';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/git/git_service.dart'
    show GitException, PullOutcome, StashChangedException;
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_state.dart';

/// Friendly, actionable replacement for the raw git stderr surfaced when a
/// pull/rebase hits a missing commit identity — the raw message tells the
/// user to run `git config --global …`, which contradicts Getman's
/// no-config-file approach (identity is stored in Getman only).
const _missingIdentityMessage =
    'Set your commit identity (your name and email) in Settings → '
    'Workspace, then try again.';

/// Drives branch + sync over [BranchService]. Errors are surfaced in state
/// (never only logged) — a silent failure here looks like a no-op to the user.
///
/// Every working-tree op on [BranchService] flushes the pending Hive → disk
/// mirror first and throws when that write failed (workspace not writable), so
/// those failures land in the error state through the same paths as git's own.
class GitSyncBloc extends Bloc<GitSyncEvent, GitSyncState> {
  new({required this._service}) : super(const GitSyncState()) {
    on<LoadBranchStatus>(_onLoad);
    on<SwitchBranch>(_onSwitch);
    on<CreateBranch>(_onCreate);
    on<PullChanges>(_onPull);
    on<PushChanges>(_onPush);
    on<StashChanges>(_onStash);
    on<PopStash>(_onPop);
    on<DropStash>(_onDrop);
    on<FetchRemote>(_onFetch);
    on<ConflictsResolved>(_onResolved);
  }

  final BranchService _service;

  /// True while another handler holds the bloc — the single definition of
  /// "in flight" shared by [_dropWhileBusy] and [_onResolved]'s bump-only
  /// path. `loading` counts too: a status load runs git subprocesses of its
  /// own.
  bool get _opInFlight =>
      state.status == GitSyncStatus.busy ||
      state.status == GitSyncStatus.loading;

  /// Drops an event while another op is in flight — the bloc is effectively
  /// droppable. A second op would run git against a working tree the first one
  /// is mid-way through changing, and whichever finished last would overwrite
  /// the other's terminal state. `loading` counts as in-flight too: a status
  /// load runs several git subprocesses, and a mutating op started under it
  /// would race them — and the load's late `ready` emission would clear the
  /// op's `busy` mid-run, re-enabling the UI. Every handler always emits a
  /// terminal (ready/error) state in a try/catch, so neither status can
  /// deadlock.
  bool _dropWhileBusy(String op) {
    if (!_opInFlight) return false;
    log('$op ignored: another operation is in flight', name: 'GitSyncBloc');
    return true;
  }

  Future<void> _onLoad(
    LoadBranchStatus event,
    Emitter<GitSyncState> emit,
  ) async {
    if (_dropWhileBusy('load')) return;
    emit(state.copyWith(status: GitSyncStatus.loading));
    await _refresh(event.root, emit);
  }

  /// Re-reads git state.
  Future<void> _refresh(
    String root,
    Emitter<GitSyncState> emit, {
    bool stashChanged = false,
  }) async {
    try {
      final branch = await _service.status(root);
      emit(
        state.copyWith(
          status: stashChanged
              ? GitSyncStatus.stashChanged
              : GitSyncStatus.ready,
          branch: branch,
        ),
      );
    } on Object catch (e) {
      _fail(e, emit, 'status');
    }
  }

  /// Adds [url] as the `origin` remote when non-null/non-blank — set from the
  /// add-remote prompt when a pull/push/fetch was invoked on a repo with no
  /// remote configured yet. Runs before the action it is paired with, inside
  /// the same try/catch, so a failure here surfaces as the normal error state
  /// instead of a distinct code path.
  Future<void> _maybeAddRemote(String root, String? url) async {
    final trimmed = url?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    await _service.addRemote(root, 'origin', trimmed);
  }

  void _fail(Object e, Emitter<GitSyncState> emit, String op) {
    log('$op failed: $e', name: 'GitSyncBloc');
    emit(
      state.copyWith(status: GitSyncStatus.error, errorMessage: e.toString()),
    );
  }

  /// Runs [action], then refreshes.
  ///
  /// When [changedDisk] is true, [GitSyncState.reloadToken] is bumped as soon
  /// as [action] returns — git has already rewritten the working tree at that
  /// point, so the reload must not hinge on the follow-up status() read (which
  /// can fail on e.g. `.git/index.lock` contention right after a checkout).
  Future<void> _run(
    String root,
    Emitter<GitSyncState> emit,
    String op,
    Future<void> Function() action, {
    bool changedDisk = false,
  }) async {
    emit(state.copyWith(status: GitSyncStatus.busy));
    try {
      await action();
    } on StashChangedException {
      // The final CLI check rejected the operation. Update the list in
      // place without signaling a change to working-tree files.
      await _refresh(root, emit, stashChanged: true);
      return;
    } on Object catch (e) {
      _fail(e, emit, op);
      return;
    }
    if (changedDisk) {
      emit(
        state.copyWith(
          status: GitSyncStatus.busy,
          reloadToken: state.reloadToken + 1,
        ),
      );
    }
    await _refresh(root, emit);
  }

  Future<void> _onSwitch(SwitchBranch event, Emitter<GitSyncState> emit) async {
    if (_dropWhileBusy('switch')) return;
    emit(state.copyWith(status: GitSyncStatus.busy));
    final bool dirty;
    try {
      dirty = await _service.isDirty(event.root);
    } on Object catch (e) {
      _fail(e, emit, 'switch');
      return;
    }
    if (dirty) {
      // Refuse rather than clobber. The widget offers commit or stash.
      emit(
        state.copyWith(
          status: GitSyncStatus.error,
          errorMessage: 'You have uncommitted changes',
        ),
      );
      return;
    }
    await _run(
      event.root,
      emit,
      'switch',
      () => _service.switchTo(event.root, event.branch),
      changedDisk: true,
    );
  }

  Future<void> _onCreate(CreateBranch event, Emitter<GitSyncState> emit) async {
    if (_dropWhileBusy('create')) return;
    await _run(
      event.root,
      emit,
      'create',
      () => _service.create(event.root, event.branch),
    );
  }

  /// Unlike the other mutating ops, `pull` doesn't go through the uniform
  /// [_run] helper: it needs the [PullOutcome] to decide *which* token to
  /// bump. A clean pull behaves like every other disk-changing op
  /// (`reloadToken`); a conflicted pull leaves the tree mid-rebase — it must
  /// NOT bump `reloadToken` (nothing to reload yet, the rebase is paused) and
  /// instead bumps `conflictToken` so the widget layer opens the resolver.
  /// Either way a terminal `ready` state is always emitted so the bloc is
  /// never left stuck on `busy`.
  Future<void> _onPull(PullChanges event, Emitter<GitSyncState> emit) async {
    if (_dropWhileBusy('pull')) return;
    emit(state.copyWith(status: GitSyncStatus.busy));
    final PullOutcome outcome;
    try {
      await _maybeAddRemote(event.root, event.addRemoteUrl);
      outcome = await _service.pull(
        event.root,
        authorName: event.authorName,
        authorEmail: event.authorEmail,
      );
    } on Object catch (e) {
      log('pull failed: $e', name: 'GitSyncBloc');
      if (e is GitException && GitException.isMissingIdentity(e.message)) {
        emit(
          state.copyWith(
            status: GitSyncStatus.error,
            errorMessage: _missingIdentityMessage,
          ),
        );
      } else {
        emit(state.copyWith(status: GitSyncStatus.error, errorMessage: '$e'));
      }
      return;
    }
    emit(
      state.copyWith(
        status: GitSyncStatus.busy,
        // cleanEditsStashed reloads too: the working tree IS the clean
        // pulled state (the conflicting local edits were parked in the
        // stash).
        reloadToken: outcome != PullOutcome.conflicted
            ? state.reloadToken + 1
            : null,
        conflictToken: outcome == PullOutcome.conflicted
            ? state.conflictToken + 1
            : null,
      ),
    );
    await _refresh(event.root, emit);
    if (outcome == PullOutcome.cleanEditsStashed) {
      emit(
        state.copyWith(
          status: GitSyncStatus.error,
          errorMessage:
              'Pulled, but your uncommitted local edits conflicted with the '
              'pulled changes. They were kept in the git stash — open '
              'STASHES in the branch menu to re-apply or drop them.',
        ),
      );
    }
  }

  Future<void> _onFetch(FetchRemote event, Emitter<GitSyncState> emit) async {
    if (_dropWhileBusy('fetch')) return;
    emit(state.copyWith(status: GitSyncStatus.busy));
    try {
      await _maybeAddRemote(event.root, event.addRemoteUrl);
      await _service.fetch(event.root);
    } on Object catch (e) {
      if (event.silent) {
        // Auto-fetch runs unattended every few minutes — being offline is
        // normal, not an error. Log only and fall through to the refresh so
        // the bloc still lands on a terminal `ready` state.
        log('fetch (silent) failed: $e', name: 'GitSyncBloc');
      } else {
        _fail(e, emit, 'fetch');
        return;
      }
    }
    await _refresh(event.root, emit);
  }

  /// The conflict resolver finished a rebase (RESOLVE & CONTINUE reached
  /// `RebaseStep.done`). Nothing here touches git directly — the resolved
  /// files are already on disk — this only needs to bump `reloadToken` so
  /// `BranchSyncListener` reloads the merged tree: via the same
  /// `changedDisk: true` [_run] pattern as every other disk-changing op when
  /// the bloc is idle, or as a bare token bump when another op is in flight.
  Future<void> _onResolved(
    ConflictsResolved event,
    Emitter<GitSyncState> emit,
  ) async {
    // Deliberately NOT guarded by _dropWhileBusy: this event is the only
    // signal that the just-merged tree must be reloaded into Hive. Dropping
    // it because e.g. the 5-minute auto-fetch happened to hold `busy` would
    // leave Hive on the pre-pull forest — and the next mirror would silently
    // revert the merge on disk. But "never drop" must not mean "run the full
    // pipeline": _run ends in a terminal `ready`, and emitting that while
    // another op's git subprocess is still in flight would clear its `busy`
    // mid-run — re-enabling the UI and defeating _dropWhileBusy, letting a
    // third op (e.g. a branch switch) race the first over `.git`. So while
    // an op is in flight, bump `reloadToken` only — the load-bearing signal:
    // BranchSyncListener listens on the token, never on the status — and
    // leave the in-flight op's status untouched. That op's own pipeline
    // still ends in a terminal state, and its follow-up status() read runs
    // after the merge landed on disk, so nothing else is lost.
    if (_opInFlight) {
      log(
        'resolved during an in-flight op: reloadToken bumped, status left '
        'to the in-flight op',
        name: 'GitSyncBloc',
      );
      emit(state.copyWith(reloadToken: state.reloadToken + 1));
      return;
    }
    await _run(event.root, emit, 'resolved', () async {}, changedDisk: true);
  }

  Future<void> _onPush(PushChanges event, Emitter<GitSyncState> emit) async {
    if (_dropWhileBusy('push')) return;
    await _run(event.root, emit, 'push', () async {
      await _maybeAddRemote(event.root, event.addRemoteUrl);
      await _service.push(event.root);
    });
  }

  Future<void> _onStash(StashChanges event, Emitter<GitSyncState> emit) async {
    if (_dropWhileBusy('stash')) return;
    await _run(
      event.root,
      emit,
      'stash',
      () => _service.stash(event.root, event.message),
      changedDisk: true,
    );
  }

  bool _acceptStash(StashInfo stash, Emitter<GitSyncState> emit) {
    if (state.branch.hasStash(stash)) return true;
    emit(state.copyWith(status: GitSyncStatus.stashChanged));
    return false;
  }

  Future<void> _onPop(PopStash event, Emitter<GitSyncState> emit) async {
    if (_dropWhileBusy('pop stash') || !_acceptStash(event.stash, emit)) {
      return;
    }
    await _run(
      event.root,
      emit,
      'pop stash',
      () => _service.popStash(event.root, event.stash),
      changedDisk: true,
    );
  }

  Future<void> _onDrop(DropStash event, Emitter<GitSyncState> emit) async {
    if (_dropWhileBusy('drop stash') || !_acceptStash(event.stash, emit)) {
      return;
    }
    await _run(
      event.root,
      emit,
      'drop stash',
      () => _service.dropStash(event.root, event.stash),
    );
  }
}
