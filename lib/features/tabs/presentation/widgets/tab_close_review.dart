// Protect the close dialog across awaits. Only the widget layer can check
// whether a change in the collection turned a clean tab into an unsaved one.
// The bloc rechecks the request snapshot when it processes the event.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/logic/tab_close_plan.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';

class TabCloseReview {
  new(BuildContext context, PanelEntity panel, {this.group})
    : _tabs = context.read<TabsBloc>(),
      _collections = context.read<CollectionsBloc>(),
      _checker = context.read<TabDirtyChecker>(),
      _messenger = ScaffoldMessenger.of(context),
      _changed = context.l10n.closeReviewChanged,
      _panelChanged = context.l10n.panelCloseChanged,
      origin = context.read<TabsBloc>().state.panelOrigin(panel),
      _plan = TabClosePlan(
        panel,
        targets: group?.targets(panel.tabs),
        openings: context.read<TabsBloc>().state.openings,
      ) {
    _workspace = _collections.state.workspaceOpening;
    _reviewed = _collections.state.configById;
    _pending = _unsaved(panel);
  }

  final TabsBloc _tabs;
  final CollectionsBloc _collections;
  final TabDirtyChecker _checker;
  final ScaffoldMessengerState _messenger;
  final String _changed;
  final String _panelChanged;
  final PanelActionOrigin origin;
  final CloseRelatedTabs? group;
  TabClosePlan _plan;
  TabClosePlan get plan => _plan;
  late final Map<String, HttpRequestConfigEntity> _reviewed;
  late Map<String, String?> _pending;
  final _saving = <String>{};
  late final Object _workspace;
  bool get _sameWorkspace =>
      identical(_workspace, _collections.state.workspaceOpening);

  int get dirtyCount => _pending.length;
  bool isDirty(String tabId) => _pending.containsKey(tabId);

  // A group review closes tabs, even if the surrounding panel is renamed.
  // A panel review also owns the name shown in the confirmation.
  bool panelCurrent() =>
      group != null ||
      _tabs.state.panels.length > 1 && _tabs.state.showsPanelAction(origin);

  /// Only Save can overwrite the destination. An explicit discard of the
  /// same draft, or cancelling the review, needs no destination check.
  bool canSave(String? nodeId) =>
      _sameWorkspace &&
          _reviewed[nodeId] == _collections.state.configById[nodeId] ||
      _stop();

  Map<String, String?> _unsaved(PanelEntity panel) {
    final saved = _collections.state.configById;
    final failed = _collections.state.saveFailed
        ? _collections.unconfirmedRequestIds
        : const <String>{};
    return {
      for (final tab in panel.tabs)
        if (plan.requests.containsKey(tab.tabId) &&
            (_checker(tab: tab, savedConfigs: saved) ||
                failed.contains(tab.collectionNodeId) &&
                    !_saving.contains(tab.tabId)))
          tab.tabId: tab.collectionNodeId,
    };
  }

  /// A choice to save is never permission to discard. The tree must have
  /// accepted the save and the live request must now match the saved copy.
  bool saved(
    String tabId, {
    required bool accepted,
    String? copyId,
    String? nodeId,
  }) {
    if (!accepted) return _stop();
    if (copyId != null) _plan = plan.withCopyId(tabId, copyId, nodeId: nodeId);
    _saving.add(tabId);
    _pending.remove(tabId);
    return validate();
  }

  /// Removing a group or panel deletes its persisted drafts. Check all
  /// matching links once, after the last review choice. A matching tab
  /// that stays open may itself still be waiting for its edit debounce.
  Future<bool> canClose() async {
    if (!validate()) return false;
    final closing = _tabs.state.panels.byId(plan.panelId)!;
    final links = {
      for (final tab in closing.tabs)
        if (plan.requests.containsKey(tab.tabId) &&
            !isDirty(tab.tabId) &&
            tab.collectionNodeId != null)
          tab.collectionNodeId!,
    };
    if (links.isEmpty) return true;
    final active = _tabs.state.activeTab?.tabId;
    return await _collections.confirmRequestSaves(links) &&
        (group == null || active == _tabs.state.activeTab?.tabId) &&
        validate();
  }

  /// Call only when proceeding. Cancelling a stale dialog is always quiet.
  bool validate() {
    if (!panelCurrent() || _saving.isNotEmpty && !_sameWorkspace) {
      return _stop();
    }
    final state = _tabs.state;
    final panel = group == null
        ? state.panels.byId(plan.panelId)
        : state.activePanel;
    // A save may remove a pending tab. If it becomes dirty again later in
    // the review, the earlier choice to save never authorizes discarding it.
    if (panel != null &&
        plan.matches(
          panel,
          targets: group?.targets(panel.tabs),
          openings: state.openings,
        )) {
      final pending = _unsaved(panel);
      if (pending.entries.every(
        (e) => _pending.containsKey(e.key) && _pending[e.key] == e.value,
      )) {
        _pending = pending;
        return true;
      }
    }
    return _stop();
  }

  void reportChange() {
    showAppSnackBarVia(_messenger, panelCurrent() ? _changed : _panelChanged);
  }

  bool _stop() {
    reportChange();
    return false;
  }
}
