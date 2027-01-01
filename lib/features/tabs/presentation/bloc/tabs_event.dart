// TabsBloc event definitions: tab CRUD (add/remove/reorder/duplicate/close
// variants), send/cancel, response time-travel, and panel CRUD/move events.
// Identity-addressed by tabId/panelId except SetActiveIndex/ReorderTabs
// (position is the operation) — see tabs_bloc.dart for the invariants.
// ReopenClosedTab (no payload) pops TabsBloc's in-memory closed-tab stack.
// CloseSavedTabs bulk-closes every non-dirty tab of a panel onto that stack.
import 'dart:async';

import 'package:collection/collection.dart' show ListEquality;
import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/utils/response_diff_builder.dart'
    show responseFromConfig;
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/script_variable_snapshot.dart';
import 'package:getman/features/tabs/domain/logic/one_time_input.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart';
import 'package:getman/features/tabs/domain/logic/tab_close_plan.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart'
    show requestOnly;
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart'
    show PanelActionOrigin, RequestDraft, TabActionOrigin, TabsState;
import 'package:uuid/uuid.dart';

abstract class TabsEvent extends Equatable {
  const new();
  @override
  List<Object?> get props => [];
}

class LoadTabs extends TabsEvent {
  const new();
}

class AddTab extends TabsEvent {
  const new({
    this.config,
    this.collectionNodeId,
    this.collectionName,
    this.response,
  }) : historyEntryId = null;

  /// History opens a fresh, unlinked request. Script approvals are keyed by
  /// config ID. Neither the response nor its timestamp belongs in a later
  /// request save, duplicate, or backup of this tab.
  new fromHistory(HttpRequestConfigEntity entry)
    : config = requestOnly(entry).withId(const Uuid().v4()),
      collectionNodeId = null,
      collectionName = null,
      historyEntryId = entry.id,
      response = entry.statusCode == 0
          ? HttpResponseEntity(
              statusCode: 0,
              body: NetworkFailureType.fromStored(entry.responseBody).code,
              headers: const {},
              durationMs: 0,
            )
          : responseFromConfig(entry);

  final String? historyEntryId;
  final HttpRequestConfigEntity? config;
  final String? collectionNodeId;
  final String? collectionName;

  /// Pre-populates the new tab's response pane — used when opening a saved
  /// example or history entry. Null when there is no captured response.
  final HttpResponseEntity? response;
  @override
  List<Object?> get props => [
    config,
    collectionNodeId,
    collectionName,
    response,
    historyEntryId,
  ];
}

class ToggleTabPin extends TabsEvent {
  const new(this.tabId, {this.origin});
  final String tabId;
  final TabActionOrigin? origin;
  @override
  List<Object?> get props => [tabId, origin];
}

/// Open a second editor beside the active one, or return to one editor.
class SetSplitView extends TabsEvent {
  const new(this.tabId);
  final String? tabId;
  @override
  List<Object?> get props => [tabId];
}

class ActivateTab extends TabsEvent {
  const new(this.tabId, {this.opening});
  final String tabId;

  /// A preview refers to one opening, even after the event is queued.
  /// Commands without a preview can still select the live tab by ID.
  final Object? opening;

  @override
  List<Object?> get props => [tabId, opening];
}

class RemoveTab extends TabsEvent {
  const new(
    this.tabId, {
    this.approvedConfig,
    this.approvedRevision,
    this.approvedPanelId,
    this.approvedPlayground,
    this.accepted,
  });
  final String tabId;

  /// Only close the version the user reviewed, even with edits in the queue.
  final HttpRequestConfigEntity? approvedConfig;

  /// Focus, movement and incoming responses keep a review valid. A new
  /// edit or reopening a visually identical request needs another review.
  final OpenTabRevision? approvedRevision;

  /// Desktop commands also belong to the panel they targeted.
  final String? approvedPanelId;

  /// A temporary copy can become a saved request while DISCARD is open.
  final OpenTabRevision? approvedPlayground;

  /// Restore a rejected chip or inform the desktop caller of the outcome.
  final Completer<bool>? accepted;

  bool matches(
    String panelId,
    HttpRequestTabEntity tab,
    OpenTabRevision current,
  ) =>
      tab.tabId == tabId &&
      (approvedConfig == null || approvedConfig == tab.config) &&
      (approvedPanelId == null || approvedPanelId == panelId) &&
      (approvedRevision == null || approvedRevision == current);

  @override
  List<Object?> get props => [
    tabId,
    approvedConfig,
    approvedRevision,
    approvedPanelId,
    approvedPlayground,
    accepted,
  ];
}

class SetActiveIndex extends TabsEvent {
  const new(this.index);
  final int index;
  @override
  List<Object?> get props => [index];
}

/// Retain the original ordering through both the drop animation and the
/// event queue. A row's name, active state or response may change meanwhile.
sealed class WorkspaceOrder extends Equatable {
  bool matches(TabsState state);

  TabsEvent move(
    int from,
    int to, {
    Completer<bool>? accepted,
    bool Function()? current,
  }) => switch (this) {
    TabOrder tabs => ReorderTabs.fromOrder(
      from,
      to,
      tabs,
      accepted: accepted,
      current: current,
    ),
    PanelOrder panels => ReorderPanels(
      from,
      to,
      order: panels,
      accepted: accepted,
      current: current,
    ),
  };
}

class PanelOrder extends WorkspaceOrder {
  new capture(TabsState state)
    : _workspaceOpening = state.workspaceOpening,
      _ids = List.unmodifiable(state.panels.map((p) => p.id));

  final Object _workspaceOpening;
  final List<String> _ids;

  @override
  bool matches(TabsState state) {
    if (state.isLoading ||
        !identical(state.workspaceOpening, _workspaceOpening) ||
        state.panels.length != _ids.length) {
      return false;
    }
    for (var i = 0; i < _ids.length; i++) {
      if (state.panels[i].id != _ids[i]) return false;
    }
    return true;
  }

  @override
  List<Object?> get props => [_workspaceOpening, _ids];
}

/// The positions in one panel have meaning only for this order, pin boundary
/// and opening of each tab. Keep no requests, response bodies or active index.
class TabOrder extends WorkspaceOrder {
  new capture(TabsState state, PanelEntity panel)
    : panelId = panel.id,
      _pins = panel.tabs.takeWhile((tab) => tab.isPinned).length,
      _rows = List.unmodifiable(
        panel.tabs.map((tab) => (tab.tabId, state.openings[tab.tabId])),
      );

  final String panelId;
  final int _pins;
  final List<(String, Object?)> _rows;

  // Pins always form a prefix. Observe its two edges in constant time
  // while typing, even if all the tabs in a large panel are pinned.
  bool sameBoundary(List<HttpRequestTabEntity> tabs) =>
      _rows.length == tabs.length &&
      (_pins == 0 || tabs[_pins - 1].isPinned) &&
      (_pins == tabs.length || !tabs[_pins].isPinned);

  @override
  bool matches(TabsState state) {
    if (state.isLoading) return false;
    final tabs = state.panels.byId(panelId)?.tabs;
    if (tabs == null || !sameBoundary(tabs)) return false;
    for (var i = 0; i < tabs.length; i++) {
      final tab = tabs[i];
      final (id, opening) = _rows[i];
      if (tab.tabId != id || !identical(state.openings[id], opening)) {
        return false;
      }
    }
    return true;
  }

  @override
  List<Object?> get props => [panelId, _pins, _rows];
}

/// Both list callbacks use positions after removing the dragged item.
abstract class _Reorder extends TabsEvent {
  const new(
    this.oldIndex,
    this.newIndex, {
    this.order,
    this.accepted,
    this.current,
  });

  final int oldIndex;
  final int newIndex;
  final WorkspaceOrder? order;
  final Completer<bool>? accepted;
  final bool Function()? current;

  bool appliesTo(TabsState state, int length) =>
      oldIndex >= 0 &&
      oldIndex < length &&
      newIndex >= 0 &&
      newIndex < length &&
      current?.call() != false &&
      order?.matches(state) != false;

  @override
  List<Object?> get props => [oldIndex, newIndex, order, accepted, current];
}

/// The source panel owns both indices even after a switch.
class ReorderTabs extends _Reorder {
  const new(super.oldIndex, super.newIndex, {this.panelId});

  new fromOrder(
    super.oldIndex,
    super.newIndex,
    TabOrder order, {
    super.accepted,
    super.current,
  }) : panelId = order.panelId,
       super(order: order);

  /// The panel whose strip the indices were captured against. Null targets
  /// the active panel at processing time (the pre-panelId behavior, so
  /// existing dispatch sites keep working) — but null is only safe when the
  /// dispatcher cannot race a panel switch; a drag-and-drop strip should
  /// always name its panel. When [panelId] is set, the reorder applies to
  /// THAT panel even if the active panel changed mid-drag (Cmd+Shift+],
  /// Cmd+Shift+T reopen): the indices are only meaningful for the strip they
  /// were captured on, and reordering it is exactly what the user's drop
  /// visually promised — applying the same indices to whichever panel is now
  /// active would silently scramble the wrong panel's tabs. A drop from
  /// [ReorderTabs.fromOrder] also requires that panel's order to match.
  final String? panelId;
  @override
  List<Object?> get props => [...super.props, panelId];
}

class StartPlayground extends TabsEvent {
  const new(
    this.tabId, {
    this.pageUrl,
    this.createdTabId,
    this.expectedPlayground,
  });

  /// An explicit duplicate from another panel must still refer to the
  /// same temporary source at dispatch. Ordinary starts never nest.
  final PlaygroundSource? expectedPlayground;
  final String? createdTabId;
  final String? pageUrl;
  final String tabId;
  @override
  List<Object?> get props => [tabId, pageUrl, createdTabId, expectedPlayground];
}

/// Both drafts behind the preview, independent of selection and response state.
typedef PlaygroundReview = ({OpenTabRevision copy, OpenTabRevision source});

class ApplyPlayground extends TabsEvent {
  const new(this.review, this.accepted, {this.parts});
  final PlaygroundReview review;
  final Completer<bool> accepted;
  final Set<RequestPart>? parts;
  @override
  List<Object?> get props => [review, accepted, parts];
}

class RestoreRevision extends TabsEvent {
  const new(this.target, this.config, this.accepted);
  final OpenTabRevision target;
  final HttpRequestConfigEntity config;
  final Completer<bool> accepted;
  @override
  List<Object?> get props => [target, config, accepted];
}

/// An input owns only its edited field. Apply it to the live request in
/// event order, keeping other queued edits and any new collection link.
sealed class EditTabInput extends TabsEvent {
  const new(this.tabId);
  final String tabId;

  @override
  List<Object?> get props => [tabId];
}

/// Row actions in tab_row_edits.dart use the same live input path as
/// ordinary text edits. Apply only the affected rows to this version.
abstract class EditTabRows extends EditTabInput {
  const new(super.tabId);

  HttpRequestConfigEntity applyTo(HttpRequestConfigEntity config);
}

enum TabTextField { url, body, graphqlVariables, method, bodyFilePath }

class EditTabText extends EditTabInput {
  const new(super.tabId, this.field, this.text);
  final TabTextField field;
  final String text;

  @override
  List<Object?> get props => [tabId, field, text];
}

class EditTabKind extends EditTabInput {
  const new(super.tabId, this.kind);
  final RequestKind kind;

  @override
  List<Object?> get props => [tabId, kind];
}

class EditTabBodyType extends EditTabInput {
  const new(super.tabId, this.type);
  final BodyType type;

  @override
  List<Object?> get props => [tabId, type];
}

/// Only the fields backing this editor. A first save can link the same
/// request. A different request, existing link or form must win over a
/// delayed edit, even when the tab id is unchanged.
class TabFormSource extends Equatable {
  const new _(this._requestId, this._nodeId, this._type, this.fields);

  new of(HttpRequestTabEntity tab)
    : this._(
        tab.config.id,
        tab.collectionNodeId,
        tab.config.bodyType,
        tab.config.formFields,
      );

  final String _requestId;
  final String? _nodeId;
  final BodyType _type;
  final List<MultipartFieldEntity> fields;

  TabFormSource withFields(List<MultipartFieldEntity> next) =>
      TabFormSource._(_requestId, _nodeId, _type, next);

  bool matches(HttpRequestTabEntity? tab) =>
      tab != null &&
      tab.config.id == _requestId &&
      (_nodeId == null || tab.collectionNodeId == _nodeId) &&
      tab.config.bodyType == _type &&
      const ListEquality<MultipartFieldEntity>().equals(
        tab.config.formFields,
        fields,
      );

  @override
  List<Object?> get props => [_requestId, _nodeId, _type, fields];
}

class EditTabForm extends EditTabInput {
  const new(super.tabId, this.fields, {this.origin, this.accepted});
  final List<MultipartFieldEntity> fields;

  // Only deletion needs a receipt to offer Undo. Never wait for storage.
  final Completer<bool>? accepted;
  final ({Object? opening, TabFormSource source})? origin;

  bool appliesTo(HttpRequestTabEntity tab, Object? opening) =>
      origin == null ||
      identical(origin!.opening, opening) && origin!.source.matches(tab);

  @override
  List<Object?> get props => [tabId, fields, origin, accepted];
}

class EditTabAuth extends EditTabInput {
  const new(super.tabId, this.auth);
  final Map<String, String> auth;

  @override
  List<Object?> get props => [tabId, auth];
}

/// Snapshot all panels after editor events already queued by the shortcut.
class PrepareSaveAll extends TabsEvent {
  const new(this.ready);
  final Completer<List<PanelEntity>> ready;

  @override
  List<Object?> get props => [ready];
}

/// Read the request in event order, after pending editor changes. Only
/// committing a new name gives the editor a new collection link.
class PrepareTabSave extends TabsEvent {
  const new({
    required this.tabId,
    required this.previousNodeId,
    required this.ready,
    this.newLink,
    this.copyId,
    this.canLink,
    this.approval,
  });

  final String tabId;
  final String? previousNodeId;
  final ({String nodeId, String name})? newLink;

  /// The copy already accepted by the collection. Check both ends again
  /// before changing the tab's identity or promoting a temporary Playground.
  final String? copyId;
  final bool Function()? canLink;
  final TabClosePlan? approval;
  final Completer<HttpRequestConfigEntity?> ready;

  @override
  List<Object?> get props => [
    tabId,
    previousNodeId,
    newLink,
    copyId,
    canLink,
    ready,
    approval,
  ];
}

/// A clipboard read, confirmation and formatting may outlive the draft.
/// Reveal the destination section only when the replacement was accepted.
class ApplySmartPaste extends TabsEvent {
  const new(this.target, this.config, this.applied);
  final RequestDraft target;
  final HttpRequestConfigEntity config;
  final Completer<bool> applied;
  @override
  List<Object?> get props => [target, config, applied];
}

class UpdateTab extends TabsEvent {
  const new(this.tab);
  final HttpRequestTabEntity tab;
  @override
  List<Object?> get props => [tab];
}

sealed class CloseRelatedTabs extends TabsEvent {
  const new(this.tabId, {this.approval});
  final String tabId;
  final TabClosePlan? approval;
  TabCloseScope get scope;
  Set<String> targets(List<HttpRequestTabEntity> tabs) =>
      relatedTabIds(tabs, tabId, scope);

  CloseRelatedTabs approved(TabClosePlan plan) => switch (this) {
    CloseOtherTabs() => CloseOtherTabs(tabId, approval: plan),
    CloseTabsToTheLeft() => CloseTabsToTheLeft(tabId, approval: plan),
    CloseTabsToTheRight() => CloseTabsToTheRight(tabId, approval: plan),
  };

  @override
  List<Object?> get props => [tabId, approval];
}

class CloseOtherTabs extends CloseRelatedTabs {
  const new(super.tabId, {super.approval});
  @override
  TabCloseScope get scope => TabCloseScope.others;
}

class CloseTabsToTheRight extends CloseRelatedTabs {
  const new(super.tabId, {super.approval});
  @override
  TabCloseScope get scope => TabCloseScope.right;
}

class CloseTabsToTheLeft extends CloseRelatedTabs {
  const new(super.tabId, {super.approval});
  @override
  TabCloseScope get scope => TabCloseScope.left;
}

class DuplicateTab extends TabsEvent {
  const new(this.tabId);
  final String tabId;
  @override
  List<Object?> get props => [tabId];
}

/// Identity-addressed like every other tab event (see
/// docs/architecture/tabs-and-panels.md): the dispatcher names the tab, so a
/// concurrent tab switch can't redirect the send. [envVars] must be resolved
/// by the dispatcher via
/// `ActiveEnvironmentHelper.variablesFor(...)` — an empty map sends `{{var}}`
/// placeholders to the network verbatim.
class SendRequest extends TabsEvent {
  const new({
    required this.tabId,
    this.envVars = const {},
    this.variables,
    this.approvedConfig,
    this.approvedDraft,
    this.prompt,
    this.responseHistoryLimit = 5,
    this.saveLargeResponsesInHistory = true,
  });
  final String tabId;
  final Map<String, String> envVars;
  final ScriptVariableSnapshot? variables;
  final HttpRequestConfigEntity? approvedConfig;
  final RequestDraft? approvedDraft;

  /// Captures the interaction before the asynchronous preflight. It is only
  /// called when the effective request actually needs a one-time value.
  final PromptInput? prompt;

  /// How many recent responses to retain for time-travel (0 disables history).
  /// Carried on the event (like [envVars]) because the dispatcher reads it from
  /// `SettingsBloc`; the bloc holds no settings reference.
  final int responseHistoryLimit;

  /// When false, history entries whose body exceeds the large-viewer threshold
  /// are persisted metadata-only (the in-session copy stays full).
  final bool saveLargeResponsesInHistory;
  @override
  List<Object?> get props => [
    tabId,
    envVars,
    variables,
    approvedConfig,
    approvedDraft,
    prompt,
    responseHistoryLimit,
    saveLargeResponsesInHistory,
  ];
}

/// Swaps the tab's displayed [HttpRequestTabEntity.response] to the history
/// entry with [entryId] without mutating the history list (time-travel).
/// Identity-addressed like every other tab event (see
/// docs/architecture/tabs-and-panels.md).
class ViewResponseHistoryEntry extends TabsEvent {
  const new({required this.tabId, required this.entryId});
  final String tabId;
  final String entryId;
  @override
  List<Object?> get props => [tabId, entryId];
}

class CancelRequest extends TabsEvent {
  const new(this.tabId);
  final String tabId;
  @override
  List<Object?> get props => [tabId];
}

class AddPanel extends TabsEvent {
  const new({this.name});
  final String? name;
  @override
  List<Object?> get props => [name];
}

class RemovePanel extends TabsEvent {
  const new(this.panelId, {this.approval, this.origin, this.accepted});
  final String panelId;
  final TabClosePlan? approval;
  final PanelActionOrigin? origin;
  final Completer<bool>? accepted;
  @override
  List<Object?> get props => [panelId, approval, origin, accepted];
}

class RenamePanel extends TabsEvent {
  const new(
    this.panelId,
    this.name, {
    this.origin,
    this.accepted,
    this.current,
  });
  final String panelId;
  final String name;
  final PanelActionOrigin? origin;
  final Completer<bool>? accepted;
  final bool Function()? current;
  @override
  List<Object?> get props => [panelId, name, origin, accepted, current];
}

class SetActivePanel extends TabsEvent {
  const new(this.panelId);
  final String panelId;
  @override
  List<Object?> get props => [panelId];
}

class ReorderPanels extends _Reorder {
  const new(
    super.oldIndex,
    super.newIndex, {
    PanelOrder? order,
    super.accepted,
    super.current,
  }) : super(order: order);
}

class MoveTabToPanel extends TabsEvent {
  const new(this.tabId, this.targetPanelId, {this.origin});
  final String tabId;
  final TabActionOrigin? origin;
  final String targetPanelId;
  @override
  List<Object?> get props => [tabId, targetPanelId, origin];
}

class MoveTabToNewPanel extends TabsEvent {
  const new(this.tabId, {this.name, this.origin});
  final String tabId;
  final TabActionOrigin? origin;
  final String? name;
  @override
  List<Object?> get props => [tabId, name, origin];
}

/// Restores the most recently closed tab (LIFO, in-memory, max 10 — see
/// TabsBloc._closedTabs). No payload: the stack itself is the state. Bound
/// to Cmd/Ctrl+Shift+T and the tab-chip context menu.
class ReopenClosedTab extends TabsEvent {
  const new();
}

/// Closes every NON-dirty tab in [panelId] ("CLOSE SAVED TABS" — A3). Never
/// prompts; each closed tab is pushed onto the reopen stack. [savedConfigs]
/// is the dispatcher-resolved id→config index from CollectionsState — the
/// bloc holds no collections reference, same pattern as [SendRequest.envVars].
class CloseSavedTabs extends TabsEvent {
  const new({
    required this.panelId,
    required this.savedConfigs,
    this.selection,
    this.readConfirmed,
  });
  final String panelId;
  final Map<String, HttpRequestConfigEntity> savedConfigs;

  /// Focus when the menu action started, before any write or queued edit.
  final ({String tabId, int visit})? selection;

  /// Recheck the reviewed links against the live collection in event order.
  /// A failed save leaves that draft open. Other clean tabs can still close.
  final Set<OpenTabRevision> Function()? readConfirmed;
  @override
  List<Object?> get props => [panelId, savedConfigs, selection, readConfirmed];
}

/// Identifies one open draft independently of focus, tab order and responses.
typedef OpenTabRevision = ({
  String tabId,
  String? nodeId,
  String requestId,
  int revision,
  Object? opening,
});

/// The approved draft AND saved copy must still match when this event runs.
/// [readSaved] supplies the live baseline without coupling the two blocs.
class RevertTab extends TabsEvent {
  const new({
    required this.target,
    required this.savedConfig,
    required this.readSaved,
    required this.accepted,
  });
  final OpenTabRevision target;
  final HttpRequestConfigEntity savedConfig;
  final HttpRequestConfigEntity? Function(String nodeId) readSaved;
  final Completer<bool> accepted;
  @override
  List<Object?> get props => [target, savedConfig, readSaved, accepted];
}
