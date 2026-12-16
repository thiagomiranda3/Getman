// BLoC for request tabs, grouped into virtual-desktop "panels". Owns tab
// CRUD, panel CRUD, send/cancel, response time-travel history, and
// bounded JavaScript execution via ExecuteRequestUseCase.
//
// Gotchas:
// - Identity-addressed events (tabId), never index — only SetActiveIndex and
//   ReorderTabs are position-based; SetActiveIndex rejects an out-of-range
//   index so widgets can safely index tabs[activeIndex].
// - Mutations debounce a 10s save via _scheduleSave/_flushDirtyTabs; close()
//   cancels the timer, cancels in-flight requests, then flushes.
// - LoadTabs sanitizes isSending back to false — no real request survives a
//   restart.
// - Any non-NetworkFailure error in _onSendRequest still resets isSending —
//   a tab must never get stuck on SENDING.
// - Panels: always >=1 (RemovePanel on the last panel is rejected); a panel
//   may be empty (activeTabId == ''); there is NO auto-seed for an emptied
//   panel — don't reintroduce one.
// - In-flight sends and updates resolve the tab ACROSS all panels via
//   _findTab/_replaceTabAcrossPanels — a send started in a background panel
//   still lands correctly even after the active panel changes.
// - Persisting a panel AFTER any await must go through _persistLivePanel,
//   never _persistPanel with a pre-await snapshot: a concurrent handler
//   (SetActiveIndex/ReorderTabs persist immediately) may have written a newer
//   version of the panel while the first write was in flight, and the stale
//   snapshot would clobber it on disk (wrong active tab / lost reorder after
//   restart).
// - Keeps a narrowly-scoped `flutter/foundation.dart` import (justified
//   `// ignore: avoid_flutter_imports`) only for `compute`, since Isolate.run
//   is unsupported on web.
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
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/utils/perf_trace.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/tabs/domain/entities/execute_request_result.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/execute_request_use_case.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/request_manager.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:uuid/uuid.dart';

class TabsBloc extends Bloc<TabsEvent, TabsState> {
  TabsBloc({
    required this._repository,
    required this._sendRequestUseCase,
    this._executeRequestUseCase,
    this._journal,
  }) : super(const TabsState()) {
    on<LoadTabs>(_onLoadTabs);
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
    on<UpdateTab>(_onUpdateTab);
    on<RevertTab>(_onRevertTab);
    on<CloseOtherTabs>(_onCloseOtherTabs);
    on<CloseTabsToTheRight>(_onCloseTabsToTheRight);
    on<CloseTabsToTheLeft>(_onCloseTabsToTheLeft);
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

  final RequestManager _requests = RequestManager();

  /// Pure dirtiness check for CloseSavedTabs (same class the widgets read via
  /// RepositoryProvider — const, no state).
  static const TabDirtyChecker _dirtyChecker = TabDirtyChecker();

  /// Tabs edited since the last flush. The debounce timer persists only these
  /// (via `putTab`), never the whole list — full rewrites serialize every
  /// cached response body on the UI isolate (see persistence_limits.dart).
  final Set<String> _dirtyTabIds = {};
  Timer? _debounceTimer;
  static const Uuid _uuid = Uuid();

  static const _saveDebounce = Duration(seconds: 10);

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
  // Persistence flush, not a state-mutation entry point (emits nothing).
  // ignore: avoid_public_bloc_methods
  Future<void> flushPendingSaves() => _flushDirtyTabs();

  /// Push a just-closed tab (with its stored strip position). Dirty tabs
  /// closed via DISCARD arrive with their dirty content — pushed as-is; that
  /// is the point. isSending is sanitized: no request survives the close.
  void _pushClosedTab(
    HttpRequestTabEntity tab,
    String panelId,
    int stripIndex,
  ) {
    _lastEdit.remove(tab.tabId);
    if (tab.playground != null) return;
    _closedTabs.add((
      tab: tab.isSending ? tab.copyWith(isSending: false) : tab,
      panelId: panelId,
      stripIndex: stripIndex,
    ));
    if (_closedTabs.length > _closedTabsMax) {
      _closedTabs.removeAt(0);
    }
  }

  void _scheduleSave() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_saveDebounce, _flushDirtyTabs);
  }

  /// Persist every dirty tab still alive in [state] via `putTab`. Iterates a
  /// snapshot and removes each id just before its write: an edit landing
  /// mid-flush re-dirties the id (instead of being swallowed by a wholesale
  /// clear), and a failed write re-adds it so the next debounce retries.
  Future<void> _flushDirtyTabs() async {
    if (_dirtyTabIds.isEmpty) return;
    final pending = _dirtyTabIds.toList(growable: false);
    for (final id in pending) {
      _dirtyTabIds.remove(id);
      final tab = _findTab(id);
      if (tab == null || tab.playground != null) continue;
      try {
        await traceAsync('tabs.putTab', () => _repository.putTab(tab));
      } on PersistenceFailure catch (f) {
        _dirtyTabIds.add(id);
        log('Tab save failed: ${f.message}', name: 'TabsBloc');
      }
    }
  }

  /// Run a structural write (putTab/deleteTabs/putPanel/...). UI state is
  /// already emitted and must never be blocked or reverted by a failed write —
  /// failures are logged, matching the debounce path.
  Future<void> _guardWrite(Future<void> Function() write) async {
    try {
      await write();
    } on PersistenceFailure catch (f) {
      log('Tab save failed: ${f.message}', name: 'TabsBloc');
    }
  }

  // --- Panel helpers -------------------------------------------------------

  PanelEntity get _activePanel =>
      state.panels.byId(state.activePanelId) ?? state.panels.first;

  Iterable<HttpRequestTabEntity> get _allTabs =>
      state.panels.expand((p) => p.tabs);

  HttpRequestTabEntity? _findTab(String tabId) => _allTabs.byId(tabId);

  /// Recompute the derived active-panel view (tabs/activeIndex) from panels.
  TabsState _derive(
    List<PanelEntity> panels,
    String activePanelId, {
    bool? isLoading,
  }) {
    final active =
        panels.byId(activePanelId) ?? (panels.isNotEmpty ? panels.first : null);
    final tabs = active?.tabs ?? const <HttpRequestTabEntity>[];
    final idx = active == null
        ? 0
        : tabs.indexWhere((t) => t.tabId == active.activeTabId);
    // Selecting another tab replaces only the focused side. Closing or
    // moving either member collapses the split without closing its sibling.
    var left = state.splitLeftId;
    var right = state.splitRightId;
    if (left == null ||
        right == null ||
        tabs.byId(left) == null ||
        tabs.byId(right) == null) {
      left = right = null;
    } else if (active?.activeTabId != left && active?.activeTabId != right) {
      if (state.activePanel?.activeTabId == right) {
        right = active?.activeTabId;
      } else {
        left = active?.activeTabId;
      }
    }
    return TabsState(
      splitLeftId: left,
      splitRightId: right,
      panels: panels,
      activePanelId: active?.id ?? '',
      tabs: tabs,
      activeIndex: idx < 0 ? 0 : idx,
      isLoading: isLoading ?? state.isLoading,
    );
  }

  List<PanelEntity> _replacePanel(
    List<PanelEntity> panels,
    PanelEntity replacement,
  ) {
    final i = panels.indexWhere((p) => p.id == replacement.id);
    if (i == -1) return panels;
    final copy = [...panels];
    copy[i] = replacement;
    return copy;
  }

  /// Replace a tab wherever it lives (in-flight sends, update, time-travel —
  /// the owning panel may not be the active one).
  List<PanelEntity> _replaceTabAcrossPanels(HttpRequestTabEntity replacement) {
    return state.panels.map((p) {
      final i = p.tabs.indexWhere((t) => t.tabId == replacement.tabId);
      if (i == -1) return p;
      final tabs = [...p.tabs];
      tabs[i] = replacement;
      return p.copyWith(tabs: tabs);
    }).toList();
  }

  String _nextPanelName() => _nextPanelNameExcluding(null);

  /// Returns the first "Panel N" name not in use, optionally ignoring the panel
  /// with [excludeId] (used when a rename-to-empty wants to reclaim the panel's
  /// own slot — e.g. "Panel 1" renamed to "" resets to "Panel 1" rather than
  /// skipping to "Panel 2").
  String _nextPanelNameExcluding(String? excludeId) {
    final used = state.panels
        .where((p) => p.id != excludeId)
        .map((p) => p.name)
        .toSet();
    var n = 1;
    while (used.contains('Panel $n')) {
      n++;
    }
    return 'Panel $n';
  }

  Future<void> _persistPanel(PanelEntity panel) {
    if (!panel.tabs.any((t) => t.playground != null)) {
      return _guardWrite(() => _repository.putPanel(panel));
    }
    final tabs = panel.tabs.where((t) => t.playground == null).toList();
    final active = tabs.byId(panel.activeTabId) ?? tabs.firstOrNull;
    return _guardWrite(
      () => _repository.putPanel(
        panel.copyWith(tabs: tabs, activeTabId: active?.tabId ?? ''),
      ),
    );
  }

  /// Persist the LIVE version of [snapshot]'s panel, resolved from [state] at
  /// write time (falling back to [snapshot] if the panel vanished meanwhile).
  ///
  /// Required for any panel persist that runs AFTER an await: while the prior
  /// write was in flight (putTab can be slow — it serializes cached response
  /// bodies), a concurrent handler such as SetActiveIndex may have emitted AND
  /// persisted a newer version of the same panel; writing the pre-await
  /// snapshot afterwards would clobber it on disk.
  Future<void> _persistLivePanel(PanelEntity snapshot) =>
      _persistPanel(state.panels.byId(snapshot.id) ?? snapshot);

  Future<void> _persistPanelMeta() => _guardWrite(
    () => _repository.savePanelMeta(
      state.panels.map((p) => p.id).toList(),
      state.activePanelId,
    ),
  );

  @override
  Future<void> close() async {
    _debounceTimer?.cancel();
    _requests.cancelAll();
    await _flushDirtyTabs();
    for (final p in state.panels) {
      await _persistPanel(p);
    }
    await _persistPanelMeta();
    return super.close();
  }

  Future<void> _onLoadTabs(LoadTabs event, Emitter<TabsState> emit) async {
    emit(state.copyWith(isLoading: true));
    try {
      var panels = await _repository.getPanels();
      final storedActive = await _repository.getActivePanelId();

      if (panels.isEmpty) {
        // True first run: seed "Panel 1" with a working sample request.
        final tabId = _uuid.v4();
        final panelId = _uuid.v4();
        final seed = PanelEntity(
          id: panelId,
          name: 'Panel 1',
          tabs: [
            HttpRequestTabEntity(
              tabId: tabId,
              config: HttpRequestConfigEntity(
                id: tabId,
                url: 'https://httpbin.org/get',
              ),
            ),
          ],
          activeTabId: tabId,
        );
        emit(_derive([seed], panelId, isLoading: false));
        await _guardWrite(() => _repository.putTab(seed.tabs.first));
        await _persistPanel(seed);
        await _persistPanelMeta();
        return;
      }

      // Sanitize transient flags. Panels may be empty (a workspace the user
      // closed every tab in) — they round-trip empty, never re-seeded.
      panels = panels
          .map(
            (p) => p.copyWith(
              tabs:
                  [
                        ...p.tabs.where((t) => t.isPinned),
                        ...p.tabs.where((t) => !t.isPinned),
                      ]
                      .map(
                        (t) => t.isSending ? t.copyWith(isSending: false) : t,
                      )
                      .toList(),
            ),
          )
          .toList();

      final activeId =
          (storedActive != null && panels.byId(storedActive) != null)
          ? storedActive
          : panels.first.id;
      emit(_derive(panels, activeId, isLoading: false));

      // If meta was absent, we just migrated from the legacy layout — persist
      // the assembled panels so the next launch reads from the panels box.
      if (storedActive == null) {
        for (final p in panels) {
          await _persistPanel(p);
        }
        await _persistPanelMeta();
      }
    } on PersistenceFailure catch (f) {
      log('LoadTabs failed: ${f.message}', name: 'TabsBloc');
      emit(state.copyWith(isLoading: false));
    }
  }

  Future<void> _onAddTab(AddTab event, Emitter<TabsState> emit) async {
    if (state.panels.isEmpty) return;
    // Global dedup: if a tab for this node is already open in any panel, switch
    // to it instead of opening a duplicate.
    if (event.collectionNodeId != null) {
      for (final p in state.panels) {
        final existing = p.tabs.firstWhereOrNull(
          (t) => t.collectionNodeId == event.collectionNodeId,
        );
        if (existing != null) {
          final updated = p.copyWith(activeTabId: existing.tabId);
          emit(_derive(_replacePanel(state.panels, updated), p.id));
          await _persistPanel(updated);
          await _persistPanelMeta();
          return;
        }
      }
    }

    final newTab = HttpRequestTabEntity(
      tabId: _uuid.v4(),
      config: event.config ?? HttpRequestConfigEntity(id: _uuid.v4()),
      collectionNodeId: event.collectionNodeId,
      collectionName: event.collectionName,
      response: event.response,
    );
    final active = _activePanel;
    final updated = active.copyWith(
      tabs: [...active.tabs, newTab],
      activeTabId: newTab.tabId,
    );
    emit(_derive(_replacePanel(state.panels, updated), state.activePanelId));
    await _guardWrite(() => _repository.putTab(newTab));
    await _persistLivePanel(updated);
  }

  Future<void> _onActivateTab(
    ActivateTab event,
    Emitter<TabsState> emit,
  ) async {
    final panel = state.panels.firstWhereOrNull(
      (p) => p.tabs.byId(event.tabId) != null,
    );
    if (panel == null ||
        (panel.id == state.activePanelId && panel.activeTabId == event.tabId)) {
      return;
    }
    final updated = panel.copyWith(activeTabId: event.tabId);
    final switched = panel.id != state.activePanelId;
    emit(_derive(_replacePanel(state.panels, updated), panel.id));
    await _persistPanel(updated);
    if (switched) await _persistPanelMeta();
  }

  void _onSplit(SetSplitView event, Emitter<TabsState> emit) {
    final id = event.tabId;
    if (id == null) {
      emit(state.copyWith(clearSplit: true));
      return;
    }
    if (state.tabs.length < 2 || state.tabs.byId(id) == null) return;
    final active = state.tabs[state.activeIndex].tabId;
    final right = active == id
        ? state.tabs[(state.activeIndex + 1) % state.tabs.length].tabId
        : id;
    emit(state.copyWith(splitLeftId: active, splitRightId: right));
  }

  int _pinCount(List<HttpRequestTabEntity> tabs) =>
      tabs.takeWhile((tab) => tab.isPinned).length;

  Future<void> _onTogglePin(ToggleTabPin event, Emitter<TabsState> emit) async {
    final panel = state.panels.firstWhereOrNull(
      (p) => p.tabs.byId(event.tabId) != null,
    );
    if (panel == null) return;
    final tabs = [...panel.tabs];
    final old = tabs.removeAt(tabs.indexWhere((t) => t.tabId == event.tabId));
    final tab = old.copyWith(isPinned: !old.isPinned);
    tabs.insert(_pinCount(tabs), tab);
    final updated = panel.copyWith(tabs: tabs);
    emit(_derive(_replacePanel(state.panels, updated), state.activePanelId));
    if (tab.playground == null) {
      await _guardWrite(() => _repository.putTab(tab));
    }
    await _persistLivePanel(updated);
  }

  Future<void> _onRemoveTab(RemoveTab event, Emitter<TabsState> emit) async {
    final owner = state.panels.firstWhereOrNull(
      (p) => p.tabs.any((t) => t.tabId == event.tabId),
    );
    if (owner == null) return;
    _requests.cancelAndFinish(event.tabId);

    final removedIdx = owner.tabs.indexWhere((t) => t.tabId == event.tabId);
    _pushClosedTab(owner.tabs[removedIdx], owner.id, removedIdx);
    final remaining = [...owner.tabs]..removeAt(removedIdx);
    var updated = owner.copyWith(tabs: remaining);
    // Re-point activeTabId only when the closed tab was active. An emptied
    // panel resets it to '' (the panel shows the "NO OPEN TABS" placeholder).
    if (owner.activeTabId == event.tabId) {
      updated = updated.copyWith(
        activeTabId: remaining.isEmpty
            ? ''
            : remaining[removedIdx.clamp(0, remaining.length - 1)].tabId,
      );
    }

    emit(_derive(_replacePanel(state.panels, updated), state.activePanelId));
    _dirtyTabIds.remove(event.tabId);
    await _guardWrite(() => _repository.deleteTabs([event.tabId]));
    await _persistLivePanel(updated);
  }

  Future<void> _onSetActiveIndex(
    SetActiveIndex event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.isEmpty) return;
    final active = _activePanel;
    if (event.index < 0 || event.index >= active.tabs.length) return;
    final updated = active.copyWith(
      activeTabId: active.tabs[event.index].tabId,
    );
    emit(_derive(_replacePanel(state.panels, updated), state.activePanelId));
    await _persistPanel(updated);
  }

  /// Reorders within the panel the drag's indices were captured against.
  ///
  /// When the event carries a [ReorderTabs.panelId], the reorder applies to
  /// THAT panel — resolved by id — even if the user switched the active panel
  /// mid-drag (Cmd+Shift+], Cmd+Shift+T reopen). That is the safe semantic:
  /// the indices stay valid for the strip they were captured on, so applying
  /// them there does exactly what the drop visually promised, whereas
  /// applying them to the now-active panel would silently reorder the wrong
  /// panel's tabs (and persist it). A no-op only when the named panel has
  /// vanished — then the indices point at nothing. Null panelId keeps the
  /// legacy active-panel targeting for dispatch sites that can't race a
  /// panel switch.
  Future<void> _onReorderTabs(
    ReorderTabs event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.isEmpty) return;
    final panelId = event.panelId;
    final target = panelId == null ? _activePanel : state.panels.byId(panelId);
    if (target == null) return;
    final tabs = [...target.tabs];
    // A reorder enqueued behind a concurrent shrink (e.g. CLOSE OTHERS) can
    // carry stale indices; bail rather than RangeError. Both indices use
    // after-removal semantics (onReorderItem already adjusted newIndex), so on
    // the post-removal list the valid insert range is 0..length-1.
    if (event.oldIndex < 0 || event.oldIndex >= tabs.length) return;
    if (event.newIndex < 0 || event.newIndex >= tabs.length) return;
    // newIndex is already adjusted for the removed item by the source
    // ReorderableListView.onReorderItem callback — no manual decrement.
    final item = tabs.removeAt(event.oldIndex);
    final boundary = _pinCount(tabs);
    tabs.insert(
      item.isPinned
          ? event.newIndex.clamp(0, boundary)
          : event.newIndex.clamp(boundary, tabs.length),
      item,
    );
    final updated = target.copyWith(tabs: tabs);
    emit(_derive(_replacePanel(state.panels, updated), state.activePanelId));
    await _persistPanel(updated);
  }

  final _recent = <String>[];
  @override
  void onChange(Change<TabsState> change) {
    super.onChange(change);
    final next = change.nextState;
    final id = next.activePanel?.activeTabId;
    if (id == null ||
        id.isEmpty ||
        (_recent.firstOrNull == id &&
            next.panels.length == state.panels.length &&
            next.tabs.length == state.tabs.length)) {
      return;
    }
    final live = next.panels.expand((p) => p.tabs).map((t) => t.tabId).toSet();
    _recent
      ..removeWhere((k) => k == id || !live.contains(k))
      ..insert(0, id);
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

  void _onRestoreRevision(RestoreRevision event, Emitter<TabsState> emit) {
    final tab = _findTab(event.tabId);
    if (tab == null || tab.config.id != event.config.id || tab.isSending) {
      return;
    }
    _capture(tab);
    emit(
      _derive(
        _replaceTabAcrossPanels(tab.copyWith(config: event.config)),
        state.activePanelId,
      ),
    );
    _markResponseDirty(tab.tabId);
  }

  void _onStartPlayground(StartPlayground event, Emitter<TabsState> emit) {
    final original = _findTab(event.tabId);
    if (original == null ||
        original.playground != null && event.pageUrl == null) {
      return;
    }
    final active = _activePanel;
    final config = requestOnly(original.config).withId(_uuid.v4());
    final scratch = HttpRequestTabEntity(
      tabId: event.createdTabId ?? _uuid.v4(),
      config: event.pageUrl == null
          ? config
          : config.copyWith(url: event.pageUrl, disabledParams: const []),
      playground:
          original.playground ??
          (tabId: original.tabId, nodeId: original.collectionNodeId),
    );
    final updated = active.copyWith(
      tabs: [...active.tabs, scratch],
      activeTabId: scratch.tabId,
    );
    emit(_derive(_replacePanel(state.panels, updated), state.activePanelId));
  }

  Future<void> _onApplyPlayground(
    ApplyPlayground event,
    Emitter<TabsState> emit,
  ) async {
    final scratch = _findTab(event.tabId);
    final source = scratch?.playground;
    if (scratch == null || source == null || scratch.isSending) return;
    final original = _findTab(source.tabId);
    if (original == null || original.isSending) return;
    _onRestoreRevision(
      RestoreRevision(
        original.tabId,
        event.parts == null
            ? scratch.config.withId(original.config.id)
            : mergeRequest(original.config, scratch.config, event.parts!),
      ),
      emit,
    );
    await _onRemoveTab(RemoveTab(scratch.tabId), emit);
    if (!emit.isDone) await _onActivateTab(ActivateTab(original.tabId), emit);
  }

  Future<void> _onUpdateTab(UpdateTab event, Emitter<TabsState> emit) async {
    final current = _findTab(event.tab.tabId);
    if (current == null) return;
    if (current.config != event.tab.config) _capture(current, editing: true);
    // A delayed editor event must not undo structural changes.
    final edited = event.tab.copyWith(
      isPinned: current.isPinned,
      playground: event.tab.collectionNodeId == null
          ? current.playground
          : null,
    );
    emit(_derive(_replaceTabAcrossPanels(edited), state.activePanelId));
    if (current.playground != null && edited.playground == null) {
      // Save as new promotes a transient editor into its owning panel.
      final owner = state.panels.firstWhere(
        (p) => p.tabs.byId(edited.tabId) != null,
      );
      await _guardWrite(() => _repository.putTab(edited));
      await _persistLivePanel(owner);
      return;
    }
    _dirtyTabIds.add(event.tab.tabId);
    _scheduleSave();
  }

  /// A4 revert: swap the config back to the saved baseline, keep everything
  /// else (response, timeline, link). Persists via the normal debounce.
  void _onRevertTab(RevertTab event, Emitter<TabsState> emit) {
    final tab = _findTab(event.tabId);
    if (tab == null || tab.collectionNodeId == null) return;
    _capture(tab);
    emit(
      _derive(
        _replaceTabAcrossPanels(tab.copyWith(config: event.savedConfig)),
        state.activePanelId,
      ),
    );
    _dirtyTabIds.add(event.tabId);
    _scheduleSave();
  }

  Future<void> _onCloseOtherTabs(
    CloseOtherTabs event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.isEmpty) return;
    final active = _activePanel;
    if (active.tabs.length <= 1) return;
    final keep = active.tabs.byId(event.tabId);
    if (keep == null) return;
    final removedIds = <String>[];
    for (var i = 0; i < active.tabs.length; i++) {
      final t = active.tabs[i];
      if (t.isPinned || t.tabId == event.tabId) continue;
      _pushClosedTab(t, active.id, i);
      _requests.cancelAndFinish(t.tabId);
      removedIds.add(t.tabId);
    }
    final updated = active.copyWith(
      tabs: active.tabs
          .where((t) => t.isPinned || t.tabId == keep.tabId)
          .toList(),
      activeTabId: keep.tabId,
    );
    emit(_derive(_replacePanel(state.panels, updated), state.activePanelId));
    _dirtyTabIds.removeAll(removedIds);
    await _guardWrite(() => _repository.deleteTabs(removedIds));
    await _persistLivePanel(updated);
  }

  Future<void> _onCloseTabsToTheRight(
    CloseTabsToTheRight event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.isEmpty) return;
    final active = _activePanel;
    final index = active.tabs.indexWhere((t) => t.tabId == event.tabId);
    if (index == -1 || index >= active.tabs.length - 1) return;
    final kept = active.tabs.sublist(0, index + 1);
    final removedIds = <String>[];
    for (var i = index + 1; i < active.tabs.length; i++) {
      final t = active.tabs[i];
      if (t.isPinned) {
        kept.add(t);
        continue;
      }
      _pushClosedTab(t, active.id, i);
      _requests.cancelAndFinish(t.tabId);
      removedIds.add(t.tabId);
    }
    final activeKept = kept.any((t) => t.tabId == active.activeTabId);
    final updated = active.copyWith(
      tabs: kept,
      activeTabId: activeKept ? active.activeTabId : kept.last.tabId,
    );
    emit(_derive(_replacePanel(state.panels, updated), state.activePanelId));
    _dirtyTabIds.removeAll(removedIds);
    await _guardWrite(() => _repository.deleteTabs(removedIds));
    await _persistLivePanel(updated);
  }

  Future<void> _onCloseTabsToTheLeft(
    CloseTabsToTheLeft event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.isEmpty) return;
    final active = _activePanel;
    final index = active.tabs.indexWhere((t) => t.tabId == event.tabId);
    if (index <= 0) return;
    final kept = <HttpRequestTabEntity>[];
    final removedIds = <String>[];
    for (var i = 0; i < index; i++) {
      final t = active.tabs[i];
      if (t.isPinned) {
        kept.add(t);
        continue;
      }
      _pushClosedTab(t, active.id, i);
      _requests.cancelAndFinish(t.tabId);
      removedIds.add(t.tabId);
    }
    kept.addAll(active.tabs.skip(index));
    final activeKept = kept.any((t) => t.tabId == active.activeTabId);
    final updated = active.copyWith(
      tabs: kept,
      activeTabId: activeKept ? active.activeTabId : event.tabId,
    );
    emit(_derive(_replacePanel(state.panels, updated), state.activePanelId));
    _dirtyTabIds.removeAll(removedIds);
    await _guardWrite(() => _repository.deleteTabs(removedIds));
    await _persistLivePanel(updated);
  }

  /// "CLOSE SAVED TABS": close every non-dirty tab of the panel, in one pass,
  /// pushing each onto the reopen stack with its visual index. Dirty tabs are
  /// untouched; if the active tab closes, the first kept tab takes over.
  Future<void> _onCloseSavedTabs(
    CloseSavedTabs event,
    Emitter<TabsState> emit,
  ) async {
    final panel = state.panels.byId(event.panelId);
    if (panel == null || panel.tabs.isEmpty) return;

    final kept = <HttpRequestTabEntity>[];
    final removedIds = <String>[];
    for (var i = 0; i < panel.tabs.length; i++) {
      final t = panel.tabs[i];
      if (t.isPinned ||
          _dirtyChecker(tab: t, savedConfigs: event.savedConfigs)) {
        kept.add(t);
        continue;
      }
      _pushClosedTab(t, panel.id, i);
      _requests.cancelAndFinish(t.tabId);
      removedIds.add(t.tabId);
    }
    if (removedIds.isEmpty) return;

    final activeKept = kept.any((t) => t.tabId == panel.activeTabId);
    final updated = panel.copyWith(
      tabs: kept,
      activeTabId: kept.isEmpty
          ? ''
          : (activeKept ? panel.activeTabId : kept.first.tabId),
    );
    emit(_derive(_replacePanel(state.panels, updated), state.activePanelId));
    _dirtyTabIds.removeAll(removedIds);
    await _guardWrite(() => _repository.deleteTabs(removedIds));
    await _persistLivePanel(updated);
  }

  Future<void> _onDuplicateTab(
    DuplicateTab event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.isEmpty) return;
    final active = _activePanel;
    final index = active.tabs.indexWhere((t) => t.tabId == event.tabId);
    if (index == -1) return;
    // A fresh config id too: local script approvals are keyed by config id, so
    // a
    // duplicate sharing the original's id would silently alias its rules
    // (editing/deleting one would affect both).
    final dup = HttpRequestTabEntity(
      tabId: _uuid.v4(),
      config: active.tabs[index].config.withId(_uuid.v4()),
    );
    final tabs = [...active.tabs]
      ..insert(
        (index + 1).clamp(_pinCount(active.tabs), active.tabs.length),
        dup,
      );
    final updated = active.copyWith(tabs: tabs, activeTabId: dup.tabId);
    emit(_derive(_replacePanel(state.panels, updated), state.activePanelId));
    await _guardWrite(() => _repository.putTab(dup));
    await _persistLivePanel(updated);
  }

  /// Pop the reopen stack: restore into the original panel if it still
  /// exists, else the active panel; clamp the stored index; make it the
  /// active tab AND activate the owning panel (a reopen the user can't see
  /// isn't a reopen). Linked-node dedup mirrors _onAddTab. Empty stack is a
  /// bloc no-op — the dispatcher (MainScreen action / menu enablement)
  /// handles the "Nothing to reopen" surface; no Flutter imports here.
  Future<void> _onReopenClosedTab(
    ReopenClosedTab event,
    Emitter<TabsState> emit,
  ) async {
    if (_closedTabs.isEmpty || state.panels.isEmpty) return;
    final record = _closedTabs.removeLast();

    final nodeId = record.tab.collectionNodeId;
    if (nodeId != null) {
      for (final p in state.panels) {
        final existing = p.tabs.firstWhereOrNull(
          (t) => t.collectionNodeId == nodeId,
        );
        // FIX I5: only dedup-activate when the popped snapshot's config
        // still matches the node's currently-open tab. A mismatch means the
        // snapshot was a DISCARDed dirty edit (the feature's entire point) —
        // just activating the existing (now-different) tab would silently
        // drop that content with no way to recover it, so fall through to
        // the normal restore-as-a-new-tab path below instead.
        if (existing != null && existing.config == record.tab.config) {
          final updated = p.copyWith(activeTabId: existing.tabId);
          emit(_derive(_replacePanel(state.panels, updated), p.id));
          await _persistPanel(updated);
          await _persistPanelMeta();
          return;
        }
      }
    }

    final target = state.panels.byId(record.panelId) ?? _activePanel;
    final boundary = _pinCount(target.tabs);
    final index = record.tab.isPinned
        ? record.stripIndex.clamp(0, boundary)
        : record.stripIndex.clamp(boundary, target.tabs.length);
    final tabs = [...target.tabs]..insert(index, record.tab);
    final updated = target.copyWith(tabs: tabs, activeTabId: record.tab.tabId);
    emit(_derive(_replacePanel(state.panels, updated), updated.id));
    await _guardWrite(() => _repository.putTab(record.tab));
    await _persistLivePanel(updated);
    await _persistPanelMeta();
  }

  Future<void> _onSendRequest(
    SendRequest event,
    Emitter<TabsState> emit,
  ) async {
    final tab = _findTab(event.tabId);
    if (tab == null || tab.isSending) return;

    final tabId = tab.tabId;
    final config = tab.config;
    if (event.approvedConfig != null && event.approvedConfig != config) return;
    _capture(tab);
    final handle = _requests.start(tabId);
    final executionId = _uuid.v4();

    // Clear the previous run's rule results when a new send starts.
    emit(
      _derive(
        _replaceTabAcrossPanels(
          tab.copyWith(
            isSending: true,
            inspection: null,
            networkFailure: null,
            executionId: executionId,
            scriptExecutionResult: null,
            scriptSecretValues: const {},
            scriptExecutionPhase: ScriptExecutionPhase.preRequest,
          ),
        ),
        state.activePanelId,
      ),
    );

    try {
      final execute = _executeRequestUseCase;
      if (execute != null) {
        final result = await execute(
          executionId: executionId,
          tabId: tabId,
          recordHistory: tab.playground == null,
          config: config,
          variables:
              event.variables ??
              ScriptVariableSnapshot(environmentVariables: event.envVars),
          cancellation: _requests.cancellationFor(tabId),
          cancelHandle: handle,
          onProgress: (progress) {
            if (!emit.isDone &&
                _requests.isCurrent(tabId, handle) &&
                !handle.isCancelled) {
              _applyToTab(
                emit,
                tabId,
                (live) => live.copyWith(
                  scriptExecutionResult: progress,
                  scriptSecretValues: progress.secretValues,
                ),
              );
            }
          },
          onPhase: (phase) {
            if (!emit.isDone &&
                _requests.isCurrent(tabId, handle) &&
                !handle.isCancelled) {
              _applyToTab(
                emit,
                tabId,
                (live) => live.copyWith(scriptExecutionPhase: phase),
              );
            }
          },
        );
        if (emit.isDone ||
            !_requests.isCurrent(tabId, handle) ||
            handle.isCancelled) {
          return;
        }
        _applyToTab(emit, tabId, (live) {
          final updated = result.response == null
              ? live
              : _recordResponse(
                  live,
                  result.response!,
                  event.responseHistoryLimit,
                  saveLarge: event.saveLargeResponsesInHistory,
                );
          return updated.copyWith(
            isSending: false,
            scriptExecutionPhase: ScriptExecutionPhase.idle,
            scriptExecutionResult: result,
            inspection: handle.inspection,
            scriptSecretValues: result.secretValues,
          );
        });
        if (result.response != null) _markResponseDirty(tabId);
        return;
      }
      if (config.scripts.hasEnabledScripts) {
        throw StateError('Script pipeline is unavailable');
      }
      final response = await _sendRequestUseCase(
        config: config,
        canRecordHistory: tab.playground == null ? null : () => false,
        envVars: event.envVars,
        cancelHandle: handle,
      );
      if (emit.isDone || !_requests.isCurrent(tabId, handle)) return;
      _applyToTab(
        emit,
        tabId,
        (live) => _recordResponse(
          live.copyWith(inspection: handle.inspection),
          response,
          event.responseHistoryLimit,
          saveLarge: event.saveLargeResponsesInHistory,
        ),
      );
      _markResponseDirty(tabId);
    } on NetworkFailure catch (f) {
      if (emit.isDone || !_requests.isCurrent(tabId, handle)) return;

      if (f.type == NetworkFailureType.cancelled) {
        _applyToTab(
          emit,
          tabId,
          (live) => live.copyWith(
            isSending: false,
            scriptExecutionPhase: ScriptExecutionPhase.idle,
          ),
        );
        return;
      }

      final errorResponse = HttpResponseEntity(
        statusCode: f.statusCode ?? 0,
        body: f.message,
        headers: const {},
        durationMs: 0,
      );
      _applyToTab(
        emit,
        tabId,
        (live) => _recordResponse(
          live.copyWith(inspection: handle.inspection, networkFailure: f.type),
          errorResponse,
          event.responseHistoryLimit,
          saveLarge: event.saveLargeResponsesInHistory,
        ),
      );
      _markResponseDirty(tabId);
    } on Object catch (e) {
      // Anything unexpected must still release the tab — otherwise it is
      // stuck on "SENDING" with no way to retry or cancel.
      if (emit.isDone || !_requests.isCurrent(tabId, handle)) return;
      log('SendRequest failed unexpectedly: $e', name: 'TabsBloc');
      _applyToTab(
        emit,
        tabId,
        (live) => live.copyWith(
          isSending: false,
          scriptExecutionPhase: ScriptExecutionPhase.idle,
        ),
      );
    } finally {
      // A newer send can start while the previous script finishes.
      // Never remove that newer run's cancel handle from an older handler.
      _requests.finish(tabId, handle: handle);
    }
  }

  /// Sets [response] as the tab's displayed response and prepends it to the
  /// time-travel history (newest-first), trimmed to [limit]. A [limit] of 0
  /// disables history (clears any accumulated entries). When [saveLarge] is
  /// false, a *superseded* entry is downgraded to the metadata-only
  /// placeholder when it is large — a body over the large-viewer threshold OR
  /// a media/binary response carrying [HttpResponseEntity.bodyBytes] (those
  /// have a short placeholder body but hold up to 50 MiB of bytes, which the
  /// downgrade nulls out so re-sends don't pin one buffer per entry). The
  /// newest entry always keeps its full body and bytes — it is what "Latest"
  /// in the timeline restores after time-travelling, so a placeholder there
  /// would lose the displayed body. On-disk capping at 1 MiB happens at the
  /// persistence boundary. Recording a new response also resets
  /// [HttpRequestTabEntity.viewedHistoryEntryId] — the tab is viewing the
  /// latest response again.
  HttpRequestTabEntity _recordResponse(
    HttpRequestTabEntity live,
    HttpResponseEntity response,
    int limit, {
    required bool saveLarge,
  }) {
    if (limit <= 0) {
      return live.copyWith(
        isSending: false,
        scriptExecutionPhase: ScriptExecutionPhase.idle,
        response: response,
        responseHistory: const [],
        viewedHistoryEntryId: null,
      );
    }
    final entry = ResponseHistoryEntry(
      id: _uuid.v4(),
      response: response,
      capturedAt: DateTime.now().millisecondsSinceEpoch,
    );
    Iterable<ResponseHistoryEntry> older = live.responseHistory;
    if (!saveLarge) {
      older = older.map((e) {
        final r = e.response;
        final isLarge =
            r.body.length > kLargeResponseViewerChars || r.bodyBytes != null;
        return isLarge
            ? e.copyWith(
                response: r.copyWithBody(
                  kHistoryBodyNotKeptPlaceholder,
                  keepBytes: false,
                ),
              )
            : e;
      });
    }
    final history = [entry, ...older];
    return live.copyWith(
      isSending: false,
      scriptExecutionPhase: ScriptExecutionPhase.idle,
      response: response,
      responseHistory: history.length > limit
          ? history.sublist(0, limit)
          : history,
      viewedHistoryEntryId: null,
    );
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
    final tab = _findTab(event.tabId);
    if (tab == null) return;
    final entry = tab.responseHistory.firstWhereOrNull(
      (e) => e.id == event.entryId,
    );
    if (entry == null) return;
    emit(
      _derive(
        _replaceTabAcrossPanels(
          tab.copyWith(
            response: entry.response,
            viewedHistoryEntryId: entry.id,
          ),
        ),
        state.activePanelId,
      ),
    );
    _markResponseDirty(event.tabId);
  }

  /// Schedule a debounced persist for the tab that just received a response
  /// (or error response) so cached responses survive a restart. No-op when the
  /// tab was closed while the request ran.
  void _markResponseDirty(String tabId) {
    if (_findTab(tabId) == null) return;
    _dirtyTabIds.add(tabId);
    _scheduleSave();
  }

  /// Resolve [tabId] against the latest state and emit a new state with the
  /// transformed tab. No-op if the tab has been closed while the request ran.
  void _applyToTab(
    Emitter<TabsState> emit,
    String tabId,
    HttpRequestTabEntity Function(HttpRequestTabEntity live) transform,
  ) {
    final live = _findTab(tabId);
    if (live == null) return;
    emit(
      _derive(_replaceTabAcrossPanels(transform(live)), state.activePanelId),
    );
  }

  void _onCancelRequest(CancelRequest event, Emitter<TabsState> emit) {
    _requests.cancel(event.tabId);
    _applyToTab(
      emit,
      event.tabId,
      (live) => live.copyWith(
        isSending: false,
        scriptExecutionPhase: ScriptExecutionPhase.idle,
        scriptExecutionResult: ExecuteRequestResult(
          cancelled: true,
          response: live.scriptExecutionResult?.response,
          preRequest: live.scriptExecutionResult?.preRequest,
          postResponse: live.scriptExecutionResult?.postResponse,
          secretValues: live.scriptSecretValues,
        ),
      ),
    );
  }

  Future<void> _onAddPanel(AddPanel event, Emitter<TabsState> emit) async {
    final panelId = _uuid.v4();
    // A new panel starts empty (no seeded tab) — it shows the "NO OPEN TABS"
    // placeholder until the user adds a request.
    final panel = PanelEntity(
      id: panelId,
      name: event.name ?? _nextPanelName(),
      tabs: const [],
      activeTabId: '',
    );
    emit(_derive([...state.panels, panel], panelId));
    await _persistPanel(panel);
    await _persistPanelMeta();
  }

  Future<void> _onRemovePanel(
    RemovePanel event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.length <= 1) return;
    final idx = state.panels.indexWhere((p) => p.id == event.panelId);
    if (idx == -1) return;
    final removed = state.panels[idx];
    for (var i = 0; i < removed.tabs.length; i++) {
      final t = removed.tabs[i];
      _pushClosedTab(t, removed.id, i); // visual order
      _requests.cancelAndFinish(t.tabId);
      _dirtyTabIds.remove(t.tabId);
    }
    final newPanels = [...state.panels]..removeAt(idx);
    var activeId = state.activePanelId;
    if (activeId == event.panelId) {
      activeId = newPanels[(idx - 1).clamp(0, newPanels.length - 1)].id;
    }
    emit(_derive(newPanels, activeId));
    await _guardWrite(
      () => _repository.deleteTabs(removed.tabs.map((t) => t.tabId).toList()),
    );
    await _guardWrite(() => _repository.deletePanels([event.panelId]));
    await _persistPanelMeta();
  }

  Future<void> _onRenamePanel(
    RenamePanel event,
    Emitter<TabsState> emit,
  ) async {
    final panel = state.panels.byId(event.panelId);
    if (panel == null) return;
    final trimmed = event.name.trim();
    // When the name is blanked, reset to a "Panel N" auto-name. Exclude the
    // panel being renamed from the used-names set so it can reclaim its own
    // slot (e.g. renaming "Panel 1" to "" resets back to "Panel 1").
    final name = trimmed.isEmpty
        ? _nextPanelNameExcluding(event.panelId)
        : trimmed;
    final updated = panel.copyWith(name: name);
    emit(_derive(_replacePanel(state.panels, updated), state.activePanelId));
    await _persistPanel(updated);
  }

  Future<void> _onSetActivePanel(
    SetActivePanel event,
    Emitter<TabsState> emit,
  ) async {
    if (state.panels.byId(event.panelId) == null) return;
    if (event.panelId == state.activePanelId) return;
    emit(_derive(state.panels, event.panelId));
    await _persistPanelMeta();
  }

  Future<void> _onReorderPanels(
    ReorderPanels event,
    Emitter<TabsState> emit,
  ) async {
    final panels = [...state.panels];
    // A reorder enqueued behind a concurrent RemovePanel can carry stale
    // indices; bail rather than RangeError. after-removal semantics: on the
    // post-removal list the valid insert range is 0..length-1.
    if (event.oldIndex < 0 || event.oldIndex >= panels.length) return;
    if (event.newIndex < 0 || event.newIndex >= panels.length) return;
    // newIndex is already adjusted for the removed item by the source
    // ReorderableListView.onReorderItem callback — no manual decrement.
    final item = panels.removeAt(event.oldIndex);
    panels.insert(event.newIndex, item);
    emit(_derive(panels, state.activePanelId));
    await _persistPanelMeta();
  }

  /// Removes [tabId] from its owning panel, fixing the panel's active tab.
  /// The source may empty out (it is left empty, not re-seeded). Returns
  /// (updatedSource, movedTab) or null if the tab isn't found. Persistence of
  /// the source is the caller's job.
  ({PanelEntity source, HttpRequestTabEntity tab})? _detachTab(String tabId) {
    final source = state.panels.firstWhereOrNull(
      (p) => p.tabs.any((t) => t.tabId == tabId),
    );
    if (source == null) return null;
    final removedIdx = source.tabs.indexWhere((t) => t.tabId == tabId);
    final tab = source.tabs[removedIdx];
    final remaining = [...source.tabs]..removeAt(removedIdx);
    var updated = source.copyWith(tabs: remaining);
    if (source.activeTabId == tabId) {
      updated = updated.copyWith(
        activeTabId: remaining.isEmpty
            ? ''
            : remaining[removedIdx.clamp(0, remaining.length - 1)].tabId,
      );
    }
    return (source: updated, tab: tab);
  }

  Future<void> _onMoveTabToPanel(
    MoveTabToPanel event,
    Emitter<TabsState> emit,
  ) async {
    final target = state.panels.byId(event.targetPanelId);
    if (target == null) return;
    final owner = state.panels.firstWhereOrNull(
      (p) => p.tabs.any((t) => t.tabId == event.tabId),
    );
    if (owner == null || owner.id == target.id) return;

    final detached = _detachTab(event.tabId);
    if (detached == null) return;
    final updatedTarget = target.copyWith(
      tabs: [...target.tabs]
        ..insert(
          detached.tab.isPinned ? _pinCount(target.tabs) : target.tabs.length,
          detached.tab,
        ),
      // A previously-empty target has activeTabId '' — the arriving tab
      // becomes its active one (invariant: non-empty panels name an active
      // tab).
      activeTabId: target.tabs.isEmpty
          ? detached.tab.tabId
          : target.activeTabId,
    );

    var panels = _replacePanel(state.panels, detached.source);
    panels = _replacePanel(panels, updatedTarget);
    emit(_derive(panels, state.activePanelId)); // stay on current panel
    // Target first: if the app dies between the two writes, the tab shows up
    // in both panels (a visible but recoverable duplicate) instead of in
    // neither (orphaned in the tabs box, never rendered again).
    await _persistPanel(updatedTarget);
    await _persistLivePanel(detached.source);
  }

  Future<void> _onMoveTabToNewPanel(
    MoveTabToNewPanel event,
    Emitter<TabsState> emit,
  ) async {
    final detached = _detachTab(event.tabId);
    if (detached == null) return;
    final newPanel = PanelEntity(
      id: _uuid.v4(),
      name: event.name ?? _nextPanelName(),
      tabs: [detached.tab],
      activeTabId: detached.tab.tabId,
    );
    final panels = [..._replacePanel(state.panels, detached.source), newPanel];
    emit(_derive(panels, state.activePanelId)); // stay on current panel
    // New panel first — same crash-ordering rationale as _onMoveTabToPanel.
    await _persistPanel(newPanel);
    await _persistLivePanel(detached.source);
    await _persistPanelMeta();
  }
}

// Ordered snapshot for the keyboard switcher.
extension RecentTabs on TabsBloc {
  List<HttpRequestTabEntity> get recentTabs {
    final tabs = state.panels.expand((p) => p.tabs);
    final byId = {for (final t in tabs) t.tabId: t};
    return [
      for (final id in _recent) ?byId.remove(id),
      ...byId.values,
    ];
  }
}
