// Restore a revision or merge a temporary editor.
part of 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';

extension _TabPlayground on TabsBloc {
  void _onRestoreRevision(RestoreRevision event, Emitter<TabsState> emit) {
    final tab = state.findTab(event.tabId);
    if (tab == null || tab.config.id != event.config.id || tab.isSending) {
      return;
    }
    _capture(tab);
    emit(state.withTab(tab.copyWith(config: event.config)));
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
    final scratch = state.findTab(event.tabId);
    final source = scratch?.playground;
    if (scratch == null || source == null || scratch.isSending) return;
    final original = state.findTab(source.tabId);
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
}
