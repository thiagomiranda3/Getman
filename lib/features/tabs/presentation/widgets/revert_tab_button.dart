// Small revert-changes icon beside the URL bar's save button (A4). Visible
// ONLY when the tab is dirty AND linked to a collection node whose saved
// config still exists — that saved config is the TabDirtyChecker baseline and
// rides on the RevertTab event (the bloc holds no collections reference).
// Confirms via ConfirmDialog before dispatching; response + time-travel
// timeline survive the revert (bloc-side guarantee).
//
// Owns its rebuilds: UrlBar's builder deliberately does NOT rebuild on
// url/body edits (perf), so this widget carries its own narrow buildWhen +
// BlocSelector — the same selector shape as RequestTabChip's dirty star.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';

class RevertTabButton extends StatelessWidget {
  const new({
    required this.tabId,
    required this.iconSize,
    required this.gap,
    super.key,
  });

  final String tabId;

  /// Sizing comes from the URL bar's layout-derived locals so the icon
  /// matches its neighbors exactly (theme adherence: values originate from
  /// AppLayout in url_bar.dart, never literals here).
  final double iconSize;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<TabsBloc, TabsState>(
      // Visibility depends only on config + link — never rebuild on response
      // arrival / isSending (mirrors RequestTabChip's buildWhen).
      buildWhen: (prev, next) {
        final p = prev.tabs.byId(tabId);
        final n = next.tabs.byId(tabId);
        if (identical(p, n)) return false;
        if (p == null || n == null) return p != n;
        return p.config != n.config || p.collectionNodeId != n.collectionNodeId;
      },
      builder: (context, state) {
        final tab = state.tabs.byId(tabId);
        final nodeId = tab?.collectionNodeId;
        if (tab == null || nodeId == null) return const SizedBox.shrink();
        return BlocSelector<
          CollectionsBloc,
          CollectionsState,
          HttpRequestConfigEntity?
        >(
          selector: (collState) => collState.configById[nodeId],
          builder: (context, savedConfig) {
            // Same predicate as TabDirtyChecker for a linked tab with a
            // surviving node; a vanished node hides the icon (nothing to
            // revert TO).
            final revert = tabRevertAction(context, tab, savedConfig);
            // Keep the button's actual themed footprint, including its tap
            // target. A fixed width would drift across platforms and themes.
            final theme = Theme.of(context);
            return Visibility(
              visible: revert != null,
              maintainSize: true,
              maintainState: true,
              maintainAnimation: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  context.appDecoration.wrapInteractive(
                    child: IconButton(
                      key: const ValueKey('revert_tab_button'),
                      icon: Icon(
                        Icons.settings_backup_restore,
                        color: theme.colorScheme.secondary,
                        size: iconSize,
                      ),
                      tooltip: context.l10n.revertLabel,
                      onPressed: revert,
                    ),
                  ),
                  SizedBox(width: gap),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// Capture the displayed draft when the affordance is built, not when a
/// possibly stale menu entry is selected.
VoidCallback? tabRevertAction(
  BuildContext context,
  HttpRequestTabEntity tab,
  HttpRequestConfigEntity? savedConfig,
) {
  if (savedConfig == null || tab.config == savedConfig) return null;
  final target = context.read<TabsBloc>().openRevision(tab);
  return () => _confirmTabRevert(context, target, savedConfig);
}

void _confirmTabRevert(
  BuildContext context,
  OpenTabRevision target,
  HttpRequestConfigEntity savedConfig,
) {
  final tabs = context.read<TabsBloc>();
  final collections = context.read<CollectionsBloc>();
  final messenger = ScaffoldMessenger.of(context);
  final s = context.l10n;
  void changed() => showAppSnackBarVia(messenger, s.revertChanged);
  HttpRequestConfigEntity? readSaved(String id) =>
      collections.isClosed ? null : collections.state.configById[id];

  // A context menu may already be stale before the dialog even opens.
  final tab = tabs.state.findTab(target.tabId);
  if (tab == null ||
      tabs.openRevision(tab) != target ||
      collections.state.configById[target.nodeId] != savedConfig) {
    changed();
    return;
  }

  unawaited(
    ConfirmDialog.show(
      context,
      title: s.revertQuestion,
      message: s.discardQuestion,
      confirmLabel: s.revert,
      onConfirm: () async {
        await collections.waitForPendingEdits();
        if (!messenger.mounted) return;
        if (tabs.isClosed) return changed();
        final accepted = Completer<bool>();
        tabs.add(
          RevertTab(
            target: target,
            savedConfig: savedConfig,
            readSaved: readSaved,
            accepted: accepted,
          ),
        );
        if (!await accepted.future) changed();
      },
    ),
  );
}
