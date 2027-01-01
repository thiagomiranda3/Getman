// Manage-environments dialog: list + detail editor side-by-side (wide) or a
// two-page list/detail flow (narrow), plus Postman import/export.
//
// The shared delete action coordinates both blocs. SettingsBloc clears the
// active environment only if it still matches, and Undo honors later choices.
// AddEnvironment's entity is built here
// so its id is known before the bloc processes the event.
//
// The delete-UNDO snackbar (deleteEnvironmentWithUndo) is shown via a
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
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/ui/widgets/sidebar_search_field.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/core/utils/postman/postman_environment_mapper.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/environments/presentation/widgets/delete_environment_with_undo.dart';
import 'package:getman/features/environments/presentation/widgets/environment_editor.dart';
import 'package:getman/features/environments/presentation/widgets/environment_list_tile.dart';
import 'package:getman/features/home/presentation/widgets/exit_flush_guard.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/l10n/l10n.dart';

class EnvironmentsDialog extends StatefulWidget {
  const new({super.key});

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
  // Both layouts share this position. If rows disappeared while editing,
  // clamp it in the list's first layout, before painting an empty page.
  final _listScroll = SidebarScrollController(SidebarListSession());

  String? _selectedId;
  bool _importing = false;
  bool _unfinished = false;
  bool _confirming = false;

  // Simply widening the phone list previews the first environment. Resume
  // the list when it narrows again unless the user chose or used a detail.
  bool _resumeList = false;

  void _setSelection(String? id) {
    _selectedId = id;
    _resumeList = id == null;
  }

  // A resize can move the same open editor between a pane and a page.
  // Reparent it with drafts and local Undo intact. Switching environments
  // deliberately replaces the keyed child and retires its actions.
  final GlobalKey _editorKey = GlobalKey();

  Widget _editor(EnvironmentEntity selected) => Focus(
    key: _editorKey,
    canRequestFocus: false,
    includeSemantics: false,
    onFocusChange: (focused) {
      if (focused) _resumeList = false;
    },
    child: Listener(
      onPointerDown: (_) => _resumeList = false,
      child: EnvironmentEditor(
        key: ValueKey(selected.id),
        environment: selected,
        onDraftChanged: (unfinished) {
          if (_selectedId == selected.id) _unfinished = unfinished;
        },
      ),
    ),
  );

  @override
  void dispose() {
    _listScroll.dispose();
    super.dispose();
  }

  // All valid edits autosave. A row the map cannot represent exists only
  // in this editor, so only leaving that editor needs a decision.
  Future<void> _beforeLeaving(VoidCallback leave) async {
    if (!mounted || _confirming || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (!_unfinished) {
      leave();
      return;
    }
    final source = _selectedId;
    final s = context.l10n;
    _confirming = true;
    try {
      await ConfirmDialog.show(
        context,
        title: s.unsaved,
        message: s.discardDraftQuestion,
        cancelLabel: s.keepEditing,
        confirmLabel: s.discard,
        focusCancel: true,
        onConfirm: () {
          if (mounted &&
              _unfinished &&
              source == _selectedId &&
              ModalRoute.of(context)?.isCurrent == true) {
            leave();
          }
        },
      );
    } finally {
      _confirming = false;
    }
  }

  void _select(String? id) {
    if (_selectedId == id) {
      // Choosing the previewed row also counts as an explicit selection.
      _resumeList = id == null;
      return;
    }
    unawaited(
      _beforeLeaving(() {
        if (id == null) {
          if (!context.isDialogFullscreen) return;
        } else if (context.read<EnvironmentsBloc>().state.environments.every(
          (env) => env.id != id,
        )) {
          return;
        }
        setState(() {
          _unfinished = false;
          _setSelection(id);
        });
      }),
    );
  }

  void _back() {
    if (context.isDialogFullscreen && _selectedId != null) {
      _select(null);
    } else {
      unawaited(_beforeLeaving(() => dismissCurrentDialog(context)));
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    final input = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<EditableText>();
    if (input?.controller.value.composing.isCollapsed == false) {
      return KeyEventResult.skipRemainingHandlers;
    }
    if (event is KeyDownEvent) _back();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _back();
    },
    child: Focus(
      canRequestFocus: false,
      includeSemantics: false,
      onKeyEvent: _onKey,
      child: _dialog(),
    ),
  );

  Widget _dialog() {
    // Dialog-local ScaffoldMessenger -- see the file header for why this
    // exists. `Builder` re-derives `context` below the messenger so every
    // descendant, including deleteEnvironmentWithUndo, resolves the
    // dialog's own messenger.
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
              _unfinished = false;
            }
            final isFullscreen = context.isDialogFullscreen;
            // Wide: auto-select first so the editor pane shows something.
            // Narrow: start at the list page; don't auto-push to detail.
            if (isFullscreen) {
              if (_resumeList && !_unfinished) _selectedId = null;
              _resumeList = _selectedId == null;
            } else {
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
        child: Column(
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 220,
                    child: _listPane(
                      context,
                      environments,
                      onItemTap: (env) => _select(env.id),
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
                        : _editor(selected),
                  ),
                ],
              ),
            ),
            const SaveFailureNotice(preferencesOnly: true),
          ],
        ),
      ),
      actions: [TextButton(onPressed: _back, child: Text(context.l10n.close))],
    );
  }

  Widget _buildNarrow(
    BuildContext context,
    List<EnvironmentEntity> environments,
    EnvironmentEntity? selected,
  ) {
    final showDetail = selected != null;
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      bottomNavigationBar: const SaveFailureNotice(preferencesOnly: true),
      appBar: AppBar(
        leading: IconButton(
          icon: Icon(showDetail ? Icons.arrow_back : Icons.close),
          onPressed: _back,
        ),
        title: Text(
          showDetail ? selected.name.toUpperCase() : context.l10n.environments,
        ),
      ),
      body: SafeArea(
        child: showDetail
            ? Padding(
                padding: EdgeInsets.all(context.appLayout.pagePadding),
                child: _editor(selected),
              )
            : Padding(
                padding: EdgeInsets.all(context.appLayout.pagePadding),
                child: _listPane(
                  context,
                  environments,
                  onItemTap: (env) => _select(env.id),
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
                onPressed: _importing
                    ? null
                    : () => _importEnvironments(context),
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
                      controller: _listScroll,
                      itemCount: environments.length,
                      itemBuilder: (context, index) {
                        final env = environments[index];
                        final isSelected = env.id == _selectedId;
                        return EnvironmentListTile(
                          environment: env,
                          isSelected: isSelected,
                          onTap: () => onItemTap(env),
                          onDelete: () =>
                              deleteEnvironmentWithUndo(context, env),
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
          if (!_unfinished) setState(() => _setSelection(environment.id));
        },
      ),
    );
  }

  Future<void> _importEnvironments(BuildContext context) async {
    if (_importing || !mounted || !context.mounted) return;
    final bloc = context.read<EnvironmentsBloc>();
    if (bloc.isClosed) return;
    setState(() => _importing = true);
    try {
      await importJsonFilesWithFeedback<EnvironmentEntity>(
        context,
        parse: PostmanEnvironmentMapper.fromJson,
        save: (imported) async {
          if (bloc.isClosed) return null;
          final saved = Completer<bool>();
          bloc.add(ImportEnvironments(imported, saved: saved));
          final result = await saved.future;
          // A newer edit can recover the row before this attempt returns.
          if (bloc.isClosed || (!result && !bloc.state.saveFailed)) return null;
          return result;
        },
        onImported: (imported) {
          if (!bloc.isClosed && !_unfinished) {
            setState(() => _setSelection(imported.first.id));
          }
        },
        noun: context.l10n.environmentNoun,
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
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
