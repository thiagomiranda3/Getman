// Delete a confirmed environment from the dialog or desktop command. Resolve
// the live ID at confirmation. SettingsBloc orders the selection with other
// choices, including ones made while the deletion is still pending.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environment_writes.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/l10n/l10n.dart';

void deleteEnvironmentWithUndo(
  BuildContext context,
  EnvironmentEntity environment, {
  bool Function()? canDelete,
}) {
  final envs = context.read<EnvironmentsBloc>();
  final settings = context.read<SettingsBloc>();
  final messenger = ScaffoldMessenger.of(context);
  final strings = context.l10n;
  final id = environment.id;
  EnvironmentEntity? current() =>
      envs.state.environments.firstWhereOrNull((row) => row.id == id);

  unawaited(
    ConfirmDialog.show(
      context,
      title: strings.deleteEnvQuestion,
      message: strings.deleteEnvWarning(environment.name),
      onConfirm: () {
        if (!messenger.mounted || envs.isClosed || settings.isClosed) return;
        final live = current();
        if (live == null || canDelete?.call() == false) return;
        final selection = ClearDeletedEnvironmentSelection(id);
        final undo = EnvironmentUndo();
        envs.add(DeleteEnvironment(id, undo: undo));
        settings.add(selection);

        showAppSnackBarVia(
          messenger,
          strings.deletedNamed(live.name),
          actionLabel: strings.undo,
          duration: const Duration(seconds: 5),
          onAction: () async {
            final removed = await undo.removed;
            if (removed == null || envs.isClosed || current() != null) return;
            envs.add(AddEnvironment(removed, restoring: true));
            if (!settings.isClosed) {
              settings.add(RestoreEnvironmentSelection(selection));
            }
          },
        );
      },
    ),
  );
}
