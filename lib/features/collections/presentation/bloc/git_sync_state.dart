// GitSyncBloc state: status, the current BranchStatus snapshot, and two
// widget-layer signal tokens (blocs never talk to each other directly) —
// reloadToken (files changed on disk; BranchSyncListener reloads the tree)
// and conflictToken (a pull halted on conflicts; BranchChip opens the
// resolver dialog).
import 'package:equatable/equatable.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';

enum GitSyncStatus {
  initial,
  loading,
  ready,
  busy,
  error,
  targetChanged,
  stashChanged,
}

class GitSyncState extends Equatable {
  const new({
    this.root,
    this.connection = 0,
    this.background = false,
    this.status = GitSyncStatus.initial,
    this.branch = BranchStatus.none,
    this.errorMessage,
    this.reloadToken = 0,
    this.conflictToken = 0,
  });

  /// The source of this snapshot and of any reload or conflict signal.
  /// The same path after a disconnect is a different connection.
  final String? root;
  final int connection;

  /// A quiet refresh can accept one user action behind it.
  final bool background;
  final GitSyncStatus status;
  final BranchStatus branch;
  final String? errorMessage;

  /// Bumped after any operation that changed the files on disk (switch, pull,
  /// stash, pop). The widget-layer BranchSyncListener reloads the collections
  /// tree when it changes — blocs never talk to each other directly.
  final int reloadToken;

  /// Bumped when a pull halts on conflicts (rebase left paused). The
  /// widget-layer BranchChip opens `ConflictResolutionDialog` when it changes
  /// — blocs never talk to each other directly. Deliberately separate from
  /// [reloadToken]: a conflicted pull does not reload the tree (the working
  /// tree is mid-rebase; the reload happens once the conflicts are resolved).
  final int conflictToken;

  bool get isBusy =>
      !background &&
      (status == GitSyncStatus.busy || status == GitSyncStatus.loading);

  GitSyncState copyWith({
    String? root,
    bool? background,
    GitSyncStatus? status,
    BranchStatus? branch,
    String? errorMessage,
    int? reloadToken,
    int? conflictToken,
  }) {
    final next = status ?? this.status;
    return GitSyncState(
      root: root ?? this.root,
      connection: connection,
      background: background ?? this.background,
      status: next,
      branch: branch ?? this.branch,
      // Gated on the *resolved* status, not the parameter: an error state
      // copied without a status (e.g. copyWith(branch: …)) must keep its
      // message. Cleared on every non-error emission — a stale banner
      // outlives its cause.
      errorMessage: next == GitSyncStatus.error
          ? (errorMessage ?? this.errorMessage)
          : null,
      reloadToken: reloadToken ?? this.reloadToken,
      conflictToken: conflictToken ?? this.conflictToken,
    );
  }

  @override
  List<Object?> get props => [
    root,
    connection,
    background,
    status,
    branch,
    errorMessage,
    reloadToken,
    conflictToken,
  ];
}
