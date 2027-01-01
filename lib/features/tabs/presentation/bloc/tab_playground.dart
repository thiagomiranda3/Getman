// Restore a revision or merge a temporary editor.
part of 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';

/// Capture before opening a dialog or reading local history. Callers await
/// the in-memory decision only. Saving still uses the normal retry queue.
extension ReviewedChanges on TabsBloc {
  PlaygroundReview? reviewPlayground(String id) {
    final copy = state.findTab(id);
    final link = copy?.playground;
    if (copy == null || link == null || copy.isSending) return null;
    final source = state.findTab(link.tabId);
    if (source == null || source.isSending || source.playground != null) {
      return null;
    }
    return (copy: openRevision(copy), source: openRevision(source));
  }

  Future<bool> applyPlayground(
    PlaygroundReview review, {
    Set<RequestPart>? parts,
  }) {
    if (isClosed) return Future.syncValue(false);
    final accepted = Completer<bool>();
    add(
      ApplyPlayground(
        review,
        accepted,
        parts: parts == null ? null : Set.unmodifiable(parts),
      ),
    );
    return accepted.future;
  }

  Future<bool> discardPlayground(OpenTabRevision target) {
    if (isClosed) return Future.syncValue(false);
    final accepted = Completer<bool>();
    add(
      RemoveTab(target.tabId, approvedPlayground: target, accepted: accepted),
    );
    return accepted.future;
  }

  Future<bool> restoreRevision(
    OpenTabRevision target,
    HttpRequestConfigEntity config,
  ) {
    if (isClosed) return Future.syncValue(false);
    final accepted = Completer<bool>();
    add(RestoreRevision(target, config, accepted));
    return accepted.future;
  }
}

extension _TabPlayground on TabsBloc {
  void _onRestoreRevision(RestoreRevision event, Emitter<TabsState> emit) {
    final tab = state.findTab(event.target.tabId);
    if (tab == null ||
        tab.playground != null ||
        tab.config.id != event.config.id ||
        tab.isSending ||
        openRevision(tab) != event.target) {
      event.accepted.complete(false);
      return;
    }
    _restoreConfig(tab, event.config, emit);
    event.accepted.complete(true);
  }

  void _restoreConfig(
    HttpRequestTabEntity tab,
    HttpRequestConfigEntity config,
    Emitter<TabsState> emit,
  ) {
    _capture(tab);
    emit(state.withTab(tab.copyWith(config: config)));
    _writes.schedule(tab.tabId);
  }

  void _onStartPlayground(StartPlayground event, Emitter<TabsState> emit) {
    final original = state.findTab(event.tabId);
    if (original == null ||
        event.pageUrl == null &&
            original.playground != event.expectedPlayground) {
      return;
    }
    final active = _activePanel;
    final config = requestOnly(original.config).withId(TabsBloc._uuid.v4());
    final scratch = HttpRequestTabEntity(
      tabId: event.createdTabId ?? TabsBloc._uuid.v4(),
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
    emit(state.withPanel(updated));
  }

  Future<void> _onApplyPlayground(
    ApplyPlayground event,
    Emitter<TabsState> emit,
  ) async {
    final review = event.review;
    final id = review.copy.tabId;
    if (reviewPlayground(id) != review) {
      event.accepted.complete(false);
      return;
    }
    final scratch = state.findTab(id)!;
    final original = state.findTab(review.source.tabId)!;
    final follow = state.activeTab?.tabId == id;
    _restoreConfig(
      original,
      event.parts == null
          ? scratch.config.withId(original.config.id)
          : mergeRequest(original.config, scratch.config, event.parts!),
      emit,
    );
    // Both handlers change state before their first await. A slow write
    // must never reactivate the source over a subsequent tab selection.
    await Future.wait([
      if (follow) _onActivateTab(ActivateTab(original.tabId), emit),
      _onRemoveTab(RemoveTab(id, accepted: event.accepted), emit),
    ]);
  }
}
