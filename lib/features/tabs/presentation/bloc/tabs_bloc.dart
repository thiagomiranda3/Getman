// BLoC for request tabs, grouped into virtual-desktop "panels". Owns tab
// CRUD, panel CRUD, send/cancel, response time-travel history, and
// bounded JavaScript execution via ExecuteRequestUseCase.
//
// Gotchas:
// - Identity-addressed events (tabId), never index — only SetActiveIndex and
//   ReorderTabs are position-based; SetActiveIndex rejects an out-of-range
//   index so widgets can safely index tabs[activeIndex].
// - Mutations debounce a 10s save via _writes.schedule/_writes.flush; close()
//   cancels the timer, cancels in-flight requests, then flushes.
// - LoadTabs sanitizes isSending back to false — no real request survives a
//   restart.
// - Any non-NetworkFailure error in _onSendRequest still resets isSending —
//   a tab must never get stuck on SENDING.
// - Panels: always >=1 (RemovePanel on the last panel is rejected); a panel
//   may be empty (activeTabId == ''); there is NO auto-seed for an emptied
//   panel — don't reintroduce one.
// - In-flight sends and updates resolve the tab ACROSS all panels via
//   state.findTab/state.withTab — a send started in a background panel
//   still lands correctly even after the active panel changes.
// - Persisting a panel AFTER any await must go through _writes.putLivePanel,
//   never _writes.putPanel with a pre-await snapshot: a concurrent handler
//   (SetActiveIndex/ReorderTabs persist immediately) may have written a newer
//   version of the panel while the first write was in flight, and the stale
//   snapshot would clobber it on disk (wrong active tab / lost reorder after
//   restart).
// - Closed-tab reopen stack (_closedTabs) is in-memory only (max 10) — never
//   persist it.
// - CloseSavedTabs (A3) bulk-closes every non-dirty tab of a panel via
//   TabDirtyChecker against the event-carried savedConfigs index, pushing
//   each onto the same reopen stack.

import 'dart:async';
import 'dart:developer';

import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';
import 'package:getman/features/tabs/domain/logic/response_history.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/execute_request_use_case.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/request_manager.dart';
import 'package:getman/features/tabs/presentation/bloc/tab_request_run.dart';
import 'package:getman/features/tabs/presentation/bloc/tab_row_edits.dart';
import 'package:getman/features/tabs/presentation/bloc/tab_writes.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:uuid/uuid.dart';

part 'package:getman/features/tabs/presentation/bloc/panel_events.dart';
part 'package:getman/features/tabs/presentation/bloc/tab_closing.dart';
part 'package:getman/features/tabs/presentation/bloc/tab_lifecycle.dart';
part 'package:getman/features/tabs/presentation/bloc/tab_moves.dart';
part 'package:getman/features/tabs/presentation/bloc/tab_playground.dart';

class TabsBloc extends Bloc<TabsEvent, TabsState> {
  new({
    required this._repository,
    required this._sendRequestUseCase,
    this._executeRequestUseCase,
    this._timelinePreferences,
    this._panelName = _englishPanelName,
    this._journal,
  }) : super(const TabsState()) {
    on<LoadTabs>(_onLoadTabs);
    on<_SaveStatusChanged>((event, emit) {
      emit(state.copyWith(saveFailed: event.failed));
    });
    on<AddTab>(_onAddTab);
    on<ToggleTabPin>(_onTogglePin);
    on<ActivateTab>(_onActivateTab);
    on<SetSplitView>(_onSplit);
    on<RemoveTab>(_onRemoveTab);
    on<SetActiveIndex>(_onSetActiveIndex);
    on<ReorderTabs>(_onReorderTabs);
    on<StartPlayground>(_onStartPlayground);
    on<ApplyPlayground>(_onApplyPlayground);
    on<RestoreRevision>(_onRestoreRevision);
    on<EditTabInput>(_onEditTabInput);
    on<DeleteTabRow>(_onDeleteTabRow);
    on<PrepareSaveAll>((event, _) => event.ready.complete(state.panels));
    on<PrepareTabSave>(_onPrepareTabSave);
    on<ApplySmartPaste>(_onApplySmartPaste);
    on<UpdateTab>(_onUpdateTab);
    on<RevertTab>(_onRevertTab);
    on<CloseRelatedTabs>(_onCloseRelated);
    on<CloseSavedTabs>(_onCloseSavedTabs);
    on<DuplicateTab>(_onDuplicateTab);
    on<ReopenClosedTab>(_onReopenClosedTab);
    on<SendRequest>(_onSendRequest);
    on<ViewResponseHistoryEntry>(_onViewResponseHistoryEntry);
    on<CancelRequest>(_onCancelRequest);
    on<AddPanel>(_onAddPanel);
    on<RemovePanel>(_onRemovePanel);
    on<RenamePanel>(_onRenamePanel);
    on<SetActivePanel>(_onSetActivePanel);
    on<ReorderPanels>(_onReorderPanels);
    on<MoveTabToPanel>(_onMoveTabToPanel);
    on<MoveTabToNewPanel>(_onMoveTabToNewPanel);
  }
  final TabsRepository _repository;
  final SendRequestUseCase _sendRequestUseCase;
  final ExecuteRequestUseCase? _executeRequestUseCase;
  final ReadTimelinePreferences? _timelinePreferences;
  final String Function(int) _panelName;

  static String _englishPanelName(int number) => 'Panel $number';

  final RequestManager _requests = RequestManager();

  static const Uuid _uuid = Uuid();
  late final TabWrites _writes = TabWrites(
    _repository,
    () => state,
    onFailureChanged: (failed) {
      if (!isClosed) add(_SaveStatusChanged(failed));
    },
  );

  /// LIFO stack of recently closed tabs (A2 reopen). In-memory ONLY — lost on
  /// quit by design (session restore already preserves open tabs across
  /// restarts; this covers the in-session "oops"). Never persisted.
  final List<({HttpRequestTabEntity tab, String panelId, int stripIndex})>
  _closedTabs = [];

  static const int _closedTabsMax = 10;

  /// Whether ⌘⇧T / the REOPEN CLOSED TAB menu entry has anything to restore.
  // Read-only menu-enablement query, not a bloc mutation entry point — the
  // rule's "notify via add" guidance doesn't apply to a plain state read.
  // ignore: avoid_public_bloc_methods
  bool get canReopenClosedTab => _closedTabs.isNotEmpty;

  /// Persists any dirty tabs NOW. Called by `ExitFlushGuard` when the app is
  /// about to exit (or its window hides): `close()` — the only other flush of
  /// the 10 s debounce — never runs on process exit, so quitting inside the
  /// debounce window silently lost the last edits and responses.
  /// A failed initial read needs a reload before writes can safely resume.
  // The lifecycle API must return a Future so the caller can delay exit.
  // ignore: avoid_public_bloc_methods
  Future<void> flushPendingSaves() async {
    if (state.isLoading || state.panels.isEmpty && state.saveFailed) {
      final ready = stream.firstWhere((next) => !next.isLoading);
      if (!state.isLoading) add(const LoadTabs());
      if ((await ready).panels.isEmpty) {
        throw const PersistenceFailure('Could not open the request workspace.');
      }
    }
    await _writes.flush();
  }

  PanelEntity get _activePanel =>
      state.panels.byId(state.activePanelId) ?? state.panels.first;

  @override
  Future<void> close() async {
    _requests.cancelAll();
    await _writes.close();
    return await super.close();
  }

  // An interrupted transfer can leave the same tab in two panels.
  // First owner wins in stored panel order, before any pin sorting.
  PanelEntity _restorePanel(PanelEntity panel, Set<String> claimed) {
    final pinned = <HttpRequestTabEntity>[];
    final regular = <HttpRequestTabEntity>[];
    for (final tab in panel.tabs) {
      if (!claimed.add(tab.tabId)) continue;
      (tab.isPinned ? pinned : regular).add(
        tab.isSending ? tab.copyWith(isSending: false) : tab,
      );
    }
    final tabs = pinned..addAll(regular);
    return panel.copyWith(
      tabs: tabs,
      activeTabId:
          tabs.byId(panel.activeTabId)?.tabId ?? tabs.firstOrNull?.tabId ?? '',
    );
  }

  Future<void> _onLoadTabs(LoadTabs event, Emitter<TabsState> emit) async {
    if (state.isLoading) return;
    emit(state.copyWith(isLoading: true));
    try {
      var panels = await _repository.getPanels();
      final storedActive = await _repository.getActivePanelId();

      if (panels.isEmpty) {
        // A fresh workspace starts with one named panel and a sample.
        final tabId = _uuid.v4();
        final panelId = _uuid.v4();
        final seed = PanelEntity(
          id: panelId,
          name: _panelName(1),
          tabs: [HttpRequestTabEntity.sample(tabId)],
          activeTabId: tabId,
        );
        emit(
          state
              .copyWith(saveFailed: false)
              .withPanels([seed], panelId, isLoading: false, reload: true),
        );
        await _writes.putTab(seed.tabs.first);
        await _writes.putLivePanel(seed);
        await _writes.saveMeta();
        return;
      }

      // Remember which memberships changed. Otherwise a subsequent move
      // could leave an invisible owner that takes the tab on the next boot.
      final claimed = <String>{};
      final repairs = <String>{};
      panels = panels.map((panel) {
        final restored = _restorePanel(panel, claimed);
        if (restored.tabs.length != panel.tabs.length) repairs.add(panel.id);
        return restored;
      }).toList();

      final activeId =
          (storedActive != null && panels.byId(storedActive) != null)
          ? storedActive
          : panels.first.id;
      emit(
        state
            .copyWith(saveFailed: false)
            .withPanels(panels, activeId, isLoading: false, reload: true),
      );

      // Repair through the regular save queue so a write error leaves
      // the workspace open with Retry available. A legacy migration still
      // writes all panels and their metadata.
      if (storedActive == null || repairs.isNotEmpty) {
        await Future.wait([
          for (final panel in panels)
            if (storedActive == null || repairs.contains(panel.id))
              _writes.putLivePanel(panel),
        ]);
        if (storedActive == null) await _writes.saveMeta();
      }
    } on PersistenceFailure {
      log('Workspace read failed', name: 'TabsBloc');
      emit(state.copyWith(isLoading: false, saveFailed: true));
    }
  }

  // Insertion order tracks activation. Closing a tab drops its id in O(1)
  // even when a whole panel closes. Only the switcher needs newest-first.
  final _recent = <String>{};
  @override
  void onChange(Change<TabsState> change) {
    super.onChange(change);
    final next = change.nextState;
    final id = next.activePanel?.activeTabId;
    if (id == null || id.isEmpty || id == state.activePanel?.activeTabId) {
      return;
    }
    _recent
      ..remove(id)
      ..add(id);
  }

  final RequestJournal? _journal;
  final _lastEdit = <String, DateTime>{};

  void _capture(HttpRequestTabEntity tab, {bool editing = false}) {
    final repo = _journal;
    if (repo == null || tab.playground != null) return;
    final now = DateTime.now();
    final last = _lastEdit[tab.tabId];
    if (editing) {
      _lastEdit[tab.tabId] = now;
      if (last != null && now.difference(last) < const Duration(seconds: 3)) {
        return;
      }
    } else {
      _lastEdit.remove(tab.tabId);
    }
    if (tab.config == HttpRequestConfigEntity(id: tab.config.id)) return;
    unawaited(
      repo.checkpoint(tab.config).catchError((Object error) {
        log('Could not save request checkpoint', name: 'TabsBloc');
      }),
    );
  }

  Future<void> _onPrepareTabSave(
    PrepareTabSave event,
    Emitter<TabsState> emit,
  ) async {
    final current = state.findTab(event.tabId);
    final approval = event.approval;
    final panel = approval == null ? null : state.panels.byId(approval.panelId);
    if (current == null ||
        current.collectionNodeId != event.previousNodeId ||
        event.canLink?.call() == false ||
        (approval != null &&
            (panel == null ||
                !approval.matches(panel, openings: state.openings)))) {
      event.ready.complete(null);
      return;
    }
    final link = event.newLink;
    if (link == null) {
      event.ready.complete(current.config);
      return;
    }
    // An original in Trash can be restored later. Keep the copy's baseline,
    // revisions and local script approvals independent from that original.
    final config = event.previousNodeId == null
        ? current.config
        : current.config.withId(event.copyId ?? _uuid.v4());
    final linked = current.copyWith(
      config: config,
      collectionNodeId: link.nodeId,
      collectionName: link.name,
      playground: null,
    );
    emit(state.withTab(linked, relinking: true));
    event.ready.complete(config);
    await _persistEdit(current, linked);
  }

  Future<void> _onApplySmartPaste(
    ApplySmartPaste event,
    Emitter<TabsState> emit,
  ) async {
    // An edit can already be queued when the user confirms. Compare here,
    // before merging the prepared configuration into the live tab.
    if (state.activeDraft != event.target) {
      event.applied.complete(false);
      return;
    }
    final edited = state.activeTab!.copyWith(config: event.config);
    await _onUpdateTab(UpdateTab(edited), emit);
    event.applied.complete(true);
  }

  Future<void> _onUpdateTab(UpdateTab event, Emitter<TabsState> emit) async {
    final current = state.findTab(event.tab.tabId);
    if (current == null) return;
    final changed = current.config != event.tab.config;
    if (changed) _capture(current, editing: true);
    // A run owns its result even after completion. A field can echo an
    // unchanged config (e.g. typing a value before its key) using the very
    // same execution ID. That stale snapshot must never restart a finished
    // send, undo a cancel or move the response timeline.
    final preserveLiveResult =
        changed ||
        // A stale editor snapshot cannot revive the sample after a save.
        current.hasSampleBaseline != event.tab.hasSampleBaseline ||
        current.collectionName != event.tab.collectionName ||
        current.collectionNodeId != event.tab.collectionNodeId ||
        current.executionId != null ||
        event.tab.executionId != null ||
        current.viewedHistoryEntryId != event.tab.viewedHistoryEntryId;
    final edited = (preserveLiveResult ? current : event.tab).copyWith(
      config: event.tab.config,
      collectionNodeId: event.tab.collectionNodeId,
      collectionName: event.tab.collectionName,
      requestRevision: current.requestRevision,
      isPinned: current.isPinned,
      playground: event.tab.collectionNodeId == null
          ? current.playground
          : null,
    );
    if (current == edited) return;
    emit(state.withTab(edited));
    await _persistEdit(current, edited);
  }

  Future<void> _persistEdit(
    HttpRequestTabEntity current,
    HttpRequestTabEntity edited,
  ) async {
    if (current.playground != null && edited.playground == null) {
      // Save as new promotes a transient editor into its owning panel.
      final owner = state.panels.firstWhere(
        (p) => p.tabs.byId(edited.tabId) != null,
      );
      await _writes.putTab(edited);
      await _writes.putLivePanel(owner);
      return;
    }
    _writes.schedule(edited.tabId);
  }

  Future<void> _onDeleteTabRow(
    DeleteTabRow event,
    Emitter<TabsState> emit,
  ) async {
    if (event.removed.isCompleted) return;
    final tab = state.findTab(event.tabId);
    final deletion = tab == null || tab.config.id != event.requestId
        ? null
        : event.removeFrom(tab.config);
    event.removed.complete(deletion?.undo);
    if (deletion == null || tab == null) return;
    await _onUpdateTab(UpdateTab(tab.copyWith(config: deletion.config)), emit);
  }

  Future<void> _onEditTabInput(
    EditTabInput event,
    Emitter<TabsState> emit,
  ) async {
    final current = state.findTab(event.tabId);
    if (event is EditTabForm) {
      if (event.accepted?.isCompleted ?? false) return;
      final valid =
          current != null &&
          event.appliesTo(current, state.openings[event.tabId]);
      event.accepted?.complete(valid);
      if (!valid) return;
    }
    if (current == null) return;
    final before = current.config;
    final config = switch (event) {
      EditTabText(:final field, :final text) => switch (field) {
        TabTextField.url => before.copyWith(url: text),
        TabTextField.body => before.copyWith(body: text),
        TabTextField.graphqlVariables => before.copyWith(
          graphqlVariables: text,
        ),
        TabTextField.method => before.copyWith(method: text),
        TabTextField.bodyFilePath => before.copyWith(bodyFilePath: text),
      },
      EditTabKind(:final kind) => before.copyWith(kind: kind),
      EditTabBodyType(:final type) =>
        type == before.bodyType ? before : before.withBodyType(type),
      EditTabForm(:final fields) => before.copyWith(formFields: fields),
      EditTabRows() => event.applyTo(before),
      EditTabAuth(:final auth) => before.copyWith(auth: auth),
    };
    if (config == current.config) return;
    await _onUpdateTab(UpdateTab(current.copyWith(config: config)), emit);
  }

  /// A4 revert: swap the config back to the saved baseline, keep everything
  /// else (response, timeline, link). Persists via the normal debounce.
  void _onRevertTab(RevertTab event, Emitter<TabsState> emit) {
    final tab = state.findTab(event.target.tabId);
    final nodeId = tab?.collectionNodeId;
    if (tab == null ||
        nodeId == null ||
        openRevision(tab) != event.target ||
        event.readSaved(nodeId) != event.savedConfig) {
      event.accepted.complete(false);
      return;
    }
    _capture(tab);
    emit(state.withTab(tab.copyWith(config: event.savedConfig)));
    _writes.schedule(tab.tabId);
    event.accepted.complete(true);
  }

  Future<void> _onSendRequest(
    SendRequest event,
    Emitter<TabsState> emit,
  ) async {
    final tab = state.findTab(event.tabId);
    if (tab == null || tab.isSending) return;

    final tabId = tab.tabId;
    final config = tab.config;
    if (event.approvedConfig != null && event.approvedConfig != config) return;
    if (event.approvedDraft != null &&
        event.approvedDraft != state.activeDraft) {
      return;
    }
    _capture(tab);

    final run = TabRequestRun(
      event: event,
      requests: _requests,
      isDone: () => emit.isDone,
      apply: (edit) => _applyToTab(emit, tabId, edit),
      send: _sendRequestUseCase,
      execute: _executeRequestUseCase,
      timelinePreferences: _timelinePreferences,
    );
    await run.start(tab);
  }

  /// Time-travel: swap the displayed response to the chosen history entry
  /// without mutating the history. No-op if the tab or entry is gone.
  /// Tracks the viewed entry BY ID (`viewedHistoryEntryId`), not by response
  /// value — two history entries can hold value-equal responses (same
  /// status/body/headers/duration, trivial against localhost), and identity
  /// is what keeps the state emission from being suppressed and the timeline
  /// checkmark on the picked row.
  void _onViewResponseHistoryEntry(
    ViewResponseHistoryEntry event,
    Emitter<TabsState> emit,
  ) {
    final tab = state.findTab(event.tabId);
    if (tab == null || tab.isSending) return;
    final entry = tab.responseHistory.firstWhereOrNull(
      (e) => e.id == event.entryId,
    );
    if (entry == null) return;
    emit(
      state.withTab(
        tab.copyWith(
          response: entry.response,
          responseOrigin: entry.origin,
          viewedHistoryEntryId: entry.id == tab.responseHistory.first.id
              ? null
              : entry.id,
        ),
      ),
    );
  }

  /// Resolve [tabId] against the latest state and emit a new state with the
  /// transformed tab. No-op if the tab has been closed while the request ran.
  void _applyToTab(
    Emitter<TabsState> emit,
    String tabId,
    HttpRequestTabEntity Function(HttpRequestTabEntity live) transform,
  ) {
    final live = state.findTab(tabId);
    if (live == null) return;
    final updated = transform(live);
    emit(state.withTab(updated));
    // HTTP may finish before a post script. Flush must see the new result
    // immediately, even if the user closes the app while the script runs.
    if (!identical(updated.response, live.response) ||
        !identical(updated.responseHistory, live.responseHistory)) {
      _writes.schedule(tabId);
    }
  }

  void _onCancelRequest(CancelRequest event, Emitter<TabsState> emit) {
    if (state.findTab(event.tabId)?.isSending != true) return;
    _requests.cancel(event.tabId);
    _applyToTab(emit, event.tabId, _cancelledSnapshot);
  }

  // Reopening a tab closed during a send has the same visible outcome as
  // cancelling in place. Keep the last completed result and partial logs.
  HttpRequestTabEntity _cancelledSnapshot(HttpRequestTabEntity live) {
    final updated = live.runningPostScript
        ? finishPostResponse(live, _timelinePreferences?.call())
        : live;
    return updated.copyWith(
      isSending: false,
      scriptExecutionPhase: ScriptExecutionPhase.idle,
      scriptExecutionResult: ExecuteRequestResult(
        cancelled: true,
        response: live.scriptExecutionResult?.response,
        preRequest: live.scriptExecutionResult?.preRequest,
        postResponse: live.scriptExecutionResult?.postResponse,
        secretValues: live.scriptSecretValues,
      ),
    );
  }
}

/// Unlike an active visit, an open revision follows the tab across focus and
/// panel changes. Closing and reopening the exact same draft invalidates it.
extension OpenTabRevisions on TabsBloc {
  OpenTabRevision openRevision(HttpRequestTabEntity tab) => (
    tabId: tab.tabId,
    nodeId: tab.collectionNodeId,
    requestId: tab.config.id,
    revision: tab.requestRevision,
    opening: state.openings[tab.tabId],
  );
}

// Ordered snapshot for the keyboard switcher.
extension RecentTabs on TabsBloc {
  List<HttpRequestTabEntity> get recentTabs {
    final tabs = state.panels.expand((p) => p.tabs);
    final byId = {for (final t in tabs) t.tabId: t};
    return [
      for (final id in _recent.toList(growable: false).reversed)
        ?byId.remove(id),
      ...byId.values,
    ];
  }
}

class _SaveStatusChanged extends TabsEvent {
  const new(this.failed);
  final bool failed;
  @override
  List<Object?> get props => [failed];
}
