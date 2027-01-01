// Single-request Save shared by RequestView and panel review. A deleted
// node can return through Undo or Trash. Keep its link until a replacement
// is confirmed, so dismissing the prompt is a side-effect-free operation.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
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
}) async {
  final tabs = context.read<TabsBloc>();
  final collections = context.read<CollectionsBloc>();
  final tab = tabs.state.findTab(tabId);
  if (tab == null) return false;

  final nodeId = tab.collectionNodeId;
  if (review?.canSave(nodeId) == false) return false;
  final expected = collections.state.configById[nodeId];
  ({String nodeId, String name})? newLink;
  if (expected == null) {
    String? choice;
    final strings = context.l10n;
    await NamePromptDialog.show(
      context,
      title: strings.saveCollection,
      initialText: strings.newRequest,
      hintText: strings.requestName,
      onConfirm: (name) => choice = name,
    );
    final name = choice;
    if (name == null || !context.mounted || review?.validate() == false) {
      return false;
    }

    newLink = (nodeId: const Uuid().v4(), name: name);
  }

  final ready = Completer<HttpRequestConfigEntity?>();
  tabs.add(
    PrepareTabSave(
      tabId: tabId,
      previousNodeId: nodeId,
      newLink: newLink,
      ready: ready,
      approval: review?.plan,
    ),
  );
  final config = await ready.future;
  if (config == null) {
    if (context.mounted) review?.saved(tabId, accepted: false);
    return false;
  }

  final accepted = newLink == null || review != null ? Completer<bool>() : null;
  if (newLink == null) {
    collections.add(
      UpdateNodeRequest(
        nodeId!,
        config,
        expectedConfig: expected,
        accepted: accepted,
      ),
    );
  } else {
    collections.add(
      SaveRequestToCollection(
        newLink.name,
        config,
        id: newLink.nodeId,
        accepted: accepted,
      ),
    );
  }
  if (accepted == null) return true;
  final applied = await accepted.future;
  if (review == null) {
    if (!applied && context.mounted) {
      showAppSnackBar(context, context.l10n.savedRequestChanged);
    }
    return applied;
  }
  final copyId = newLink != null && nodeId != null ? config.id : null;
  return context.mounted &&
      review.saved(tabId, accepted: applied, copyId: copyId);
}
