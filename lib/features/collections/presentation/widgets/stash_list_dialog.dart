// Lists `git stash` entries with pop/drop actions. Without this, a stash
// Getman creates (e.g. from the "uncommitted changes" branch-switch guard)
// would be invisible work the user could never get back to.
//
// A row gesture and its confirmation belong to one stash at one position.
// Keep that identity through the bloc and the final Git reflog check.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_state.dart';
import 'package:getman/l10n/l10n.dart';

/// Lists `git stash` entries with pop/drop. Without this, a stash Getman
/// creates would be invisible work the user cannot get back to.
class StashListDialog {
  const new _();

  static Future<void> show(BuildContext context, {required String root}) {
    final bloc = context.read<GitSyncBloc>();
    final branch = bloc.state.branch.current;
    return showResponsiveDialog<void>(
      context,
      builder: (_) => BlocProvider<GitSyncBloc>.value(
        value: bloc,
        child: StashListBody(root: root, branch: branch),
      ),
    );
  }
}

/// The dialog content (public for widget testing).
class StashListBody extends StatefulWidget {
  const new({required this.root, required this.branch, super.key});
  final String? branch;
  final String root;

  @override
  State<StashListBody> createState() => _StashListBodyState();
}

class _StashListBodyState extends State<StashListBody> {
  late final int _connection = context.read<GitSyncBloc>().state.connection;

  bool _branchChanged(GitSyncState state) =>
      state.branch.current != widget.branch || state.branch.rebaseInProgress;

  bool _current(GitSyncState state) =>
      !_branchChanged(state) &&
      state.connection == _connection &&
      (state.root == widget.root ||
          (state.root == null && state.connection == 0));

  @override
  Widget build(BuildContext context) {
    final root = widget.root;
    final layout = context.appLayout;
    return BlocBuilder<GitSyncBloc, GitSyncState>(
      key: ValueKey(root),
      buildWhen: (before, after) =>
          before.connection != after.connection ||
          before.root != after.root ||
          before.branch.current != after.branch.current ||
          before.branch.rebaseInProgress != after.branch.rebaseInProgress ||
          before.branch.stashes != after.branch.stashes ||
          before.isBusy != after.isBusy ||
          (before.status == GitSyncStatus.stashChanged) !=
              (after.status == GitSyncStatus.stashChanged),
      builder: (context, state) {
        final stashes = state.branch.stashes;
        final busy = state.isBusy || !_current(state);
        final bloc = context.read<GitSyncBloc>();
        final route = ModalRoute.of(context);

        // Keep the list context, as the original row can unmount while the
        // confirmation is open. A covered or dismissed list must not act.
        bool active() =>
            context.mounted &&
            route?.isCurrent == true &&
            !bloc.isClosed &&
            _current(bloc.state) &&
            identical(context.read<GitSyncBloc>(), bloc);

        Widget buildRow(BuildContext _, int index) {
          final stash = stashes[index];

          void pop() {
            if (active()) {
              bloc.add(PopStash(root, stash, expectedBranch: widget.branch));
            }
          }

          void confirmDrop() {
            if (!active()) return;
            unawaited(
              ConfirmDialog.show(
                context,
                title: context.l10n.dropStash,
                message: context.l10n.dropWarning,
                confirmLabel: context.l10n.drop,
                onConfirm: () {
                  if (active()) bloc.add(DropStash(root, stash));
                },
              ),
            );
          }

          return ListTile(
            key: ValueKey((stash.index, stash.oid)),
            dense: true,
            // Keep the same button elements and focus across resizes.
            // First move the actions below the subject, then split them
            // vertically if even the labels alone cannot share a line.
            title: OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              spacing: layout.controlSpacing,
              children: [
                Text(
                  stash.message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                OverflowBar(
                  children: [
                    TextButton(
                      key: ValueKey('stash_pop_${stash.index}'),
                      onPressed: busy ? null : pop,
                      child: Text(context.l10n.popStash),
                    ),
                    TextButton(
                      key: ValueKey('stash_drop_${stash.index}'),
                      onPressed: busy ? null : confirmDrop,
                      child: Text(context.l10n.drop),
                    ),
                  ],
                ),
              ],
            ),
          );
        }

        return ResponsiveDialogScaffold(
          title: const Text('STASHES'),
          content: SizedBox(
            width: layout.dialogWidth,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: layout.settingsDialogHeight,
              ),
              child: LayoutBuilder(
                builder: (context, room) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!_current(state) ||
                        state.status == GitSyncStatus.stashChanged)
                      // Keep the notice visible even when the list is scrolled.
                      // Large type must still leave room to reach a stash.
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: room.maxHeight / 2,
                        ),
                        child: SingleChildScrollView(
                          primary: false,
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              _branchChanged(state)
                                  ? context.l10n.stashBranchChanged
                                  : context.l10n.stashSelectionChanged,
                            ),
                          ),
                        ),
                      ),
                    if (_current(state))
                      Flexible(
                        child: stashes.isEmpty
                            ? Text(context.l10n.noStashes)
                            : ListView.builder(
                                shrinkWrap: true,
                                itemCount: stashes.length,
                                itemBuilder: buildRow,
                              ),
                      ),
                  ],
                ),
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
}
