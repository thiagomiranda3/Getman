// Shared confirmation for request files, migrations, Postman and OpenAPI.
// The tree and its optional environments have separate recovery queues. An
// import waits for their original writes, never a second attempt or a reload.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/l10n/l10n.dart';

Future<void> importCollectionsWithFeedback(
  BuildContext context,
  List<CollectionNodeEntity> roots, {
  List<EnvironmentEntity> environments = const [],
  Map<String, String> operations = const {},
  Map<String, int> sourceOrder = const {},
  String? success,
  String? warning,
}) async {
  if (!context.mounted) return;
  final tree = context.read<CollectionsBloc>();
  final envs = environments.isEmpty ? null : context.read<EnvironmentsBloc>();
  if (tree.isClosed || envs?.isClosed == true) return;
  final strings = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final accepted = Completer<bool>();
  final saved = Completer<bool>();
  tree.add(
    ImportCollections(
      roots,
      operations: operations,
      sourceOrder: sourceOrder,
      accepted: accepted,
      saved: saved,
    ),
  );
  if (!await accepted.future) {
    if (!tree.isClosed) showAppSnackBarVia(messenger, strings.importRejected);
    return;
  }

  Completer<bool>? batch;
  if (envs != null) {
    if (envs.isClosed) return;
    batch = Completer<bool>();
    envs.add(ImportEnvironments(environments, saved: batch));
  }
  final treeSaved = await saved.future;
  final envsSaved = batch == null || await batch.future;
  if (tree.isClosed || envs?.isClosed == true) return;

  // A replacement or deletion while the write was pending supersedes this
  // notice. The persistent recovery banner still covers any failed writes.
  final current = tree.state.collections.map((root) => root.id).toSet();
  if (!roots.every((root) => current.contains(root.id))) return;
  final complete = treeSaved && envsSaved;
  // The user may already have retried the failed part while the other
  // write was in flight. Never point them at a Retry action that is gone.
  if (!complete &&
      (treeSaved || !tree.state.saveFailed) &&
      (envsSaved || envs?.state.saveFailed != true)) {
    if (warning != null) showAppSnackBarVia(messenger, warning);
    return;
  }
  final message = complete
      ? success ?? strings.importedCollection(roots.single.name)
      : strings.importPendingSave;
  showAppSnackBarVia(
    messenger,
    warning == null ? message : '$message\n$warning',
    routine: complete && warning == null,
  );
}
