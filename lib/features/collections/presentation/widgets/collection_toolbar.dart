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
    return Row(
      children: [
        Expanded(
          child: TextField(
            key: const ValueKey('collections_search_field'),
            controller: controller,
            decoration: InputDecoration(
              hintText: context.l10n.searchCollections,
              hintStyle: TextStyle(
                fontSize: layout.fontSizeSmall,
                fontWeight: context.appTypography.displayWeight,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.72),
              ),
              prefixIcon: IconButton(
                tooltip: context.l10n.workUniversal,
                onPressed: () => showLibrary(context),
                icon: Icon(Icons.manage_search, size: layout.iconSize),
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(
                  context.appShape.panelRadius,
                ),
                borderSide: BorderSide(
                  color: theme.dividerColor,
                  width: layout.borderThin,
                ),
              ),
              contentPadding: EdgeInsets.symmetric(
                horizontal: layout.controlSpacing,
                vertical: layout.inputPaddingVertical,
              ),
              isDense: true,
            ),
            style: TextStyle(
              fontSize: layout.fontSizeNormal,
              fontWeight: context.appTypography.titleWeight,
            ),
          ),
        ),
        SizedBox(width: layout.tabSpacing),
        context.appDecoration.wrapInteractive(
          child: IconButton(
            key: const ValueKey('collections_collapse_all'),
            icon: Icon(
              Icons.unfold_less,
              size: layout.iconSize,
              color: theme.colorScheme.onSurface,
            ),
            tooltip: controller.text.isNotEmpty
                ? context.l10n.collapseSearch
                : context.l10n.collapseAll,
            onPressed: controller.text.isNotEmpty ? null : onCollapse,
          ),
        ),
      ],
    );
  }
}

class _WorkspaceActions extends StatelessWidget {
  const new();
  Future<void> _importCollections(BuildContext context) {
    final bloc = context.read<CollectionsBloc>();
    return importJsonFilesWithFeedback<CollectionNodeEntity>(
      context,
      parse: _parsePostmanCollection,
      onImported: (imported) => bloc.add(ImportCollections(imported)),
      noun: context.l10n.collectionNoun,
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
            onSelected: (val) {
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
                  unawaited(_importCollections(context));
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
      NamePromptDialog.show(
        context,
        title: context.l10n.newFolder,
        hintText: context.l10n.folderName,
        confirmLabel: context.l10n.create,
        onConfirm: (name) => bloc.add(AddFolder(name)),
      ),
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
