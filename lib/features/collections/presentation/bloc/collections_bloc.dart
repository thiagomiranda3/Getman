// CollectionsBloc: owns the collections tree state, handling CRUD/move/
// import/replace events via CollectionsTreeHelper's pure tree functions.
// Granular edits (_commit) emit immediately and debounce a whole-tree save
// (2s, coalescing a burst of edits); import/replace (_commitNow) flush right
// away since waiting out the debounce risks losing a large change.
//
// Moves to a stale destination leave the item in place. A new request
// or folder has no original parent and can still fall back to the root.
// ReplaceCollections harvests app-only data (saved examples,
// secret variable values) from the outgoing forest into _localOnlyStore and
// re-applies it onto the incoming one — the braces behind the callers' own
// overlayLocalOnly belt (M6 branch round-trip data loss); see
// _localOnlyStore. Saves are serialized on _saveInFlight (chained-future
// pattern, same as WorkspaceSyncService._startMirror): _flush has concurrent
// triggers (debounce, _commitNow, close, and explicit persistence boundaries)
// and the repository's diff-save must never overlap itself — two saves
// diffing the same stale _persisted snapshot let a delete land after a
// re-add, silently dropping the root from disk.
import 'dart:async';
import 'dart:developer';

import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:uuid/uuid.dart';

enum _ReadFailure { tree, library }

enum _WorkspaceProtection { importing, onEdit }

// A flush may be requested in the same turn as a burst of add() calls.
// Wait for those edits to reach their synchronous commit before reading state.
class _SaveCheckpoint extends CollectionsEvent {
  const new([this.ready]);
  final Completer<void>? ready;

  @override
  List<Object?> get props => [ready];
}

class CollectionsBloc extends Bloc<CollectionsEvent, CollectionsState> {
  new({
    required this._getCollectionsUseCase,
    required this._saveCollectionsUseCase,
    this._library,
    this._saveDebounce = const Duration(seconds: 2),
  }) : super(CollectionsState()) {
    on<_SaveCheckpoint>((event, emit) {
      if (state.saveFailed != _saveFailed) {
        emit(state.copyWith(saveFailed: _saveFailed));
      }
      event.ready?.complete();
    });
    on<CollectionWorkspaceChanged>((event, emit) {
      _protection = event.pauseOnEdit ? _WorkspaceProtection.onEdit : null;
      emit(state.copyWith(workspaceOpening: Object()));
    });
    on<SetWorkspacePaused>((event, emit) async {
      if (!event.paused) {
        // During import the new tree arrives before its connection. Only
        // the previous location could have finished saving at this point.
        if (event.preferencesSaved &&
            _protection == _WorkspaceProtection.importing) {
          return;
        }
        _protection = null;
      }
      if (state.library.workspacePaused == event.paused) return;
      _updateLibrary(
        emit,
        state.library.copyWith(workspacePaused: event.paused),
      );
      await _flush();
    });
    on<SetNodeTags>((e, emit) {
      if (!_canEdit(
        e,
        CollectionsTreeHelper.findNode(state.collections, e.id) != null,
      )) {
        return;
      }
      _updateLibrary(emit, state.library.tag(e.id, e.tags));
      e.accepted?.complete(true);
    });
    on<SaveSmartCollection>((e, emit) {
      // Check only this name, in event order. Another save can be ahead of
      // the prompt, Delete or Undo, including a save under a trimmed name.
      final name = e.name.trim();
      final query = e.expression?.trim();
      final current = state.library.smart[name];
      final deleting = query == null || query.isEmpty;
      final unchanged = !deleting && current == query;
      final allowed =
          name.isNotEmpty &&
          (!e.restoring || current == null) &&
          (!deleting || current != null) &&
          (e.expected == null || e.expected!.query == current || unchanged);
      if (!_canEdit(e, allowed)) return;
      if (!unchanged) _updateLibrary(emit, state.library.filter(name, query));
      e.accepted?.complete(true);
    });
    on<PurgeTrash>((e, emit) {
      final library = state.library;
      // One decision for the whole batch. Later additions are not targets.
      if (!_canEdit(e, library.containsCaptures(e.captures))) return;
      _updateLibrary(
        emit,
        library.purgeTrash(e.captures.keys, state.collections),
      );
      e.accepted?.complete(true);
      unawaited(_flush());
    });
    on<LoadCollections>((_, emit) {
      return _loadInFlight ??= _load(emit)
          .whenComplete(() => _loadInFlight = null);
    });
    on<AddFolder>(_onAddFolder);
    on<SaveRequestToCollection>(_onSaveRequestToCollection);
    on<UpdateNodeRequest>(_onUpdateNodeRequest);
    on<DeleteNode>(_onDeleteNode);
    on<RenameNode>(_onRenameNode);
    on<UpdateNodeDescription>(_onUpdateNodeDescription);
    on<SetSharedTags>((event, emit) async {
      if (!_canEdit(
        event,
        CollectionsTreeHelper.findNode(state.collections, event.id) != null,
      )) {
        return;
      }
      await _commit(
        emit,
        CollectionsTreeHelper.setSharedTags(
          state.collections,
          event.id,
          event.tags,
        ),
      );
      event.accepted?.complete(true);
    });
    on<UpdateFolderDefaults>(_onUpdateFolderDefaults);
    on<UpdateNodeVariables>(_onUpdateNodeVariables);
    on<ToggleFavorite>(_onToggleFavorite);
    on<SaveExampleToNode>(_onSaveExampleToNode);
    on<DeleteExample>(_onDeleteExample);
    on<RenameExample>(_onRenameExample);
    on<RestoreNodeSubtree>(_onRestoreNodeSubtree);
    on<RestoreExample>(_onRestoreExample);
    on<MoveNode>(_onMoveNode);
    on<ApplyOpenApiSync>((event, emit) async {
      final attachment = identical(event.original, event.next);
      if (!_canEdit(
        event,
        state.collections.any((n) => identical(n, event.original)) &&
            (!attachment ||
                !event.updated.keys.any(state.library.operations.containsKey)),
      )) {
        return;
      }
      event.accepted?.complete(true);
      final links = {...state.library.operations, ...event.updated}
        ..removeWhere((id, _) => event.detached.contains(id));
      if (attachment) {
        // Attachment changes only local metadata. Keep the tree intact.
        _updateLibrary(
          emit,
          state.library.copyWith(operations: Map.unmodifiable(links)),
        );
        await _flush();
        return;
      }
      await _commitNow(emit, [
        for (final n in state.collections)
          if (n.id == event.original.id) event.next else n,
      ], operations: links);
    });
    on<ImportCollections>(_onImportCollections);
    on<ReplaceCollections>(_onReplaceCollections);
  }
  final CollectionLibraryRepository? _library;
  CollectionLibrary _persisted = const CollectionLibrary();
  _WorkspaceProtection? _protection;

  // A listener sees the change too late for immediate saves such as import
  // or delete. Include the pause in the first tree snapshot so _save writes
  // it before the tree. A plain load or local-only annotation needs no pause.
  CollectionLibrary get _editedLibrary {
    final library = state.library;
    return _protection != null && !library.workspacePaused
        ? library.copyWith(workspacePaused: true)
        : library;
  }

  void _updateLibrary(Emitter<CollectionsState> emit, CollectionLibrary next) {
    emit(state.copyWith(library: next));
    _scheduleSave();
  }

  final GetCollectionsUseCase _getCollectionsUseCase;
  final SaveCollectionsUseCase _saveCollectionsUseCase;
  static const Uuid _uuid = Uuid();

  /// Session-level side-store of app-only data (saved examples, secret
  /// variable VALUES) harvested from every forest a ReplaceCollections
  /// throws away — the *braces* behind the callers' overlayLocalOnly *belt*
  /// (M6): callers overlay from the LIVE forest, so a node absent from it
  /// (switch to a branch without request R, then switch back) would lose its
  /// examples/secrets permanently without this store. Keyed by node id.
  ///
  /// Memory bound: after every replace, entries for nodes present in the new
  /// forest are pruned (their data was just restored, or the incoming tree
  /// legitimately superseded it — either way the live tree is now the
  /// authority and gets re-harvested on the next replace), so the store only
  /// ever holds nodes NOT in the live forest. It is in-memory only (dies
  /// with the session) and LRU-capped at [_localOnlyStoreCap] entries by
  /// harvest recency, because saved examples can carry large response
  /// bodies.
  final Map<String, LocalOnlyNodeData> _localOnlyStore = {};

  /// Max node entries kept in [_localOnlyStore] (LRU by harvest recency).
  static const int _localOnlyStoreCap = 200;

  /// Granular edits (add/rename/move/delete/favorite) emit instantly and persist
  /// the whole tree on a debounce — coalescing a burst of edits into one write
  /// instead of one rewrite per action. Import/Replace flush immediately.
  final Duration _saveDebounce;
  Timer? _saveTimer;
  bool _pendingSave = false;

  // Several imports may land before the same queued save. Resolve each at
  // that write, never from a later retry or an unrelated saveFailed flag.
  List<Completer<bool>> _pendingImports = [];

  void _finishImports(List<Completer<bool>> imports, bool saved) {
    for (final result in imports) {
      if (!result.isCompleted) result.complete(saved);
    }
    imports.clear();
  }

  bool _saveFailed = false;
  Future<void>? _loadInFlight;
  _ReadFailure? _readFailure;

  void _reportSaveFailure(bool failed) {
    if (_saveFailed == failed) return;
    _saveFailed = failed;
    if (!isClosed) add(const _SaveCheckpoint());
  }

  /// Let queued edits reach the live tree before validating a user decision.
  /// This neither starts a save nor waits on storage.
  // Read-only barrier for decisions involving a second bloc.
  // ignore: avoid_public_bloc_methods
  Future<void> waitForPendingEdits() => _checkpoint();

  Future<void> _checkpoint() async {
    if (isClosed) return;
    final ready = Completer<void>();
    add(_SaveCheckpoint(ready));
    await ready.future;
  }

  /// Tail of the serialized save chain. [_flush] queues every save behind the
  /// previous one, because the repository's per-root diff-save snapshots its
  /// last-persisted map at start and updates it only at the end: two saves
  /// running concurrently diff against the same stale snapshot, so a save
  /// that re-adds root X (import/undo) can skip writing it while the earlier
  /// save's `deleteRoots([X])` lands afterwards — X vanishes from disk with
  /// no pending save left to restore it.
  Future<void>? _saveInFlight;

  // An optimistic tree match alone cannot retire the last tab draft or
  // confirm Save all. Track just the ids, including across a failed write.
  final _unconfirmedRequests = <String>{};

  // Read-only snapshot for close actions, like TabsBloc.canReopenClosedTab.
  // ignore: avoid_public_bloc_methods
  Set<String> get unconfirmedRequestIds => _unconfirmedRequests.isEmpty
      ? const {}
      : Set.unmodifiable(_unconfirmedRequests);

  /// Wait only for the local snapshot covering these accepted requests.
  /// A failed pass has no timer. Leave it to the existing Retry action
  /// instead of silently starting another attempt from a close dialog.
  // Like flushPendingSaves, this is a local persistence boundary.
  // ignore: avoid_public_bloc_methods
  Future<bool> confirmRequestSaves(Set<String> ids) async {
    if (isClosed) return false;
    if (!ids.any(_unconfirmedRequests.contains)) return true;
    if (_loadInFlight != null) await _loadInFlight;
    if (isClosed || _readFailure != null) return false;
    await (_saveTimer != null ? _flush() : _saveInFlight);
    return !isClosed && !ids.any(_unconfirmedRequests.contains);
  }

  void _scheduleSave() {
    _pendingSave = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(_saveDebounce, _flush);
  }

  /// Persist the current tree if a save is pending, serialized behind any
  /// save already in flight (see [_saveInFlight]). Returns the chain tail, so
  /// awaiting it awaits every outstanding save, not just the one queued here.
  Future<void> _flush() {
    _saveTimer?.cancel();
    _saveTimer = null;
    final previous = _saveInFlight;
    // _save never throws (PersistenceFailure is caught), so the chain cannot
    // break mid-sequence.
    final future = previous == null ? _save() : previous.then((_) => _save());
    _saveInFlight = future;
    // Only the *current* tail may clear the field — an older save completing
    // must not wipe the handle on a save queued after it.
    unawaited(
      future.whenComplete(() {
        if (identical(_saveInFlight, future)) _saveInFlight = null;
      }),
    );
    return future;
  }

  /// One save pass: re-checks [_pendingSave] and re-reads `state.collections`
  /// at run time — after the previous save in the chain landed — so a queued
  /// flush always persists the latest tree (or no-ops if a chained-ahead pass
  /// already covered it). Logged-not-thrown so a write failure never blocks
  /// the UI (which already reflects the change).
  Future<void> _save() async {
    // An empty placeholder is never a valid replacement for an unread box.
    if (!_pendingSave || state.isLoading) return;
    if (_readFailure != null) {
      _finishImports(_pendingImports, false);
      return;
    }
    _pendingSave = false;
    final imports = _pendingImports.isEmpty ? null : _pendingImports;
    if (imports != null) _pendingImports = [];
    try {
      final snapshot = state;
      final next = snapshot.library;
      final changed = _library != null && !identical(_persisted, next);
      // A crash between writes must leave at least one recoverable copy.
      // A branch may have brought back an ID that was already in Trash.
      if (changed &&
          ((next.workspacePaused && !_persisted.workspacePaused) ||
              !identical(next.trash, _persisted.trash) &&
                  next.trash.entries.any(
                    (entry) => !_persisted.containsCapture(
                      entry.key,
                      entry.value.receipt,
                    ),
                  ))) {
        final retained = {..._persisted.trash, ...next.trash};
        final protected = retained.length == next.trash.length
            ? next
            : next.copyWith(trash: retained);
        await _library.save(protected);
        _persisted = protected;
      }
      await _saveCollectionsUseCase(snapshot.collections);
      if (changed && !identical(next, _persisted)) {
        await _library.save(next);
        _persisted = next;
      }
      // Another edit can land while the write is in flight. Confirm only
      // configs still covered by this exact local snapshot.
      if (identical(snapshot.collections, state.collections)) {
        _unconfirmedRequests.clear();
      } else {
        _unconfirmedRequests.removeWhere(
          (id) => snapshot.configById[id] == state.configById[id],
        );
      }
      // A successful older snapshot cannot clear an outstanding warning.
      if (!_pendingSave) _reportSaveFailure(false);
      if (imports != null) _finishImports(imports, true);
    } on PersistenceFailure {
      _pendingSave = true;
      _reportSaveFailure(true);
      if (imports != null) _finishImports(imports, false);
      log('Collections save failed', name: 'CollectionsBloc');
    }
  }

  @override
  Future<void> close() async {
    // Let already-dispatched edits reach the tree before the last write.
    await super.close();
    await _flush();
    _finishImports(_pendingImports, false);
  }

  /// Persists a pending debounced tree save NOW. Called by `ExitFlushGuard`
  /// when the app is about to exit (or its window hides): `close()` — the
  /// only other flush — never runs on process exit, so quitting inside the
  /// debounce window silently lost the last tree edits.
  /// A failed save stays dirty for a subsequent edit or explicit retry.
  /// Report it to callers that must stop before an exit, backup or update.
  // Persistence boundary for callers that must await all outstanding writes.
  // ignore: avoid_public_bloc_methods
  Future<void> flushPendingSaves() async {
    await _checkpoint();
    if (_readFailure != null && _loadInFlight == null && !isClosed) {
      add(const LoadCollections());
      await _checkpoint();
    }
    await _loadInFlight;
    await _flush();
    await _checkpoint();
    // More edits can arrive while the disk is busy. Drain those too, but
    // never spin on a failure, which leaves _pendingSave set with no timer.
    while (_saveTimer != null || _saveInFlight != null) {
      await (_saveInFlight ?? _flush());
      await _checkpoint();
    }
    if (_saveFailed) throw const PersistenceFailure('Collections save failed');
  }

  /// Append [newNode] to [parentId]'s children, or to the root when [parentId]
  /// is null or no longer identifies a folder.
  List<CollectionNodeEntity> _addToTree(
    CollectionNodeEntity newNode,
    String? parentId,
  ) {
    if (parentId == null ||
        !CollectionsTreeHelper.isFolderDestination(
          state.collections,
          parentId,
        )) {
      return [...state.collections, newNode];
    }
    return CollectionsTreeHelper.addToParent(
      state.collections,
      parentId,
      newNode,
    );
  }

  /// Sort + emit immediately (the user must see their action take effect), then
  /// schedule a debounced whole-tree save.
  Future<void> _commit(
    Emitter<CollectionsState> emit,
    List<CollectionNodeEntity> next,
  ) async {
    emit(
      state.copyWith(
        collections: CollectionsTreeHelper.sort(next),
        library: _editedLibrary,
      ),
    );
    _scheduleSave();
  }

  /// Like [_commit] but persists right away — used for bulk import/replace,
  /// where waiting out the debounce window would risk losing a large change.
  Future<void> _commitNow(
    Emitter<CollectionsState> emit,
    List<CollectionNodeEntity> next, {
    Map<String, String>? operations,
    Map<String, int>? sourceOrder,
    bool newWorkspace = false,
  }) async {
    emit(
      state.copyWith(
        workspaceOpening: newWorkspace ? Object() : state.workspaceOpening,
        collections: CollectionsTreeHelper.sort(next),
        library: operations == null && sourceOrder == null
            ? _editedLibrary
            : _editedLibrary.copyWith(
                operations: operations == null
                    ? null
                    : Map.unmodifiable(operations),
                sourceOrder: sourceOrder == null
                    ? null
                    : Map.unmodifiable(sourceOrder),
              ),
      ),
    );
    _pendingSave = true;
    await _flush();
  }

  Future<void> _load(Emitter<CollectionsState> emit) async {
    // Never replace unsaved work with a second copy of a healthy box.
    if (_readFailure == null && (_pendingSave || _saveInFlight != null)) {
      return;
    }
    emit(state.copyWith(isLoading: true));
    // If only the index was unreadable the current tree is authoritative.
    // Re-reading it would resurrect deletions made before the retry.
    final retryLibrary = _readFailure == _ReadFailure.library;
    final List<CollectionNodeEntity> stored;
    try {
      stored = retryLibrary
          ? state.collections
          : await _getCollectionsUseCase();
    } on PersistenceFailure {
      _readFailure = _ReadFailure.tree;
      _saveFailed = true;
      log('Collections load failed', name: 'CollectionsBloc');
      emit(state.copyWith(isLoading: false, saveFailed: true));
      _finishImports(_pendingImports, false);
      return;
    }
    try {
      _persisted = await _library?.load() ?? state.library;
      _readFailure = null;
    } on PersistenceFailure {
      // Keep a healthy tree visible, but do not overwrite unread annotations.
      _readFailure = _ReadFailure.library;
      log('Collection library load failed', name: 'CollectionsBloc');
    }
    _saveFailed = _readFailure != null || (_saveFailed && _pendingSave);
    final local = state.library;
    final tree = retryLibrary
        ? state.collections
        : _pendingSave
        ? _mergeStartupEdits(stored, state.collections)
        : stored;
    final library = !_pendingSave
        ? _persisted
        : _persisted.copyWith(
            tags: {..._persisted.tags, ...local.tags},
            smart: {..._persisted.smart, ...local.smart},
            trash: {..._persisted.trash, ...local.trash},
            operations: {..._persisted.operations, ...local.operations},
            sourceOrder: {..._persisted.sourceOrder, ...local.sourceOrder},
            workspacePaused:
                _persisted.workspacePaused || local.workspacePaused,
          );
    emit(
      state.copyWith(
        collections: CollectionsTreeHelper.sort(tree),
        library: library,
        isLoading: false,
        saveFailed: _saveFailed,
      ),
    );
    if (emit.isDone) return;
    if (_pendingImports.isNotEmpty) {
      await _flush();
    } else if (_pendingSave && _readFailure == null) {
      _scheduleSave();
    }
  }

  /// An edit or import can land before the very first read completes.
  /// Preserve existing roots and app-only data when that read recovers.
  static List<CollectionNodeEntity> _mergeStartupEdits(
    List<CollectionNodeEntity> stored,
    List<CollectionNodeEntity> edits,
  ) {
    final changed = {for (final node in edits) node.id};
    return [
      for (final node in stored)
        if (!changed.contains(node.id)) node,
      ...CollectionsTreeHelper.overlayLocalOnly(edits, stored),
    ];
  }

  // A dialog can outlive a branch change or a queued workspace replacement.
  // Programmatic folder creation keeps the existing missing-parent fallback.
  bool _canEdit(CollectionDialogEdit event, bool targetExists) {
    if (targetExists && event.canApply?.call() != false) return true;
    event.accepted?.complete(false);
    return false;
  }

  Future<void> _onAddFolder(
    AddFolder event,
    Emitter<CollectionsState> emit,
  ) async {
    final parentId = event.parentId;
    if (!_canEdit(
      event,
      event.accepted == null ||
          parentId == null ||
          CollectionsTreeHelper.isFolderDestination(
            state.collections,
            parentId,
          ),
    )) {
      return;
    }
    final newNode = CollectionNodeEntity(
      id: event.id ?? _uuid.v4(),
      name: event.name,
    );
    await _commit(emit, _addToTree(newNode, parentId));
    event.accepted?.complete(true);
  }

  Future<void> _onSaveRequestToCollection(
    SaveRequestToCollection event,
    Emitter<CollectionsState> emit,
  ) async {
    if (event.canSave?.call() == false) {
      event.accepted?.complete(false);
      return;
    }
    final newNode = CollectionNodeEntity(
      id: event.id ?? _uuid.v4(),
      name: event.name,
      isFolder: false,
      config: event.config,
    );
    _unconfirmedRequests.add(newNode.id);
    await _commit(emit, _addToTree(newNode, event.parentId));
    event.accepted?.complete(state.configById[newNode.id] == event.config);
  }

  Future<void> _onUpdateNodeRequest(
    UpdateNodeRequest event,
    Emitter<CollectionsState> emit,
  ) async {
    final node = CollectionsTreeHelper.findNode(state.collections, event.id);
    if (node == null ||
        node.isFolder ||
        node.config == null ||
        event.canSave?.call() == false) {
      event.accepted?.complete(false);
      return;
    }
    // Recheck in event order. Another writer may have already applied this
    // exact request, in which case its pending disk write still counts.
    if (event.expectedConfig != null && node.config != event.expectedConfig) {
      event.accepted?.complete(node.config == event.config);
      return;
    }
    // Re-saving a version already on disk cannot put that copy at risk.
    // While another tree is pending, keep the conservative guard.
    if (node.config != event.config || _pendingSave || _saveInFlight != null) {
      _unconfirmedRequests.add(event.id);
    }
    await _commit(
      emit,
      CollectionsTreeHelper.updateConfigInTree(
        state.collections,
        event.id,
        event.config,
      ),
    );
    event.accepted?.complete(state.configById[event.id] == event.config);
  }

  Future<void> _onDeleteNode(DeleteNode event, Emitter<CollectionsState> emit) {
    final node = CollectionsTreeHelper.findNode(state.collections, event.id);
    if (node == null || event.canApply?.call() == false) {
      event.undo?.complete(null);
      return Future.value();
    }
    final library = _editedLibrary.capture(state.collections, node);
    emit(
      state.copyWith(
        collections: CollectionsTreeHelper.removeFromTree(
          state.collections,
          event.id,
        ),
        library: library,
      ),
    );
    // A queued edit may have changed the subtree since the menu opened.
    // Return exactly what Trash captured, before waiting on persistence.
    final removed = library.trash[event.id]!;
    event.undo?.complete(
      RestoreNodeSubtree.fromTrash(removed, canApply: event.canApply),
    );
    _scheduleSave();
    return _library == null ? Future.value() : _flush();
  }

  Future<void> _onRenameNode(
    RenameNode event,
    Emitter<CollectionsState> emit,
  ) async {
    if (!_canEdit(
      event,
      CollectionsTreeHelper.findNode(state.collections, event.id) != null,
    )) {
      return;
    }
    await _commit(
      emit,
      CollectionsTreeHelper.renameInTree(
        state.collections,
        event.id,
        event.newName,
      ),
    );
    event.accepted?.complete(true);
  }

  // Check in event order, immediately before the synchronous tree update.
  // A workspace reload queued ahead of Save can change just this field,
  // remove the node, or have already applied the exact same content.
  Future<void> _commitDraft(
    Emitter<CollectionsState> emit,
    String id,
    CollectionDialogEdit event, {
    required bool? isFolder,
    required bool Function(CollectionNodeEntity) matches,
    required bool Function(CollectionNodeEntity) alreadyApplied,
    required List<CollectionNodeEntity> Function() apply,
  }) async {
    final node = CollectionsTreeHelper.findNode(state.collections, id);
    final accepted = event.accepted;
    if (node == null ||
        (isFolder != null && node.isFolder != isFolder) ||
        event.canApply?.call() == false) {
      accepted?.complete(false);
      return;
    }
    if (accepted != null && alreadyApplied(node)) {
      accepted.complete(true);
      return;
    }
    if (!matches(node)) {
      accepted?.complete(false);
      return;
    }
    await _commit(emit, apply());
    accepted?.complete(true);
  }

  Future<void> _onUpdateFolderDefaults(
    UpdateFolderDefaults event,
    Emitter<CollectionsState> emit,
  ) => _commitDraft(
    emit,
    event.id,
    event,
    isFolder: true,
    matches: (node) =>
        event.expected == null || node.folderDefaults == event.expected,
    alreadyApplied: (node) => node.folderDefaults == event.defaults,
    apply: () => CollectionsTreeHelper.setFolderDefaults(
      state.collections,
      event.id,
      event.defaults,
    ),
  );

  Future<void> _onUpdateNodeDescription(
    UpdateNodeDescription event,
    Emitter<CollectionsState> emit,
  ) => _commitDraft(
    emit,
    event.id,
    event,
    isFolder: event.expected?.isFolder,
    matches: (node) =>
        event.expected == null ||
        (node.description ?? '') == event.expected!.text,
    alreadyApplied: (node) => (node.description ?? '') == event.description,
    apply: () => CollectionsTreeHelper.describeInTree(
      state.collections,
      event.id,
      event.description,
    ),
  );

  Future<void> _onUpdateNodeVariables(
    UpdateNodeVariables event,
    Emitter<CollectionsState> emit,
  ) {
    const variables = MapEquality<String, String>();
    const locks = SetEquality<String>();
    return _commitDraft(
      emit,
      event.id,
      event,
      isFolder: true,
      matches: (node) =>
          (event.expectedVariables == null ||
              variables.equals(node.variables, event.expectedVariables)) &&
          (event.expectedSecretKeys == null ||
              locks.equals(node.secretKeys, event.expectedSecretKeys)),
      alreadyApplied: (node) =>
          variables.equals(node.variables, event.variables) &&
          locks.equals(node.secretKeys, event.secretKeys),
      apply: () => CollectionsTreeHelper.setVariablesInTree(
        state.collections,
        event.id,
        event.variables,
        event.secretKeys,
      ),
    );
  }

  Future<void> _onToggleFavorite(
    ToggleFavorite event,
    Emitter<CollectionsState> emit,
  ) async {
    final current = CollectionsTreeHelper.findNode(state.collections, event.id);
    if (current == null || event.canApply?.call() == false) {
      event.result?.complete(null);
      return;
    }
    await _commit(
      emit,
      CollectionsTreeHelper.toggleFavoriteInTree(state.collections, event.id),
    );
    event.result?.complete(!current.isFavorite);
  }

  Future<void> _onSaveExampleToNode(
    SaveExampleToNode event,
    Emitter<CollectionsState> emit,
  ) async {
    final node = CollectionsTreeHelper.findNode(
      state.collections,
      event.nodeId,
    );
    if (!_canEdit(event, node != null && !node.isFolder)) return;
    await _commit(
      emit,
      CollectionsTreeHelper.addExampleToNode(
        state.collections,
        event.nodeId,
        event.example,
      ),
    );
    event.accepted?.complete(true);
  }

  Future<void> _onDeleteExample(
    DeleteExample event,
    Emitter<CollectionsState> emit,
  ) {
    final owner = CollectionsTreeHelper.findNode(
      state.collections,
      event.nodeId,
    );
    final index =
        owner?.examples.indexWhere((e) => e.id == event.exampleId) ?? -1;
    if (owner == null || index == -1 || event.canApply?.call() == false) {
      event.undo?.complete(null);
      return Future.value();
    }
    final written = _commit(
      emit,
      CollectionsTreeHelper.removeExampleFromNode(
        state.collections,
        event.nodeId,
        event.exampleId,
      ),
    );
    event.undo?.complete(
      RestoreExample(
        nodeId: event.nodeId,
        example: owner.examples[index],
        exampleIndex: index,
        canApply: event.canApply,
      ),
    );
    return written;
  }

  Future<void> _onRenameExample(
    RenameExample event,
    Emitter<CollectionsState> emit,
  ) async {
    final node = CollectionsTreeHelper.findNode(
      state.collections,
      event.nodeId,
    );
    if (!_canEdit(
      event,
      node?.examples.any((example) => example.id == event.exampleId) == true,
    )) {
      return;
    }
    await _commit(
      emit,
      CollectionsTreeHelper.renameExampleInNode(
        state.collections,
        event.nodeId,
        event.exampleId,
        event.newName,
      ),
    );
    event.accepted?.complete(true);
  }

  /// UNDO of DeleteNode. Restores under the nearest surviving captured
  /// ancestor (root when none survive); no-op if the id is already back
  /// (double-restore / concurrent import must never duplicate ids). _commit
  /// re-sorts, so the node lands in its original visual position.
  Future<void> _onRestoreNodeSubtree(
    RestoreNodeSubtree event,
    Emitter<CollectionsState> emit,
  ) {
    final receipt = event.receipt;
    final current = receipt == null
        ? _library == null
        : state.library.containsCapture(event.node.id, receipt);
    if (!_canEdit(
      event,
      current && canRestore(state.collections, event.node),
    )) {
      return Future.value();
    }
    String? parentId;
    for (final id in event.ancestorIds.reversed) {
      if (CollectionsTreeHelper.isFolderDestination(state.collections, id)) {
        parentId = id;
        break;
      }
    }
    final tree = CollectionsTreeHelper.insertIntoTree(
      state.collections,
      parentId,
      event.node,
      event.siblingIndex,
    );
    emit(
      state.copyWith(
        collections: CollectionsTreeHelper.sort(tree),
        library: _editedLibrary.removeTrash(event.node.id),
      ),
    );
    event.accepted?.complete(true);
    _scheduleSave();
    return _library == null ? Future.value() : _flush();
  }

  /// UNDO of DeleteExample. No-op when the owning node vanished.
  Future<void> _onRestoreExample(
    RestoreExample event,
    Emitter<CollectionsState> emit,
  ) {
    if (event.canApply?.call() == false) return Future.value();
    final owner = CollectionsTreeHelper.findNode(
      state.collections,
      event.nodeId,
    );
    if (owner == null ||
        owner.isFolder ||
        owner.examples.any((item) => item.id == event.example.id)) {
      return Future.value();
    }
    return _commit(
      emit,
      CollectionsTreeHelper.insertExampleInNode(
        state.collections,
        event.nodeId,
        event.example,
        event.exampleIndex,
      ),
    );
  }

  Future<void> _onMoveNode(MoveNode event, Emitter<CollectionsState> emit) {
    if (event.canApply?.call() == false) {
      event.accepted?.complete(false);
      return Future.value();
    }
    final next = CollectionsTreeHelper.move(
      state.collections,
      event.nodeId,
      event.newParentId,
    );
    event.accepted?.complete(next != null);
    if (next == null || identical(next, state.collections)) {
      return Future.value();
    }
    return _commit(emit, next);
  }

  Future<void> _onImportCollections(
    ImportCollections event,
    Emitter<CollectionsState> emit,
  ) {
    final ids = state.collections.map((node) => node.id).toSet();
    if (!_canEdit(
      event,
      event.rootNodes.isNotEmpty &&
          event.rootNodes.every((node) => ids.add(node.id)),
    )) {
      event.saved?.complete(false);
      return Future.value();
    }
    event.accepted?.complete(true);
    if (event.saved case final saved?) _pendingImports.add(saved);
    return _commitNow(
      emit,
      [...state.collections, ...event.rootNodes],
      sourceOrder: event.sourceOrder.isEmpty
          ? null
          : {...state.library.sourceOrder, ...event.sourceOrder},
      operations: event.operations.isEmpty
          ? null
          : {...state.library.operations, ...event.operations},
    );
  }

  Future<void> _onReplaceCollections(
    ReplaceCollections event,
    Emitter<CollectionsState> emit,
  ) {
    if (event.expected != null &&
        !identical(event.expected, state.collections)) {
      event.applied?.complete(null);
      return Future.value();
    }
    // Harvest the OUTGOING forest before it is replaced, then overlay the
    // store onto the incoming one for nodes the caller's own
    // overlayLocalOnly (run against the live forest) couldn't cover — the
    // M6 branch round-trip fix. See [_localOnlyStore].
    _harvestLocalOnly();
    final next = CollectionsTreeHelper.reapplyLocalOnly(
      event.rootNodes,
      _localOnlyStore,
    );
    _pruneLocalOnlyStore(next);
    // An accepted import is saved before the new connection is dispatched.
    // Pair the pause with that first tree write, never with a rejected event.
    if (event.protectUntilConnected) {
      _protection = _WorkspaceProtection.importing;
    }
    final written = _commitNow(emit, next, newWorkspace: !event.keepWorkspace);
    // _commitNow emits synchronously. A later edit must not be mistaken
    // for this import while waiting for the write or stream listeners.
    event.applied?.complete(state.collections);
    return written;
  }

  /// Merges the live forest's app-only data into [_localOnlyStore]. A fresh
  /// harvest wins over an older entry for the same node; entries for nodes
  /// absent from the live forest are KEPT (they may be several branch
  /// switches old and still owed a restore). Re-inserting refreshes LRU
  /// recency (Dart maps are insertion-ordered), and the oldest entries are
  /// evicted past [_localOnlyStoreCap].
  void _harvestLocalOnly() {
    final harvested = CollectionsTreeHelper.harvestLocalOnly(state.collections);
    for (final entry in harvested.entries) {
      _localOnlyStore
        ..remove(entry.key)
        ..[entry.key] = entry.value;
    }
    while (_localOnlyStore.length > _localOnlyStoreCap) {
      _localOnlyStore.remove(_localOnlyStore.keys.first);
    }
  }

  /// Drops store entries for every node present in [forest]: its data was
  /// just restored by reapplyLocalOnly (or the incoming tree legitimately
  /// superseded it), and a kept entry would let a stale harvest resurrect
  /// deliberately-deleted data on a later replace. Entries for still-absent
  /// nodes survive — they are the whole point of the store.
  void _pruneLocalOnlyStore(List<CollectionNodeEntity> forest) {
    for (final node in forest) {
      _localOnlyStore.remove(node.id);
      _pruneLocalOnlyStore(node.children);
    }
  }
}
