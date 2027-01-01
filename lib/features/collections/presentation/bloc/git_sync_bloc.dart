// GitSyncBloc owns the current workspace's branch snapshot and polling
// cadence. The chip can unmount between ticks. A workspace change invalidates
// every continuation, including earlier connections to the same path.
//
// Git operations stay exclusive per root. A quiet read/fetch accepts one
// explicit action behind it. ConflictsResolved must deliver the reload edge
// immediately even when git is busy, without unlocking another mutation.
import 'dart:async';
import 'dart:developer';

import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/git/git_service.dart'
    show GitException, PullOutcome, StashChangedException;
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_state.dart';

/// The interval starts after the previous attempt finishes. One expired tick
/// can wait for the next foreground session, regardless of time away.
const kAutoFetchInterval = Duration(minutes: 5);

const _missingIdentityMessage =
    'Set your commit identity (your name and email) in Settings → '
    'Workspace, then try again.';

class _PollDue extends GitSyncEvent {
  const new(this.connection);
  final int connection;

  @override
  List<Object?> get props => [connection];
}

/// Operations on [BranchService] keep their normal mirror flush and suspension
/// guards. Only an explicit operation can surface a dialog-worthy error.
class GitSyncBloc extends Bloc<GitSyncEvent, GitSyncState> {
  new({required this._service}) : super(const GitSyncState()) {
    on<GitWorkspaceChanged>(_onWorkspace);
    on<BranchPollingChanged>(_onPolling);
    on<_PollDue>(_onTick);
    on<GitOperation>(_onOperation);
  }

  final BranchService _service;

  // The CLI cannot be cancelled. A quick reconnect to the same root must
  // wait for its previous process, even though its result is now obsolete.
  final _inFlight = <String, Completer<void>>{};
  Timer? _cooldown;
  final _watchers = <Object>{};
  bool get _visible => _watchers.isNotEmpty;
  bool _statusPending = false;
  bool _resumePending = false;
  bool _running = false;
  GitOperation? _nextAction;
  BranchStatus? _queuedTarget;
  bool _targetUnverified = false;

  @override
  Future<void> close() {
    _cooldown?.cancel();
    return super.close();
  }

  void _onWorkspace(GitWorkspaceChanged event, Emitter<GitSyncState> emit) {
    final root = event.root?.isEmpty == true ? null : event.root;
    if (state.root == root && state.connection != 0) return;
    _cooldown?.cancel();
    _cooldown = null;
    _watchers.clear();
    _statusPending = true;
    _resumePending = false;
    _running = false;
    _nextAction = null;
    _queuedTarget = null;
    _targetUnverified = false;
    emit(
      GitSyncState(
        root: root,
        connection: state.connection + 1,
        // Counters never reset: resetting is itself an edge to a listener.
        reloadToken: state.reloadToken,
        conflictToken: state.conflictToken,
      ),
    );
  }

  Future<void> _onPolling(
    BranchPollingChanged event,
    Emitter<GitSyncState> emit,
  ) async {
    if (event.root != state.root) return;
    if (!event.enabled) {
      // The user can switch branches or start a rebase in another app.
      // A manual operation finishing while hidden may read status, but
      // it cannot tell us which branch will be current on return.
      if (_watchers.remove(event.owner) && !_visible) _resumePending = true;
      return;
    }
    if (!_watchers.add(event.owner)) return;
    if (_resumePending) {
      _resumePending = false;
      _statusPending = true;
    }
    await _drain(event.root, emit);
  }

  Future<void> _onTick(_PollDue event, Emitter<GitSyncState> emit) async {
    final root = state.root;
    if (root == null ||
        state.connection != event.connection ||
        (_cooldown?.isActive ?? false)) {
      return;
    }
    _cooldown = null;
    // Eligibility for remote work must come from a local read this cycle.
    _statusPending = true;
    if (_visible) await _drain(root, emit);
  }

  void _scheduleNext() {
    final connection = state.connection;
    _cooldown?.cancel();
    _cooldown = Timer(kAutoFetchInterval, () {
      if (!isClosed) add(_PollDue(connection));
    });
  }

  bool get _canFetch =>
      state.branch.isRepo &&
      state.branch.hasRemote &&
      !state.branch.rebaseInProgress;

  GitOperation? _next(String root) {
    final action = _nextAction;
    _nextAction = null;
    if (action != null) return action;
    if (!_visible) return null;
    if (_statusPending || (_cooldown == null && !_canFetch)) {
      return LoadBranchStatus(root, silent: true);
    }
    if (_cooldown == null) return FetchRemote(root, silent: true);
    return null;
  }

  Future<void> _onOperation(
    GitOperation event,
    Emitter<GitSyncState> emit,
  ) async {
    // Before the coordinator is mounted the first direct operation may
    // supply the root. A disconnected workspace must stay disconnected.
    if (state.root != event.root &&
        (state.root != null || state.connection != 0)) {
      return;
    }
    if (event is LoadBranchStatus && event.silent) {
      // Coalesce mirror notifications while hidden or while reading git.
      _statusPending = true;
    } else if (_running) {
      if (event is ConflictsResolved) {
        // Never swallow the signal that the merged tree is on disk. Keep
        // the busy guard until the operation's own subprocess finishes.
        emit(state.copyWith(reloadToken: state.reloadToken + 1));
        _statusPending = true;
      } else if (event is LoadBranchStatus) {
        _statusPending = true;
      } else if (_nextAction == null && !state.isBusy && !_silent(event)) {
        // The quiet work may still be waiting for a process from an
        // earlier connection to this same root.
        _queueForVerification(event, emit);
      }
      return;
    } else if (_targetUnverified &&
        event is! LoadBranchStatus &&
        event is! ConflictsResolved &&
        (event is! FetchRemote || event.addRemoteUrl != null)) {
      // Keep the last chip available after a failed read, but retry the
      // check before another mutation. Explicit FETCH without a new remote
      // remains available to diagnose a failed automatic refresh.
      _queueForVerification(event, emit);
    } else {
      _nextAction = event;
    }
    await _drain(event.root, emit);
  }

  void _queueForVerification(GitOperation event, Emitter<GitSyncState> emit) {
    _nextAction = event;
    _queuedTarget = state.branch;
    emit(state.copyWith(status: GitSyncStatus.busy, background: false));
  }

  bool _silent(GitOperation event) => switch (event) {
    LoadBranchStatus(:final silent) || FetchRemote(:final silent) => silent,
    _ => false,
  };

  Future<void> _drain(String root, Emitter<GitSyncState> emit) async {
    if (_running || (!_visible && _nextAction == null)) return;
    _running = true;
    final connection = state.connection;
    bool current() =>
        !isClosed && !emit.isDone && state.connection == connection;

    final previous = _inFlight[root];
    final done = Completer<void>();
    _inFlight[root] = done;
    try {
      if (previous != null) await previous.future;
      while (current()) {
        // A silent fetch or an earlier process can finish without a local
        // status result. Verify before handing a queued action to Git.
        if (_queuedTarget != null) {
          await _refresh(root, emit, current, quiet: true);
          continue;
        }
        final action = _next(root);
        if (action == null) return;
        await _execute(action, emit, current);
      }
    } finally {
      if (current()) _running = false;
      if (identical(_inFlight[root], done)) _inFlight.remove(root);
      done.complete();
    }
  }

  bool _validStash(GitOperation action, StashInfo stash) {
    final branch = state.branch;
    if (!branch.hasStash(stash)) return false;
    if (action is! PopStash) return true;
    return action.expectedBranch == branch.current && !branch.rebaseInProgress;
  }

  Future<void> _execute(
    GitOperation event,
    Emitter<GitSyncState> emit,
    bool Function() current,
  ) async {
    final root = event.root;
    final quiet = _silent(event);
    emit(
      state.copyWith(
        root: root,
        status: event is LoadBranchStatus
            ? GitSyncStatus.loading
            : GitSyncStatus.busy,
        background: quiet,
      ),
    );

    PullOutcome? pull;
    try {
      final url = switch (event) {
        PullChanges(:final addRemoteUrl) ||
        PushChanges(:final addRemoteUrl) ||
        FetchRemote(:final addRemoteUrl) => addRemoteUrl?.trim(),
        _ => null,
      };
      if (url != null && url.isNotEmpty) {
        await _service.addRemote(root, 'origin', url);
        if (!current()) return;
      }
      switch (event) {
        case SwitchBranch(:final branch):
          final dirty = await _service.isDirty(root);
          if (!current()) return;
          if (dirty) {
            _fail('You have uncommitted changes', emit);
            return;
          }
          await _service.switchTo(root, branch);
        case CreateBranch(:final branch):
          await _service.create(root, branch);
        case PullChanges():
          pull = await _service.pull(
            root,
            authorName: event.authorName,
            authorEmail: event.authorEmail,
          );
        case PushChanges():
          await _service.push(root);
        case StashChanges(:final message):
          await _service.stash(root, message);
        case PopStash(:final stash) || DropStash(:final stash):
          if (!_validStash(event, stash)) {
            emit(state.copyWith(status: GitSyncStatus.stashChanged));
            return;
          }
          if (event is PopStash) {
            await _service.popStash(
              root,
              stash,
              expectedBranch: event.expectedBranch,
            );
          } else {
            await _service.dropStash(root, stash);
          }
        case FetchRemote(silent: true):
          await _service.fetchInBackground(root);
        case FetchRemote():
          await _service.fetch(root);
        case LoadBranchStatus() || ConflictsResolved():
          break;
      }
    } on StashChangedException {
      if (!current()) return;
      // No stash was applied. Refresh the rows, never the collection tree.
      await _refresh(root, emit, current, quiet: false, stashChanged: true);
      return;
    } on Object catch (e) {
      if (!current()) return;
      if (!quiet) {
        // An explicit FETCH already made the attempt. Do not immediately
        // repeat it if the timer expired while waiting for the remote.
        if (event is FetchRemote) _scheduleNext();
        final missingIdentity =
            event is PullChanges &&
            e is GitException &&
            GitException.isMissingIdentity(e.message);
        _fail(missingIdentity ? _missingIdentityMessage : e.toString(), emit);
        return;
      }
      // Offline is routine. Still read the local branch if the view is active.
      log('Automatic fetch failed', name: 'GitSyncBloc');
    }
    if (!current()) return;

    // Signal disk changes before reading status: a failing status() must
    // never prevent a reload. A paused rebase has no clean tree to import.
    if (pull == PullOutcome.conflicted) {
      emit(state.copyWith(conflictToken: state.conflictToken + 1));
    } else if (pull != null ||
        event is SwitchBranch ||
        event is StashChanges ||
        event is PopStash ||
        event is ConflictsResolved) {
      emit(state.copyWith(reloadToken: state.reloadToken + 1));
    }

    if (event is FetchRemote) {
      _scheduleNext();
      if (quiet && _nextAction != null) return;
      if (quiet && !_visible && state.connection != 0) {
        _statusPending = true;
        emit(state.copyWith(status: GitSyncStatus.ready, background: false));
        return;
      }
    }
    await _refresh(root, emit, current, quiet: quiet);
    if (current() && pull == PullOutcome.cleanEditsStashed) {
      _fail(
        'Pulled, but your uncommitted local edits conflicted with the '
        'pulled changes. They were kept in the git stash — open '
        'STASHES in the branch menu to re-apply or drop them.',
        emit,
      );
    }
  }

  Future<void> _refresh(
    String root,
    Emitter<GitSyncState> emit,
    bool Function() current, {
    required bool quiet,
    bool stashChanged = false,
  }) async {
    // A read begun now also covers any mirror that completed during the
    // command. A later mirror sets the flag again for one more read.
    _statusPending = false;
    final verifying = _queuedTarget != null;
    try {
      final branch = await _service.status(root);
      if (!current()) return;
      _targetUnverified = false;
      final target = _queuedTarget;
      if (target != null) {
        // A read that started before the click can disprove the target,
        // but only a fresh read can approve it.
        if (!_sameTarget(_nextAction!, target, branch)) {
          _cancelQueued(emit, branch);
        } else if (verifying && !_statusPending) {
          _queuedTarget = null;
        }
        return;
      }
      emit(
        state.copyWith(
          status: stashChanged
              ? GitSyncStatus.stashChanged
              : GitSyncStatus.ready,
          branch: branch,
          background: false,
        ),
      );
      if (_cooldown == null && !_canFetch) _scheduleNext();
    } on Object catch (e) {
      if (!current()) return;
      _targetUnverified = state.branch.isRepo;
      if (_queuedTarget != null) {
        _cancelQueued(emit, state.branch);
      } else if (quiet) {
        if (_cooldown == null) _scheduleNext();
        if (_nextAction == null) {
          emit(state.copyWith(status: GitSyncStatus.ready, background: false));
        }
        log('Automatic branch status failed', name: 'GitSyncBloc');
      } else {
        _fail(e.toString(), emit);
      }
    }
  }

  // Counts and unselected branches can change after a fetch. Compare only
  // the target of the chosen action. The initial status may still be loading
  // when another UI (e.g. Review) queues its first action on this workspace.
  bool _sameTarget(
    GitOperation action,
    BranchStatus shown,
    BranchStatus current,
  ) {
    if (!current.isRepo || current.rebaseInProgress) return false;
    if (shown.isRepo && shown.current != current.current) return false;
    return switch (action) {
      PullChanges() || PushChanges() || FetchRemote() =>
        !shown.isRepo ||
            (shown.hasRemote == current.hasRemote &&
                const ListEquality<String>().equals(
                  shown.remoteNames,
                  current.remoteNames,
                )),
      PopStash() || DropStash() => const ListEquality<StashInfo>().equals(
        shown.stashes,
        current.stashes,
      ),
      SwitchBranch(:final branch) => current.branches.contains(branch),
      _ => true,
    };
  }

  void _cancelQueued(Emitter<GitSyncState> emit, BranchStatus branch) {
    final stash = _nextAction is PopStash || _nextAction is DropStash;
    _queuedTarget = null;
    _nextAction = null;
    if (_cooldown == null) _scheduleNext();
    emit(
      state.copyWith(
        branch: branch,
        status: stash
            ? GitSyncStatus.stashChanged
            : GitSyncStatus.targetChanged,
        background: false,
      ),
    );
  }

  void _fail(String message, Emitter<GitSyncState> emit) {
    emit(
      state.copyWith(
        status: GitSyncStatus.error,
        errorMessage: message,
        background: false,
      ),
    );
  }
}
