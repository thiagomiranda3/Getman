// Manage-environments dialog: list + detail editor side-by-side (wide) or a
// two-page list/detail flow (narrow), plus Postman import/export.
//
// Gotchas: deleting the ACTIVE environment dispatches
// UpdateActiveEnvironmentId(null) on SettingsBloc right after the delete --
// this dialog holds both blocs, so it is the coordinator (bloc-to-bloc
// coupling is deliberately avoided). AddEnvironment's entity is built here
// so its id is known before the bloc processes the event.
//
// The delete-UNDO snackbar (_deleteEnvironment) is shown via a
// ScaffoldMessenger hosted INSIDE this dialog's own widget tree (see
// build() below), never the base page's. This dialog stays open (modal)
// after a delete, and its modal barrier sits on top of the Overlay entry
// the base page's Scaffold uses to paint ITS ScaffoldMessenger's snackbars
// -- so a snackbar shown through the outer/page messenger is visually
// present but unreachable: taps land on the barrier's render chain, not the
// snackbar (confirmed by hit-testing; not an animation/timing issue, so
// extra pumping/dispatch flags never help). Hosting the messenger locally
// puts the snackbar inside this dialog's OWN overlay entry, above its own
// barrier, so it stays tappable while the dialog remains open. The wide
// (AlertDialog) path has no Scaffold of its own, so build() adds a
// transparent one purely to give the messenger something to paint into --
// AlertDialog self-centers via Align regardless of that ancestor's size, so
// there is no visual change. The narrow (fullscreen) path already has its
// own Scaffold and reuses it directly.

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/core/utils/postman/postman_environment_mapper.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/environments/presentation/widgets/environment_editor.dart';
import 'package:getman/features/environments/presentation/widgets/environment_list_tile.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/l10n/l10n.dart';

class EnvironmentsDialog extends StatefulWidget {
  const EnvironmentsDialog({super.key});

  static Future<void> show(BuildContext context) {
    final envsBloc = context.read<EnvironmentsBloc>();
    final settingsBloc = context.read<SettingsBloc>();
    return showResponsiveDialog<void>(
      context,
      builder: (dialogContext) => MultiBlocProvider(
        providers: [
          BlocProvider.value(value: envsBloc),
          BlocProvider.value(value: settingsBloc),
        ],
        child: const EnvironmentsDialog(),
      ),
    );
  }

  @override
  State<EnvironmentsDialog> createState() => _EnvironmentsDialogState();
}

class _EnvironmentsDialogState extends State<EnvironmentsDialog> {
  String? _selectedId;

  @override
  Widget build(BuildContext context) {
    // Dialog-local ScaffoldMessenger -- see the file header for why this
    // exists. `Builder` re-derives `context` below the messenger so every
    // descendant (including `_deleteEnvironment`'s `ScaffoldMessenger.of`
    // lookup) resolves THIS messenger, not the base page's.
    return ScaffoldMessenger(
      child: Builder(
        builder: (context) => BlocBuilder<EnvironmentsBloc, EnvironmentsState>(
          buildWhen: (p, n) => p.environments != n.environments,
          builder: (context, state) {
            final environments = state.environments;
            // Reconcile selection with the live list.
            if (_selectedId != null &&
                environments.every((e) => e.id != _selectedId)) {
              _selectedId = null;
            }
            final isFullscreen = context.isDialogFullscreen;
            // Wide: auto-select first so the editor pane shows something.
            // Narrow: start at the list page; don't auto-push to detail.
            if (!isFullscreen) {
              _selectedId ??= environments.isNotEmpty
                  ? environments.first.id
                  : null;
            }
            final selected = environments.firstWhereOrNull(
              (e) => e.id == _selectedId,
            );

            if (isFullscreen) {
              // Already Scaffold-rooted; that Scaffold is what the
              // ScaffoldMessenger above needs to host the snackbar.
              return _buildNarrow(context, environments, selected);
            }
            // Bare AlertDialog -- wrap in a transparent Scaffold purely so
            // the messenger has somewhere to paint (no visual change).
            return Scaffold(
              backgroundColor: Colors.transparent,
              body: _buildWide(context, environments, selected),
            );
          },
        ),
      ),
    );
  }

  Widget _buildWide(
    BuildContext context,
    List<EnvironmentEntity> environments,
    EnvironmentEntity? selected,
  ) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return AlertDialog(
      title: Text(context.l10n.environments),
      content: SizedBox(
        width: layout.dialogWidth * 2.2,
        height: 420,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 220,
              child: _listPane(
                context,
                environments,
                onItemTap: (env) => setState(() => _selectedId = env.id),
              ),
            ),
            SizedBox(width: layout.sectionSpacing),
            Expanded(
              child: selected == null
                  ? Center(
                      child: Text(
                        context.l10n.selectEnvironment,
                        style: TextStyle(
                          fontSize: layout.fontSizeNormal,
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.6,
                          ),
                        ),
                      ),
                    )
                  : EnvironmentEditor(
                      key: ValueKey(selected.id),
                      environment: selected,
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.close),
        ),
      ],
    );
  }

  Widget _buildNarrow(
    BuildContext context,
    List<EnvironmentEntity> environments,
    EnvironmentEntity? selected,
  ) {
    final showDetail = selected != null;
    final theme = Theme.of(context);

    // Intercept system back when a detail page is open so it pops to the list
    // rather than dismissing the whole dialog.
    return PopScope(
      canPop: !showDetail,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (showDetail) setState(() => _selectedId = null);
      },
      child: Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        appBar: AppBar(
          leading: IconButton(
            icon: Icon(showDetail ? Icons.arrow_back : Icons.close),
            onPressed: () {
              if (showDetail) {
                setState(() => _selectedId = null);
              } else {
                unawaited(Navigator.of(context).maybePop());
              }
            },
          ),
          title: Text(
            showDetail
                ? selected.name.toUpperCase()
                : context.l10n.environments,
          ),
        ),
        body: SafeArea(
          child: showDetail
              ? Padding(
                  padding: EdgeInsets.all(context.appLayout.pagePadding),
                  child: EnvironmentEditor(
                    key: ValueKey(selected.id),
                    environment: selected,
                  ),
                )
              : Padding(
                  padding: EdgeInsets.all(context.appLayout.pagePadding),
                  child: _listPane(
                    context,
                    environments,
                    onItemTap: (env) => setState(() => _selectedId = env.id),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _listPane(
    BuildContext context,
    List<EnvironmentEntity> environments, {
    required ValueChanged<EnvironmentEntity> onItemTap,
  }) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                context.l10n.list,
                style: TextStyle(
                  fontSize: layout.fontSizeNormal,
                  fontWeight: context.appTypography.titleWeight,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
            context.appDecoration.wrapInteractive(
              child: IconButton(
                icon: Icon(Icons.file_upload, size: layout.iconSize),
                tooltip: context.l10n.importPostman,
                onPressed: () => _importEnvironments(context),
              ),
            ),
            context.appDecoration.wrapInteractive(
              child: IconButton(
                icon: Icon(Icons.file_download, size: layout.iconSize),
                tooltip: context.l10n.exportEnvs,
                onPressed: environments.isEmpty
                    ? null
                    : () => _exportAllEnvironments(context, environments),
              ),
            ),
            context.appDecoration.wrapInteractive(
              child: IconButton(
                key: const ValueKey('new_environment_button'),
                icon: Icon(Icons.add, size: layout.iconSize),
                tooltip: context.l10n.newEnv,
                onPressed: () => _createEnvironment(context),
              ),
            ),
          ],
        ),
        SizedBox(height: layout.tabSpacing),
        Expanded(
          child: context.appDecoration.frost(
            context,
            borderRadius: BorderRadius.circular(context.appShape.panelRadius),
            child: Container(
              decoration: context.appDecoration.panelBox(context, offset: 0),
              child: environments.isEmpty
                  ? Center(
                      child: Padding(
                        padding: EdgeInsets.all(layout.pagePadding),
                        child: Text(
                          context.l10n.noEnvs,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: layout.fontSizeNormal,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.6,
                            ),
                          ),
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: environments.length,
                      itemBuilder: (context, index) {
                        final env = environments[index];
                        final isSelected = env.id == _selectedId;
                        return EnvironmentListTile(
                          environment: env,
                          isSelected: isSelected,
                          onTap: () => onItemTap(env),
                          onDelete: () => _deleteEnvironment(context, env),
                          onExport: () => _exportEnvironment(context, env),
                        );
                      },
                    ),
            ),
          ),
        ),
      ],
    );
  }

  void _createEnvironment(BuildContext context) {
    final bloc = context.read<EnvironmentsBloc>();
    unawaited(
      NamePromptDialog.show(
        context,
        title: context.l10n.newEnv,
        hintText: context.l10n.envName,
        confirmLabel: context.l10n.create,
        onConfirm: (name) {
          // Build the entity here so its id is known before the bloc processes
          // the event — reading bloc.state right after add() would race.
          final environment = EnvironmentEntity(name: name);
          bloc.add(AddEnvironment(environment));
          setState(() => _selectedId = environment.id);
        },
      ),
    );
  }

  /// Environments keep the ConfirmDialog (bulk destruction of a variable set)
  /// and gain a 5s UNDO snackbar after (A1). The captured entity is complete
  /// (variables + secretKeys), so AddEnvironment IS the restore — the bloc's
  /// name-sorted insert puts it back in place. If the deleted environment was
  /// active, UNDO also re-activates it.
  void _deleteEnvironment(BuildContext context, EnvironmentEntity env) {
    final envsBloc = context.read<EnvironmentsBloc>();
    final settingsBloc = context.read<SettingsBloc>();
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.l10n;
    unawaited(
      ConfirmDialog.show(
        context,
        title: context.l10n.deleteEnvQuestion,
        message: context.l10n.deleteEnvWarning(env.name),
        onConfirm: () {
          final wasActive =
              settingsBloc.state.settings.activeEnvironmentId == env.id;
          envsBloc.add(DeleteEnvironment(env.id));
          if (wasActive) {
            settingsBloc.add(const UpdateActiveEnvironmentId(null));
          }
          if (_selectedId == env.id) {
            setState(() => _selectedId = null);
          }
          showAppSnackBarVia(
            messenger,
            strings.deletedNamed(env.name),
            actionLabel: strings.undo,
            duration: const Duration(seconds: 5),
            onAction: () {
              envsBloc.add(AddEnvironment(env));
              if (wasActive) {
                settingsBloc.add(UpdateActiveEnvironmentId(env.id));
              }
            },
          );
        },
      ),
    );
  }

  Future<void> _importEnvironments(BuildContext context) {
    final bloc = context.read<EnvironmentsBloc>();
    return importJsonFilesWithFeedback<EnvironmentEntity>(
      context,
      parse: PostmanEnvironmentMapper.fromJson,
      onImported: (imported) {
        bloc.add(ImportEnvironments(imported));
        if (mounted) setState(() => _selectedId = imported.first.id);
      },
      noun: context.l10n.environmentNoun,
    );
  }

  Future<void> _exportEnvironment(BuildContext context, EnvironmentEntity env) {
    return saveJsonFileWithFeedback(
      context,
      jsonString: compute(PostmanEnvironmentMapper.toJson, env),
      fileName: '${slugFilename(env.name)}.postman_environment.json',
      dialogTitle: context.l10n.exportEnvTitle,
    );
  }

  Future<void> _exportAllEnvironments(
    BuildContext context,
    List<EnvironmentEntity> envs,
  ) {
    return saveJsonFileWithFeedback(
      context,
      jsonString: compute(PostmanEnvironmentMapper.toJsonAll, envs),
      fileName: 'environments.postman_environments.json',
      dialogTitle: context.l10n.exportEnvs,
    );
  }
}
