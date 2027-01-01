// Collection search and workspace actions stay outside the tree viewport.
part of 'package:getman/features/collections/presentation/widgets/collections_list.dart';

class _CollectionToolbar extends StatelessWidget {
  const new({required this.controller, required this.onCollapse});
  final TextEditingController controller;
  final VoidCallback onCollapse;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        layout.controlSpacing,
        layout.controlSpacing,
        layout.controlSpacing,
        layout.tabSpacing / 2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _searchRow(context),
          SizedBox(height: layout.tabSpacing / 2),
          const _WorkspaceActions(),
          const Align(
            alignment: AlignmentDirectional.centerStart,
            child: BranchChip(),
          ),
        ],
      ),
    );
  }

  Widget _searchRow(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final empty = context.select<CollectionsBloc, bool>(
      (bloc) => bloc.state.collections.isEmpty,
    );
    return Row(
      children: [
        Expanded(
          child: SidebarSearchField(
            fieldKey: const ValueKey('collections_search_field'),
            controller: controller,
            hint: context.l10n.searchCollections,
            openSearchTooltip: context.l10n.workUniversal,
            onOpenSearch: () => showLibrary(context),
          ),
        ),
        SizedBox(width: layout.tabSpacing),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) {
            final searching = value.text.trim().isNotEmpty;
            return context.appDecoration.wrapInteractive(
              child: IconButton(
                key: const ValueKey('collections_collapse_all'),
                icon: Icon(Icons.unfold_less, size: layout.iconSize),
                color: theme.colorScheme.onSurface,
                tooltip: searching
                    ? context.l10n.collapseSearch
                    : context.l10n.collapseAll,
                onPressed: searching || empty ? null : onCollapse,
              ),
            );
          },
        ),
      ],
    );
  }
}

class _WorkspaceActions extends StatefulWidget {
  const new();

  @override
  State<_WorkspaceActions> createState() => _WorkspaceActionsState();
}

class _WorkspaceActionsState extends State<_WorkspaceActions> {
  CollectionActionOrigin? _menuOrigin;

  Future<void> _importCollections(
    BuildContext context,
    CollectionActionOrigin origin,
  ) async {
    final batch = await pickJsonFiles(
      context,
      parse: _parsePostmanCollection,
      canApply: origin.current,
    );
    if (batch == null || !context.mounted) return;
    final strings = context.l10n;
    await importCollectionsWithFeedback(
      context,
      batch.imported,
      origin: origin,
      success: strings.imported(batch.imported.length, strings.collectionNoun),
      warning: batch.failures.isEmpty
          ? null
          : '${strings.workSkipped} · ${batch.failures.join('; ')}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Row(
      children: [
        const Expanded(child: _NewFolderButton()),
        context.appDecoration.wrapInteractive(
          child: PopupMenuButton<String>(
            position: PopupMenuPosition.under,
            offset: Offset(0, layout.tabSpacing),
            icon: Icon(
              Icons.file_upload,
              size: layout.iconSize,
              color: theme.colorScheme.onSurface,
            ),
            tooltip: context.l10n.importAction,
            color: theme.colorScheme.surface,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(context.appShape.panelRadius),
              side: BorderSide(
                color: theme.dividerColor,
                width: layout.borderThick,
              ),
            ),
            onOpened: () => _menuOrigin = CollectionActionOrigin.of(context),
            onCanceled: () => _menuOrigin = null,
            onSelected: (val) {
              final origin = _menuOrigin;
              _menuOrigin = null;
              if (origin == null || !origin.current()) return;
              switch (val) {
                case 'review':
                case 'insomnia':
                case 'postman3':
                case 'bruno':
                  unawaited(showMigration(context, val));
                case 'attach':
                  unawaited(showOpenApiSync(context, attach: true));
                case 'sync':
                  unawaited(showOpenApiSync(context));
                case 'postman':
                  unawaited(_importCollections(context, origin));
                case 'openapi':
                  SpecImportDialog.openImporter(context);
              }
            },
            itemBuilder: (context) => [
              actionMenuItem(
                context,
                'postman',
                context.l10n.fromPostman,
                Icons.file_upload_outlined,
              ),
              actionMenuItem(
                context,
                'openapi',
                context.l10n.fromOpenApi,
                Icons.description_outlined,
              ),
              actionMenuItem(
                context,
                'review',
                context.l10n.migrationReview,
                Icons.preview_outlined,
              ),
              if (!kIsWeb)
                actionMenuItem(
                  context,
                  'bruno',
                  'Bruno · OpenCollection',
                  Icons.folder_open,
                ),
              actionMenuItem(
                context,
                'insomnia',
                'Insomnia · YAML v5',
                Icons.description_outlined,
              ),
              actionMenuItem(
                context,
                'sync',
                context.l10n.migrationSync,
                Icons.sync,
              ),
              actionMenuItem(
                context,
                'attach',
                context.l10n.specReviewAttach,
                Icons.link,
              ),
              if (!kIsWeb)
                actionMenuItem(
                  context,
                  'postman3',
                  context.l10n.specReviewPostman,
                  Icons.folder_open,
                ),
            ],
          ),
        ),
        SizedBox(width: layout.tabSpacing),
        const ReviewChangesButton(),
      ],
    );
  }
}

class _NewFolderButton extends StatelessWidget {
  const new();

  void _create(BuildContext context) {
    final bloc = context.read<CollectionsBloc>();
    unawaited(
      showNewFolderDialog(context, bloc, confirmLabel: context.l10n.create),
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return LayoutBuilder(
      builder: (context, constraints) {
        final icon = Icon(
          Icons.create_new_folder_outlined,
          size: layout.iconSize,
        );
        const key = ValueKey('new_folder_button');
        if (constraints.maxWidth < layout.newFolderLabelWidth) {
          return Align(
            alignment: AlignmentDirectional.centerStart,
            child: IconButton(
              key: key,
              tooltip: context.l10n.newFolder,
              icon: icon,
              onPressed: () => _create(context),
            ),
          );
        }
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: key,
            style: TextButton.styleFrom(
              textStyle: Theme.of(context).textTheme.bodyMedium,
              foregroundColor: Theme.of(context).colorScheme.onSurface,
              padding: EdgeInsets.symmetric(horizontal: layout.tabSpacing),
            ),
            icon: icon,
            label: Text(
              context.l10n.newFolder,
              style: TextStyle(
                fontSize: layout.fontSizeSmall,
                fontWeight: context.appTypography.titleWeight,
              ),
            ),
            onPressed: () => _create(context),
          ),
        );
      },
    );
  }
}
