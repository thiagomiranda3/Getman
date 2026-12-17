// Lists `git stash` entries with pop/drop actions. Without this, a stash
// Getman creates (e.g. from the "uncommitted changes" branch-switch guard)
// would be invisible work the user could never get back to.
//
// Gotcha: StashInfo.index is positional and shifts on every pop/drop, so
// the list is always re-read from bloc state (never cached) and row
// actions disable while an op is in flight — combined with the bloc
// dropping events received while busy, no action ever fires against a
// stale index.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_state.dart';
import 'package:getman/l10n/l10n.dart';

/// Lists `git stash` entries with pop/drop. Without this, a stash Getman
/// creates would be invisible work the user cannot get back to.
class StashListDialog {
  const StashListDialog._();

  static Future<void> show(BuildContext context, {required String root}) {
    final bloc = context.read<GitSyncBloc>();
    return showResponsiveDialog<void>(
      context,
      builder: (_) => BlocProvider<GitSyncBloc>.value(
        value: bloc,
        child: StashListBody(root: root),
      ),
    );
  }
}

/// The dialog content (public for widget testing).
///
/// `StashInfo.index` is positional and shifts on every pop/drop, so the list
/// is re-read from bloc state on every rebuild (via [BlocBuilder]) and the
/// row actions are disabled while an op is in flight. Combined with the bloc
/// dropping any event received while busy, no action can ever run against a
/// stale index captured from an earlier snapshot.
class StashListBody extends StatelessWidget {
  const StashListBody({required this.root, super.key});
  final String root;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return BlocBuilder<GitSyncBloc, GitSyncState>(
      buildWhen: (before, after) =>
          before.branch.stashes != after.branch.stashes ||
          before.isBusy != after.isBusy,
      builder: (context, state) {
        final stashes = state.branch.stashes;
        final busy = state.isBusy;
        return ResponsiveDialogScaffold(
          title: const Text('STASHES'),
          content: SizedBox(
            width: layout.dialogWidth,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: layout.settingsDialogHeight,
              ),
              child: stashes.isEmpty
                  ? Text(context.l10n.noStashes)
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: stashes.length,
                      itemBuilder: (context, i) {
                        final s = stashes[i];
                        return ListTile(
                          dense: true,
                          title: Text(
                            s.message,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                key: ValueKey('stash_pop_${s.index}'),
                                onPressed: busy
                                    ? null
                                    : () => context.read<GitSyncBloc>().add(
                                        PopStash(root, s.index),
                                      ),
                                child: Text(context.l10n.popStash),
                              ),
                              TextButton(
                                key: ValueKey('stash_drop_${s.index}'),
                                onPressed: busy
                                    ? null
                                    : () => _confirmDrop(context, s.index),
                                child: Text(context.l10n.drop),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: Text(context.l10n.close),
            ),
          ],
        );
      },
    );
  }

  void _confirmDrop(BuildContext context, int index) {
    final bloc = context.read<GitSyncBloc>();
    unawaited(
      ConfirmDialog.show(
        context,
        title: context.l10n.dropStash,
        message: context.l10n.dropWarning,
        confirmLabel: context.l10n.drop,
        onConfirm: () => bloc.add(DropStash(root, index)),
      ),
    );
  }
}
