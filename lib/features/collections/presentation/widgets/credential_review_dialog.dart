// Both export entry points and workspace review present the same masked list.
// Re-read by id before changing anything and refuse stale dialog decisions.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/credential_review.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/widgets/reviewed_collections.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:uuid/uuid.dart';

Future<void> reviewCredentials(
  BuildContext context,
  List<CollectionNodeEntity> selection,
) async {
  final bloc = context.read<CollectionsBloc>();
  final forest = bloc.state.collections;
  final findings = CredentialReview.scan(selection).toList();
  final affected = findings.map((e) => e.id).toSet();
  final s = context.l10n;
  final rootIds = forest.where((n) => !n.isFolder).map((n) => n.id).toSet();
  final report = [
    s.credentialHint,
    s.credentialRowsHint,
    if (affected.any(rootIds.contains)) s.credentialRoot,
    for (final f in findings.take(30)) '${f.path} · ${f.field} · ••••',
    if (findings.length > 30) '+${findings.length - 30}',
  ].join('\n');
  // Root requests have no folder in which to keep a secret. Let the user
  // change these manually rather than silently creating a new hierarchy.
  affected.removeAll(rootIds);
  final canMove = affected.isNotEmpty;
  final messenger = ScaffoldMessenger.of(context);
  var confirmed = false;
  await ConfirmDialog.show(
    context,
    title: s.credentialTitle,
    message: report,
    destructive: false,
    confirmLabel: canMove ? s.credentialReplace : s.close,
    onConfirm: () => confirmed = true,
  );
  if (!confirmed || !canMove || bloc.isClosed) return;
  if (!identical(bloc.state.collections, forest)) {
    if (messenger.mounted) showAppSnackBarVia(messenger, s.credentialBlocked);
    return;
  }
  final prefix = const Uuid().v4().replaceAll('-', '').substring(0, 12);
  final applied = await replaceReviewedCollections(
    bloc,
    before: forest,
    next: CredentialReview.move(forest, affected, prefix),
    keepWorkspace: true,
  );
  if (!applied && messenger.mounted) {
    showAppSnackBarVia(messenger, s.credentialBlocked);
  }
}
