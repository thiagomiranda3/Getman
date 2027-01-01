// Save from RequestView, panel review and desktop commands. Read the source
// in tab-event order and check the destination in collection-event order.
// Only a copy accepted by the tree can retire an old link or a Playground.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/tabs/domain/logic/tab_close_plan.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_close_review.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:uuid/uuid.dart';

/// Each review choice waits for the in-memory save. The panel then confirms
/// one local write for all its choices before deleting the saved drafts.
Future<bool> saveTabToCollection(
  BuildContext context,
  String tabId, {
  TabCloseReview? review,
  bool fromShell = false,
}) async {
  final tabs = context.read<TabsBloc>();
  final collections = context.read<CollectionsBloc>();
  final tab = tabs.state.findTab(tabId);
  if (tab == null) return false;
  final source = tabs.openRevision(tab);
  final nodeId = source.nodeId;
  if (review?.canSave(nodeId) == false) return false;
  final opening = collections.state.workspaceOpening;
  final expected = collections.state.configById[nodeId];
  final strings = context.l10n;
  final messenger = ScaffoldMessenger.of(context);

  Future<bool> submit([String? name]) async {
    if (!context.mounted || review?.validate() == false) return false;
    final result = await saveReviewedRequest(
      tabs: tabs,
      collections: collections,
      source: source,
      workspaceOpening: opening,
      expected: expected,
      name: name,
      approval: review?.plan,
      active: review?.panelCurrent,
      skipUnchanged: fromShell,
    );
    final applied = result?.linked == true;
    if (review != null) {
      return context.mounted &&
          review.saved(
            tabId,
            accepted: applied,
            copyId: name == null ? null : result?.config.id,
            nodeId: result?.nodeId,
          );
    }
    if (fromShell && applied && result?.config == expected) {
      showAppSnackBarVia(messenger, strings.nothingToSave, routine: true);
    } else if (!applied) {
      final destinationChanged =
          !identical(collections.state.workspaceOpening, opening) ||
          collections.state.configById[nodeId] != expected;
      showAppSnackBarVia(
        messenger,
        result != null
            ? strings.copyNotLinked
            : destinationChanged
            ? strings.savedRequestChanged
            : strings.saveDraftChanged,
      );
    }
    return applied;
  }

  if (expected != null) return await submit();
  if (fromShell || ModalRoute.of(context)?.isCurrent == false) return false;
  Future<bool>? confirming;
  await NamePromptDialog.show(
    context,
    title: strings.saveCollection,
    initialText: strings.newRequest,
    fieldLabel: strings.requestName,
    // Read in event order from the actual click. Explicit Save includes
    // the latest editor input, even in the turn of the click.
    onConfirm: (name) => confirming = submit(name),
  );
  return await confirming ?? false;
}

// Concurrent saves may both read the unlinked draft before either can
// create its node. Reserve only the first link of this particular opening.
final _linking = Expando<bool>();

/// An explicit name creates a copy. A desktop caller may also request a
/// standalone copy of a linked request. The receipt describes the live tree,
/// not disk persistence. A rejected association leaves the copy separate.
Future<({String nodeId, HttpRequestConfigEntity config, bool linked})?>
saveReviewedRequest({
  required TabsBloc tabs,
  required CollectionsBloc collections,
  required OpenTabRevision source,
  required Object workspaceOpening,
  required HttpRequestConfigEntity? expected,
  String? name,
  String? parentId,
  bool linkCopy = true,
  bool skipUnchanged = false,
  bool Function()? active,
  TabClosePlan? approval,
}) async {
  final tabId = source.tabId;
  final nodeId = source.nodeId;
  bool sameWorkspace() =>
      identical(collections.state.workspaceOpening, workspaceOpening);
  if (tabs.isClosed ||
      collections.isClosed ||
      !sameWorkspace() ||
      (name == null && (nodeId == null || expected == null))) {
    return null;
  }
  bool sameOwner(OpenTabRevision revision) =>
      revision.opening == source.opening &&
      revision.nodeId == source.nodeId &&
      revision.requestId == source.requestId;

  final ready = Completer<HttpRequestConfigEntity?>();
  tabs.add(
    PrepareTabSave(
      tabId: tabId,
      previousNodeId: nodeId,
      ready: ready,
      approval: approval,
    ),
  );
  final config = await ready.future;
  final current = tabs.state.findTab(tabId);
  if (config == null || current == null || current.config != config) {
    return null;
  }
  final target = tabs.openRevision(current);
  // Promoting a Playground is the first time it can reach storage. Require
  // the exact temporary draft that was reviewed, even for a queued edit.
  if (!sameOwner(target) || current.playground != null && target != source) {
    return null;
  }

  bool currentDraft() {
    if (tabs.isClosed ||
        collections.isClosed ||
        !sameWorkspace() ||
        active?.call() == false) {
      return false;
    }
    final live = tabs.state.findTab(tabId);
    if (live == null) return false;
    // An existing destination can accept the explicit Save while subsequent
    // typing remains dirty. A new association needs the exact revision.
    if (name == null) return sameOwner(tabs.openRevision(live));
    if (tabs.openRevision(live) != target) return false;
    // Undo or Trash can restore a formerly missing baseline during naming.
    return !linkCopy || collections.state.configById[nodeId] == null;
  }

  if (!currentDraft()) return null;
  final accepted = Completer<bool>();
  if (name == null) {
    if (skipUnchanged && expected == config) {
      return collections.state.configById[nodeId] == config
          ? (nodeId: nodeId!, config: config, linked: true)
          : null;
    }
    collections.add(
      UpdateNodeRequest(
        nodeId!,
        config,
        expectedConfig: expected,
        accepted: accepted,
        canSave: currentDraft,
      ),
    );
    return await accepted.future && sameWorkspace()
        ? (nodeId: nodeId, config: config, linked: true)
        : null;
  }
  final opening = linkCopy ? target.opening : null;
  if (opening != null) {
    if (_linking[opening] == true) return null;
    _linking[opening] = true;
  }
  try {
    final id = const Uuid().v4();
    final copy = nodeId == null ? config : config.withId(const Uuid().v4());
    collections.add(
      SaveRequestToCollection(
        name,
        copy,
        id: id,
        parentId: parentId,
        accepted: accepted,
        canSave: () =>
            currentDraft() &&
            (parentId == null ||
                CollectionsTreeHelper.isFolderDestination(
                  collections.state.collections,
                  parentId,
                )),
      ),
    );
    if (!await accepted.future || !sameWorkspace()) return null;
    var linked = false;
    if (linkCopy && currentDraft()) {
      final applied = Completer<HttpRequestConfigEntity?>();
      tabs.add(
        PrepareTabSave(
          tabId: tabId,
          previousNodeId: nodeId,
          newLink: (nodeId: id, name: name),
          copyId: copy.id,
          ready: applied,
          approval: approval,
          canLink: () =>
              currentDraft() && collections.state.configById[id] == copy,
        ),
      );
      linked = await applied.future != null;
    }
    if (!sameWorkspace() ||
        !linked && collections.state.configById[id] != copy) {
      return null;
    }
    return (nodeId: id, config: copy, linked: linked);
  } finally {
    if (opening != null) _linking[opening] = null;
  }
}
