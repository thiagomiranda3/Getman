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
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/l10n/l10n.dart';

Future<void> importCollectionsWithFeedback(
  BuildContext context,
  List<CollectionNodeEntity> roots, {
  required CollectionActionOrigin origin,
  ValueChanged<bool>? onAccepted,
  bool Function()? canApply,
  List<EnvironmentEntity> environments = const [],
  Map<String, String> operations = const {},
  Map<String, int> sourceOrder = const {},
  String? success,
  String? warning,
}) async {
  if (!context.mounted ||
      !identical(context.read<CollectionsBloc>(), origin.bloc)) {
    onAccepted?.call(false);
    return;
  }
  final tree = origin.bloc;
  final envs = environments.isEmpty ? null : context.read<EnvironmentsBloc>();
  if (tree.isClosed || envs?.isClosed == true) {
    onAccepted?.call(false);
    return;
  }
  final strings = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final saved = Completer<bool>();
  final conflict = await origin.confirm(
    strings.importRejected,
    (current, accepted) => ImportCollections(
      roots,
      operations: operations,
      sourceOrder: sourceOrder,
      canApply: () =>
          current() && envs?.isClosed != true && canApply?.call() != false,
      accepted: accepted,
      saved: saved,
    ),
  );
  // An editable preview dismisses on acceptance, independently of storage.
  // A rejection stays in that preview so its source text remains accessible.
  onAccepted?.call(conflict == null);
  if (conflict != null) {
    if (onAccepted == null && !tree.isClosed) {
      showAppSnackBarVia(messenger, conflict);
    }
    return;
  }

  Completer<bool>? batch;
  if (envs != null) {
    if (!origin.current() || envs.isClosed) return;
    batch = Completer<bool>();
    envs.add(
      ImportEnvironments(environments, canApply: origin.current, saved: batch),
    );
  }
  final treeSaved = await saved.future;
  final envsSaved = batch == null || await batch.future;
  if (!origin.current() || envs?.isClosed == true) return;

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
