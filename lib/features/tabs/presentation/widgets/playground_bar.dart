// Temporary request actions. Applying updates the original tab, while
// Save as new uses the regular collection save flow with the copy's own ID.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/request_time_machine.dart';
import 'package:getman/l10n/l10n.dart';

class PlaygroundBar extends StatelessWidget {
  const PlaygroundBar({required this.tabId, required this.onSave, super.key});
  final String tabId;
  final VoidCallback onSave;
  @override
  Widget build(BuildContext context) {
    final (active, canApply) = context.select<TabsBloc, (bool, bool)>((bloc) {
      final tabs = bloc.state.panels.expand((p) => p.tabs);
      final tab = tabs.byId(tabId);
      final source = tab?.playground;
      return (
        source != null,
        source != null &&
            tab?.isSending == false &&
            tabs.byId(source.tabId)?.isSending == false,
      );
    });
    if (!active) return const SizedBox.shrink();
    final s = context.l10n;
    final bloc = context.read<TabsBloc>();
    final layout = context.appLayout;
    return Padding(
      padding: EdgeInsets.only(bottom: layout.tabSpacing),
      child: Row(
        children: [
          Icon(Icons.science_outlined, size: layout.smallIconSize),
          SizedBox(width: layout.tabSpacing),
          Expanded(
            child: Tooltip(
              message: s.scratchHint,
              child: Text(
                s.playground,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: context.appTypography.titleWeight),
              ),
            ),
          ),
          IconButton(
            tooltip: s.applyOriginal,
            icon: const Icon(Icons.publish_outlined),
            onPressed: !canApply
                ? null
                : () => unawaited(
                    ConfirmDialog.show(
                      context,
                      title: s.applyOriginal,
                      message: s.applyOriginalConfirm,
                      confirmLabel: s.applyOriginal,
                      onConfirm: () => bloc.add(ApplyPlayground(tabId)),
                    ),
                  ),
          ),
          IconButton(
            tooltip: s.workMerge,
            icon: const Icon(Icons.merge),
            onPressed: !canApply
                ? null
                : () => unawaited(mergePlayground(context, tabId)),
          ),
          IconButton(
            tooltip: s.saveNewRequest,
            icon: const Icon(Icons.save_as_outlined),
            onPressed: onSave,
          ),
          IconButton(
            tooltip: s.discard,
            icon: const Icon(Icons.delete_outline),
            onPressed: () => unawaited(
              ConfirmDialog.show(
                context,
                title: s.playground,
                message: s.discardScratch,
                confirmLabel: s.discard,
                onConfirm: () => bloc.add(RemoveTab(tabId)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
