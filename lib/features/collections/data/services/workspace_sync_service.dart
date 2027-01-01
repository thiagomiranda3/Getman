// WorkspaceSyncService: coordinates the one-directional, in-session mirror
// of collections from Hive to disk (the git-friendly workspace). Hive stays
// the source of truth; opening a workspace imports disk -> Hive once
// (read), then every mutation debounces a Hive -> disk write
// (scheduleMirror) through WorkspaceCollectionsDataSource, whose serializer
// omits saved examples and response-cache fields from the mirrored files.
//
// Gotchas: writes are chained, never fired in parallel, so two overlapping
// debounce cycles can't race each other onto disk. flushPending() must be
// awaited before any git op reads the tree, and callers MUST abort when it
// returns false (a failed write leaves disk stale); it drains the WHOLE
// write chain in a loop, re-reading the tail each pass — a debounce timer
// firing mid-flush chains a new write onto the tail, and awaiting only the
// tail captured at entry would return with that write still queued, letting
// it land after git rewrote the tree. suspendMirroring/
// resumeMirroring (prefer withMirroringSuspended — leak-safe on throw) gate
// mirroring off during git working-tree ops and the disk reload that
// follows them, since a Hive mutation mid-checkout would otherwise be
// mirrored back onto the wrong branch; _mirror re-checks the gate at
// execution time and drops (without recording a failure) a write that was
// queued before the suspension began.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:getman/core/git/git_service.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/credential_review.dart';

/// Public recovery state deliberately omits paths, request data and errors.
enum WorkspaceMirrorIssue { write, credentials, reload, overlap }

/// Coordinates the one-directional, in-session mirror of collections to disk.
///
/// Strategy (pragmatic v1): Hive is the source of truth during a session.
/// On workspace open the caller imports disk → Hive ([read]); thereafter every
/// mutation mirrors Hive → disk ([scheduleMirror], debounced, best-effort).
/// No file watcher — manual git edits are picked up on an explicit reload.
class WorkspaceSyncService {
  new(this.dataSource, {this.debounce = const Duration(seconds: 1)});
  final WorkspaceCollectionsDataSource dataSource;
  final Duration debounce;
  Timer? _timer;
  String? _pendingRoot;
  List<CollectionNodeEntity>? _pendingForest;

  /// Tail of the serialized chain of `_mirror` writes, or null when no write is
  /// outstanding. Every write is chained after the previous one rather than
  /// started alongside it, so two overlapping debounce cycles can never race
  /// each other onto disk. Awaiting the tail awaits every write queued *so
  /// far* — but a write chained afterwards replaces the tail, which is why
  /// [flushPending] drains in a loop (re-reading this field each pass)
  /// instead of awaiting a single snapshot of it.
  Future<void>? _inFlight;

  final StreamController<String> _mirrored =
      StreamController<String>.broadcast();

  /// Emits the workspace root after each successful Hive → disk mirror.
  /// Consumers that read the mirrored files (e.g. the git review badge) listen
  /// here instead of guessing when the debounced write has landed.
  Stream<String> get mirrored => _mirrored.stream;

  final _issue = ValueNotifier<WorkspaceMirrorIssue?>(null);
  String? _failedRoot;
  int _connection = 0;

  /// A pending choice or reload expires even after an A → B → A switch.
  int get connection => _connection;

  /// Disconnect cancels a queued mirror and retires an in-flight result.
  /// Until the new preference lands the previous folder may still be stale.
  bool get hasPendingMirror => _pendingRoot != null || _inFlight != null;

  /// Sticky until the next successful write or an explicit folder change.
  ValueListenable<WorkspaceMirrorIssue?> get issue => _issue;

  void _report(String root, WorkspaceMirrorIssue? issue) {
    _failedRoot = issue == null ? null : root;
    _issue.value = issue;
  }

  /// Cancel work for a disconnected folder. A late completion must not
  /// resurrect an obsolete failure or clear the new workspace's warning.
  void workspaceChanged(String? root) {
    _connection++;
    // Connecting an empty folder can arm its first export before the
    // SettingsBloc change reaches WorkspaceSyncListener.
    if (root != _pendingRoot) _cancelPending();
    if (root != _failedRoot) {
      _failedRoot = null;
      _issue.value = null;
    }
  }

  /// A read may inspect the folder, but cannot authorize overwriting either
  /// copy. Only an accepted import or a deliberate disconnect ends the pause.
  bool isPaused(String root) =>
      root == _failedRoot && _issue.value == WorkspaceMirrorIssue.reload;

  void pauseWorkspace(String root) {
    _cancelPending();
    _report(root, WorkspaceMirrorIssue.reload);
  }

  void acceptReload(String root, {bool changingGrant = false}) {
    _reloadBlockedRoots.remove(root);
    if (!isPaused(root)) return;
    // Export arms the mirror before Settings publishes a new grant at the
    // same address. Allow the write but leave workspaceChanged to dismiss
    // the old warning, so the local pause survives a failed settings save.
    if (changingGrant) {
      _failedRoot = null;
    } else {
      _report(root, null);
    }
  }

  /// Reject an unsafe first export before changing the connected folder.
  /// The data source checks again for changes at the time of each write.
  Future<WorkspaceMirrorIssue?> exportIssue(
    String root,
    List<CollectionNodeEntity> forest,
  ) async {
    try {
      await dataSource.checkExport(root, forest);
      return null;
    } on WorkspaceOverlap {
      return WorkspaceMirrorIssue.overlap;
    } on Object {
      return WorkspaceMirrorIssue.write;
    }
  }

  /// A user retry always uses the current tree of the still-connected
  /// workspace. Do not retain or replay snapshots across checkouts.
  void retryMirror(String? root, List<CollectionNodeEntity> forest) {
    if (root == null ||
        root != _failedRoot ||
        (_issue.value != WorkspaceMirrorIssue.write &&
            _issue.value != WorkspaceMirrorIssue.overlap) ||
        isMirroringSuspended ||
        isReloadBlocked(root)) {
      return;
    }
    scheduleMirror(root, forest);
  }

  /// Roots whose last write failed. Used to log a mirror failure only once per
  /// root per session instead of on every debounced mutation (e.g. a sandbox
  /// grant that has not been re-acquired would otherwise spam the console).
  final Set<String> _quietedRoots = {};

  /// Depth of the current mirroring suspension. A counter rather than a flag as
  /// defence-in-depth against nesting: today's wiring never nests (the git op
  /// fully resumes before the reload listener suspends again, so this never
  /// exceeds 1 in production), but if a future caller ever wraps one suspended
  /// scope in another, an inner resume must not re-open the gate the outer
  /// scope still holds.
  int _suspendCount = 0;

  // A notification during a Git rewrite or folder scan means a local edit.
  // Once import starts, ignore its own notification.
  (String, int)? _gitChange;
  (String, int)? _reloadRead;
  int? _automaticReload;

  /// Whether mirroring is currently gated off. See [suspendMirroring].
  bool get isMirroringSuspended =>
      _suspendCount > 0 || _automaticReload == _connection;

  /// Roots whose last [read] FAILED. While a root is in here, disk holds
  /// state that Hive could not load (e.g. a pulled tree with one malformed
  /// `.req.json`), so mirroring to it is blocked: the next debounced mirror
  /// would write the stale in-memory forest over the files git just changed —
  /// silently reverting (and deleting) teammates' pulled work. Cleared by the
  /// first successful [read] or a verified [acceptReload] of that root.
  final Set<String> _reloadBlockedRoots = {};

  /// Whether mirroring to [root] is blocked by a failed reload. See
  /// [_reloadBlockedRoots].
  bool isReloadBlocked(String root) => _reloadBlockedRoots.contains(root);

  /// A cancelled preview must not change the current workspace's recovery
  /// state. A successful import or export calls [acceptReload] separately.
  Future<WorkspaceInspection> inspect(String root) => dataSource.inspect(root);

  /// Before the import is dispatched every collection notification is a
  /// local edit. Persist the pause even if this read outlives the app.
  Future<List<CollectionNodeEntity>> readForReload(String root) async {
    assert(isMirroringSuspended, 'Suspend mirroring before a reload.');
    final owner = _reloadRead = (root, _connection);
    try {
      return await read(root);
    } finally {
      if (_reloadRead == owner) _reloadRead = null;
    }
  }

  Future<List<CollectionNodeEntity>> read(String root) async {
    final connection = _connection;
    try {
      final forest = await dataSource.read(root);
      // A reload can still be retired before the caller accepts it.
      if (connection == _connection && _reloadRead != (root, connection)) {
        _reloadBlockedRoots.remove(root);
      }
      return forest;
    } on Object {
      if (connection != _connection) rethrow;
      _reloadBlockedRoots.add(root);
      if (_failedRoot == root || _pendingRoot == root) {
        _report(root, WorkspaceMirrorIssue.reload);
      }
      if (_pendingRoot == root) _cancelPending();
      rethrow;
    }
  }

  /// Turns [scheduleMirror] into a no-op (and drops anything already armed)
  /// until the matching [resumeMirroring].
  ///
  /// Two callers need this, both for the same reason — Hive must not be
  /// mirrored back onto a tree that something else owns right now:
  ///
  /// * Git changes (switch/pull/stash/pop or conflict resolution): an edit
  ///   during checkout would fire its debounce afterwards and write the old
  ///   branch's tree onto the new branch. ([flushPending] closes the same race
  ///   from the other side — the write armed *before* the op — so the order is
  ///   always flush, then suspend, then run git.)
  /// * the disk → Hive reload that follows such an op: pushing the freshly-read
  ///   forest into CollectionsBloc emits a state change, which the mirroring
  ///   listener would happily mirror straight back to disk — a reload → mirror
  ///   → reload loop over files git just checked out.
  ///
  /// Use [withGitTreeChange] for Git writes or [withMirroringSuspended]
  /// for an import. Both release their suspension on failure.
  void suspendMirroring() {
    _suspendCount++;
    _cancelPending();
  }

  /// Ends one [suspendMirroring] scope. Mirroring resumes when the last one
  /// ends; the next mutation schedules a fresh (non-stale) mirror.
  void resumeMirroring() {
    assert(
      _suspendCount > 0,
      'resumeMirroring() without a matching suspendMirroring() — the gate is '
      'mis-paired somewhere; prefer withMirroringSuspended().',
    );
    if (_suspendCount > 0) _suspendCount--;
  }

  /// Only one automatic import owns a connection, from [readForReload]
  /// through the imported tree's notification. A disconnected slow scan
  /// must neither suppress new edits nor release the new connection's gate.
  Future<void> withAutomaticReload(Future<void> Function() action) async {
    if (isMirroringSuspended) return;
    final owner = _automaticReload = _connection;
    try {
      await action();
    } finally {
      if (_automaticReload == owner) _automaticReload = null;
    }
  }

  /// Runs [action] with mirroring suspended, resuming it even if [action]
  /// throws (a leaked gate would silently stop mirroring for the session).
  Future<T> withMirroringSuspended<T>(Future<T> Function() action) async {
    suspendMirroring();
    try {
      return await action();
    } finally {
      resumeMirroring();
    }
  }

  /// Keep local edits made during a checkout or conflict resolution even
  /// when the command fails or leaves a paused rebase without a reload.
  Future<T> withGitTreeChange<T>(
    String root,
    Future<T> Function() action,
  ) async {
    // A manual import or a previous reload already owns the folder.
    // A checkout here could replace the files halfway through that read.
    if (isMirroringSuspended) {
      throw GitException('Workspace busy. Try again in a moment.');
    }
    _gitChange = (root, _connection);
    protectPendingEdit(root);
    suspendMirroring();
    try {
      return await action();
    } finally {
      // The collections stream delivers an edit asynchronously. Hold the
      // guard through its microtasks even if the command finished in the
      // same turn. Otherwise the reload can already see the edited state
      // before the mirror listener sees its notification.
      await Future<void>.delayed(Duration.zero);
      _gitChange = null;
      resumeMirroring();
    }
  }

  /// An edit can also arrive in the handoff after the initial flush, or
  /// between Git returning and the automatic reload taking ownership.
  void protectPendingEdit(String root) {
    if (_pendingRoot == root) pauseWorkspace(root);
  }

  /// Debounced Hive → disk mirror. Coalesces bursts of mutations into one
  /// write. A no-op while mirroring is suspended — the forest it carries is
  /// about to be (or has just been) invalidated by git, so it is dropped
  /// rather than deferred.
  void scheduleMirror(String root, List<CollectionNodeEntity> forest) {
    if (_gitChange == (root, _connection) ||
        _reloadRead == (root, _connection)) {
      pauseWorkspace(root);
      return;
    }
    if (isMirroringSuspended) {
      _cancelPending();
      return;
    }
    // A root whose reload failed must not be written to — Hive's forest is
    // stale relative to what git put on disk (see _reloadBlockedRoots).
    if (isReloadBlocked(root) || isPaused(root)) {
      _report(root, WorkspaceMirrorIssue.reload);
      return;
    }
    _timer?.cancel();
    _pendingRoot = root;
    _pendingForest = forest;
    _timer = Timer(debounce, () {
      final pending = _takePending();
      if (pending == null) return;
      unawaited(_startMirror(pending.$1, pending.$2));
    });
  }

  /// Disarms the debounce timer and drops the forest it was going to write.
  void _cancelPending() {
    _timer?.cancel();
    _timer = null;
    _takePending();
  }

  /// Runs every pending or in-flight debounced write to completion, now.
  ///
  /// Callers that read the mirrored files through git (branch switch, pull,
  /// push, stash) MUST await this first: otherwise a write scheduled moments
  /// earlier has not landed, `git status` reports a clean tree, and the timer
  /// fires *after* the checkout — writing the user's edit onto the branch
  /// they switched to. This also covers the window where the debounce timer
  /// has *already* fired and `dataSource.write` is mid-flight, because the
  /// whole chain is drained in a loop, re-reading [_inFlight] each pass: an
  /// edit made *while* this method awaits a slow write arms a fresh debounce
  /// whose timer can fire mid-flush and chain a new write onto the tail.
  /// Awaiting only the tail captured at entry would return with that write
  /// still queued — it would then land after the caller's git op rewrote the
  /// tree, writing the pre-op forest over it.
  ///
  /// Returns `false` when a mirror write failed and the tree on disk is
  /// therefore stale (`_mirror` swallows the error — it must never break the
  /// session — but the pending forest it consumed is gone, so the caller
  /// cannot assume the disk matches Hive). Callers that are about to run git
  /// over the workspace MUST abort on `false`.
  Future<bool> flushPending() async {
    // An edit can arrive while a write lands. It may still be waiting for
    // its debounce when the previous tail finishes, so drain both queues.
    while (_pendingRoot != null || _inFlight != null) {
      _timer?.cancel();
      _timer = null;
      final pending = _takePending();
      if (pending != null) unawaited(_startMirror(pending.$1, pending.$2));
      await _inFlight;
    }
    return _issue.value == null;
  }

  /// Reads and clears the pending write, if any.
  (String, List<CollectionNodeEntity>)? _takePending() {
    final root = _pendingRoot;
    final forest = _pendingForest;
    _pendingRoot = null;
    _pendingForest = null;
    if (root == null || forest == null) return null;
    return (root, forest);
  }

  /// Queues a mirror write behind any write still outstanding, and publishes
  /// the new tail on [_inFlight].
  ///
  /// Chaining (rather than firing the write immediately) is what makes two
  /// overlapping debounce cycles safe: the second write cannot start until the
  /// first has landed, and the tail stays a valid handle on *all* outstanding
  /// work. `_mirror` never throws, so the chain can never break.
  Future<void> _startMirror(String root, List<CollectionNodeEntity> forest) {
    final previous = _inFlight;
    final connection = _connection;
    final future = previous == null
        ? _mirror(root, forest, connection)
        : previous.then((_) => _mirror(root, forest, connection));
    _inFlight = future;
    // Only the *current* tail may clear the field — an older write completing
    // must not wipe the handle on a write queued after it.
    unawaited(
      future.whenComplete(() {
        if (identical(_inFlight, future)) _inFlight = null;
      }),
    );
    return future;
  }

  Future<void> _mirror(
    String root,
    List<CollectionNodeEntity> forest,
    int connection,
  ) async {
    // Re-check at execution time. A queued write could predate checkout,
    // a failed workspace reload or an explicit disconnect.
    if (connection != _connection ||
        isMirroringSuspended ||
        isReloadBlocked(root) ||
        isPaused(root)) {
      return;
    }
    try {
      if (CredentialReview.scan(forest).isNotEmpty) {
        _report(root, WorkspaceMirrorIssue.credentials);
        return;
      }
      await dataSource.write(root, forest);
      if (connection != _connection || isPaused(root)) return;
      _report(root, null);
      _quietedRoots.remove(root);
      if (!_mirrored.isClosed) _mirrored.add(root);
    } on WorkspaceOverlap {
      if (connection != _connection || isPaused(root)) return;
      _report(root, WorkspaceMirrorIssue.overlap);
    } on Object {
      if (connection != _connection || isPaused(root)) return;
      _report(root, WorkspaceMirrorIssue.write);
      if (_quietedRoots.add(root)) {
        debugPrint('Workspace mirror failed. Further failures silenced.');
      }
    }
  }

  void dispose() {
    _connection++;
    _cancelPending();
    _issue.dispose();
    unawaited(_mirrored.close());
  }
}
