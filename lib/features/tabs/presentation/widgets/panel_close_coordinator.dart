// Coordinates closing a tab panel with save prompts for dirty tabs: no dirty
// tabs -> simple confirm; dirty tabs -> a summary dialog (discard-all vs
// review-and-save one-by-one) via closePanelWithSavePrompt. Wired to
// PanelSelector's per-row close (X) action.
//
// Gotcha: call with a context BELOW MaterialApp (the root navigator's) —
// dismissing the panel-selector overlay unmounts the row's own context,
// which would abort the awaited dialog sequence after the first step.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/save_request_coordinator.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_close_review.dart';
import 'package:getman/l10n/l10n.dart';

/// Orchestrates closing a panel with optional save prompts for dirty tabs.
///
/// Flow:
///   1. Bail if the panel is the last one (can't close the last panel).
///   2. Capture pending edits in a [TabCloseReview].
///   3. No dirty tabs → simple confirmation before [RemovePanel].
///   4. Dirty tabs → summary dialog (DISCARD ALL / REVIEW & SAVE / CANCEL).
///   5. REVIEW & SAVE → sequential per-tab dialogs (SAVE / DISCARD /
///      CANCEL REVIEW). On CANCEL REVIEW the panel is NOT removed.
Future<void> closePanelWithSavePrompt(
  BuildContext context,
  String panelId, {
  PanelActionOrigin? origin,
}) async {
  final tabsBloc = context.read<TabsBloc>();

  // --- 1. Resolve panel -----------------------------------------------
  final panel = tabsBloc.state.panels.byId(panelId);
  if (tabsBloc.isClosed ||
      panel == null ||
      tabsBloc.state.isLoading ||
      origin != null && tabsBloc.state.panelOrigin(panel) != origin) {
    return;
  }
  if (tabsBloc.state.panels.length <= 1) return; // last panel: no-op

  // --- 2. Compute dirty tabs ------------------------------------------
  final review = TabCloseReview(context, panel);
  final dirty = panel.tabs.where((t) => review.isDirty(t.tabId)).toList();
  Future<void> close() async {
    if (!await review.canClose() || !context.mounted || tabsBloc.isClosed) {
      return;
    }
    final accepted = Completer<bool>();
    tabsBloc.add(
      RemovePanel(
        panelId,
        approval: review.plan,
        origin: review.origin,
        accepted: accepted,
      ),
    );
    if (!await accepted.future && context.mounted) review.reportChange();
  }

  // --- 3. No dirty tabs → simple confirm -------------------------------------
  if (dirty.isEmpty) {
    final count = panel.tabs.length;
    // A panel may be empty (zero tabs); drop the "and its N tabs" clause then.
    final message = count == 0
        ? context.l10n.closeNamed(panel.name)
        : context.l10n.closeNamedTabs(count, panel.name);
    var confirmed = false;
    await ConfirmDialog.show(
      context,
      title: context.l10n.closePanelQuestion,
      message: message,
      confirmLabel: context.l10n.close,
      onConfirm: () => confirmed = true,
    );
    if (confirmed && context.mounted) await close();
    return;
  }

  // --- 4. Dirty tabs → summary dialog ----------------------------------------
  final action = await showResponsiveDialog<_SummaryAction>(
    context,
    handleEscape: true,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      return ResponsiveDialogScaffold(
        title: Text(
          context.l10n.unsavedTitle(dirty.length, panel.name.toUpperCase()),
        ),
        content: Text(context.l10n.unsavedCount(dirty.length, panel.name)),
        actions: [
          TextButton(
            onPressed: () =>
                dismissCurrentDialog(dialogContext, _SummaryAction.cancel),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () =>
                dismissCurrentDialog(dialogContext, _SummaryAction.review),
            child: Text(context.l10n.reviewSave),
          ),
          TextButton(
            onPressed: () =>
                dismissCurrentDialog(dialogContext, _SummaryAction.discardAll),
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
            child: Text(context.l10n.discardClose),
          ),
        ],
      );
    },
  );

  if (!context.mounted) return;

  switch (action) {
    case null:
    case _SummaryAction.cancel:
      return; // no-op

    case _SummaryAction.discardAll:
      await close();
      return;

    case _SummaryAction.review:
      break; // fall through to step 5
  }

  // --- 5. Sequential per-tab review ------------------------------------------
  for (final tab in dirty) {
    if (!context.mounted || !review.validate()) return;
    if (!review.isDirty(tab.tabId)) continue;

    final title = tab.titleWithFallback(context.l10n.newRequest);
    final perTabAction = await showResponsiveDialog<_PerTabAction>(
      context,
      handleEscape: true,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        return ResponsiveDialogScaffold(
          title: Text(context.l10n.saveChanges(title)),
          content: Text(context.l10n.howToHandle),
          actions: [
            TextButton(
              onPressed: () => dismissCurrentDialog(
                dialogContext,
                _PerTabAction.cancelReview,
              ),
              child: Text(context.l10n.cancelReview),
            ),
            TextButton(
              onPressed: () =>
                  dismissCurrentDialog(dialogContext, _PerTabAction.discard),
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.error,
              ),
              child: Text(context.l10n.discard),
            ),
            TextButton(
              onPressed: () =>
                  dismissCurrentDialog(dialogContext, _PerTabAction.save),
              child: Text(context.l10n.save),
            ),
          ],
        );
      },
    );

    if (!context.mounted) return;

    switch (perTabAction) {
      case null:
      case _PerTabAction.cancelReview:
        return; // abort — panel stays

      case _PerTabAction.discard:
        continue; // skip this tab, move on

      case _PerTabAction.save:
        if (!review.validate()) return;
        if (!review.isDirty(tab.tabId)) continue;
        final saved = await saveTabToCollection(
          context,
          tab.tabId,
          review: review,
        );
        if (!saved || !context.mounted) return;
    }
  }

  // All tabs reviewed — close the panel
  if (!context.mounted) return;
  await close();
}

enum _SummaryAction { discardAll, review, cancel }

enum _PerTabAction { save, discard, cancelReview }
