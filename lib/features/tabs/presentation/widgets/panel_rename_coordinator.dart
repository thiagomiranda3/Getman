// Panel names can change from another prompt or a desktop command. Keep
// the draft visible until the live editor accepts this particular rename.
import 'dart:async';

import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';

Future<void> promptPanelRename(
  BuildContext context,
  TabsBloc tabs,
  PanelActionOrigin origin,
) async {
  if (tabs.isClosed || !tabs.state.showsPanelAction(origin)) return;
  final strings = context.l10n;
  await NamePromptDialog.show(
    context,
    title: strings.renamePanel,
    initialText: origin.name,
    allowEmpty: true,
    beforeConfirm: (value) async =>
        await renameReviewedPanel(tabs, origin, value)
        ? null
        : strings.collectionDraftConflict,
    onConfirm: (_) {},
  );
}

/// The receipt confirms the in-memory rename. Storage uses the usual
/// pending-write and retry flow, just like panel reordering.
Future<bool> renameReviewedPanel(
  TabsBloc tabs,
  PanelActionOrigin origin,
  String name, {
  bool Function()? current,
}) async {
  if (tabs.isClosed || !tabs.state.showsPanelAction(origin)) return false;
  final accepted = Completer<bool>();
  tabs.add(
    RenamePanel(
      origin.id,
      name,
      origin: origin,
      accepted: accepted,
      current: current,
    ),
  );
  return await accepted.future;
}
