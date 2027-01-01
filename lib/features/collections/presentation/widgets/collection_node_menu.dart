// More-actions menu for a collection node row: rename, edit description,
// variables (folders), add subfolder (folders), export to Postman, export as
// API docs, favorite/unfavorite, delete (instant + UNDO for requests; confirm
// + UNDO for folders — delete_node_with_undo.dart). Two entry points share
// the same items + actions: the row's trailing "⋮" PopupMenuButton
// (CollectionNodeMenu) and right-click anywhere on the row
// (showCollectionNodeMenuAt). Dispatches CollectionsBloc events;
// delete/favorite show a snackbar.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/action_menu_item.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/core/utils/postman/postman_collection_mapper.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/domain/logic/credential_review.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_library_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/collection_variables_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/credential_review_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/delete_node_with_undo.dart';
import 'package:getman/features/collections/presentation/widgets/export_api_docs_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/folder_defaults_dialog.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/l10n/l10n.dart';

/// Shows the node's actions menu at [globalPosition] — the right-click path.
/// Same items and actions as the row's trailing [CollectionNodeMenu] button.
Future<void> showCollectionNodeMenuAt(
  BuildContext context,
  CollectionNodeEntity node,
  Offset globalPosition,
) async {
  final theme = Theme.of(context);
  final selected = await showMenu<String>(
    context: context,
    position: actionMenuPosition(context, globalPosition),
    color: theme.colorScheme.surface,
    elevation: 0,
    shape: _menuShape(context),
    items: _menuItems(context, node),
  );
  if (selected == null || !context.mounted) return;
  _handleSelection(context, node, selected);
}

/// The trailing more-actions menu on a collection node row
/// (rename / describe / delete / favorite / add-subfolder / export).
class CollectionNodeMenu extends StatelessWidget {
  const new({required this.node, super.key});
  final CollectionNodeEntity node;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    return PopupMenuButton<String>(
      key: ValueKey('node_menu_${node.id}'),
      icon: Icon(
        Icons.more_vert,
        size: layout.iconSize,
        color: theme.colorScheme.onSurface,
      ),
      color: theme.colorScheme.surface,
      elevation: 0,
      shape: _menuShape(context),
      onSelected: (val) => _handleSelection(context, node, val),
      itemBuilder: (context) => _menuItems(context, node),
    );
  }
}

RoundedRectangleBorder _menuShape(BuildContext context) {
  final theme = Theme.of(context);
  final layout = context.appLayout;
  return RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(context.appShape.panelRadius),
    side: BorderSide(color: theme.dividerColor, width: layout.borderThick),
  );
}

List<PopupMenuEntry<String>> _menuItems(
  BuildContext context,
  CollectionNodeEntity node,
) {
  final layout = context.appLayout;
  final strings = context.l10n;
  return [
    if (node.isFolder && node.config == null)
      actionMenuItem(
        context,
        'favorite',
        node.isFavorite ? strings.unfavorite : strings.favorite,
        node.isFavorite ? Icons.star : Icons.star_outline,
      ),
    actionMenuItem(context, 'rename', strings.rename, Icons.edit_outlined),
    actionMenuItem(
      context,
      'describe',
      strings.editDescription,
      Icons.description_outlined,
    ),
    if (node.isFolder) ...[
      actionMenuItem(
        context,
        'variables',
        strings.variables,
        Icons.data_object,
      ),
      actionMenuItem(
        context,
        'folder_defaults',
        strings.folderDefaults,
        Icons.tune,
      ),
      actionMenuItem(
        context,
        'add_subfolder',
        strings.addSubfolder,
        Icons.create_new_folder_outlined,
      ),
    ],
    actionMenuItem(context, 'tags', strings.workTags, Icons.label_outline),
    actionMenuItem(
      context,
      'sharedTags',
      strings.sharedTags,
      Icons.group_outlined,
    ),
    PopupMenuDivider(height: layout.controlSpacing),
    actionMenuItem(
      context,
      'export',
      strings.exportPostman,
      Icons.file_download_outlined,
    ),
    actionMenuItem(
      context,
      'export_docs',
      strings.exportDocsMenu,
      Icons.article_outlined,
    ),
    PopupMenuDivider(height: layout.controlSpacing),
    actionMenuItem(
      context,
      'delete',
      strings.delete,
      Icons.delete_outline,
      destructive: true,
    ),
  ];
}

void _handleSelection(
  BuildContext context,
  CollectionNodeEntity target,
  String value,
) {
  final node = _liveNode(context, target);
  switch (value) {
    case 'sharedTags':
      unawaited(editTags(context, node.id, shared: true));
    case 'tags':
      unawaited(editTags(context, node.id));
    case 'rename':
      _showRenameDialog(context, node);
    case 'describe':
      showNodeDescriptionDialog(context, node);
    case 'folder_defaults':
      unawaited(showFolderDefaults(context, node));
    case 'variables':
      unawaited(CollectionVariablesDialog.show(context, node));
    case 'delete':
      deleteNodeWithUndo(context, node);
    case 'favorite':
      context.read<CollectionsBloc>().add(ToggleFavorite(node.id));
      showAppSnackBar(
        context,
        node.isFavorite
            ? context.l10n.removedFavorite
            : context.l10n.addedFavorite,
        routine: true,
      );
    case 'add_subfolder':
      _showAddSubfolderDialog(context, node);
    case 'export':
      unawaited(_exportNode(context, node));
    case 'export_docs':
      unawaited(ExportApiDocsDialog.show(context, node));
  }
}

/// Rows/menus receive SEARCH-FILTERED node copies (children pruned to the
/// matches) while the filter is active. Exports serialize children, so they
/// must re-fetch the live node by id — exporting the filtered copy silently
/// dropped every non-matching request from the artifact.
CollectionNodeEntity _liveNode(
  BuildContext context,
  CollectionNodeEntity node,
) =>
    CollectionsTreeHelper.findNode(
      context.read<CollectionsBloc>().state.collections,
      node.id,
    ) ??
    node;

void _showRenameDialog(BuildContext context, CollectionNodeEntity node) {
  final bloc = context.read<CollectionsBloc>();
  final tabsBloc = context.read<TabsBloc>();
  final messenger = ScaffoldMessenger.of(context);
  final strings = context.l10n;
  unawaited(
    NamePromptDialog.show(
      context,
      title: context.l10n.rename,
      initialText: node.name,
      onConfirm: (name) {
        bloc.add(RenameNode(node.id, name));
        renameOpenTabsForNode(tabsBloc, node.id, name);
        showAppSnackBarVia(messenger, strings.renamed(name), routine: true);
      },
    ),
  );
}

/// Open tabs SNAPSHOT their linked request's name (`tab.collectionName`
/// feeds `displayTitle`, persisted with the tab) — nothing else refreshes it
/// on a tree rename, so the strip/tooltip/open-tabs dropdown showed the old
/// name forever (it even survived restarts). Carry the rename to every
/// linked tab, across all panels.
void renameOpenTabsForNode(TabsBloc tabsBloc, String nodeId, String name) {
  for (final panel in tabsBloc.state.panels) {
    for (final tab in panel.tabs) {
      if (tab.collectionNodeId == nodeId) {
        tabsBloc.add(UpdateTab(tab.copyWith(collectionName: name)));
      }
    }
  }
}

void showNodeDescriptionDialog(
  BuildContext context,
  CollectionNodeEntity node, {
  bool notify = true,
}) {
  final bloc = context.read<CollectionsBloc>();
  final messenger = notify ? ScaffoldMessenger.of(context) : null;
  final strings = context.l10n;
  unawaited(
    NamePromptDialog.show(
      context,
      title: context.l10n.description,
      initialText: node.description ?? '',
      hintText: context.l10n.notes(
        node.isFolder ? context.l10n.folder : context.l10n.requestNoun,
      ),
      allowEmpty: true,
      multiline: true,
      beforeConfirm: (text) async {
        if (bloc.isClosed) return strings.collectionDraftConflict;
        final accepted = Completer<bool>();
        bloc.add(
          UpdateNodeDescription(
            node.id,
            text.trim(),
            expected: (isFolder: node.isFolder, text: node.description ?? ''),
            accepted: accepted,
          ),
        );
        return await accepted.future ? null : strings.collectionDraftConflict;
      },
      onConfirm: (_) {
        if (messenger == null) return;
        showAppSnackBarVia(
          messenger,
          strings.descriptionUpdated,
          routine: true,
        );
      },
    ),
  );
}

void _showAddSubfolderDialog(BuildContext context, CollectionNodeEntity node) {
  final bloc = context.read<CollectionsBloc>();
  final messenger = ScaffoldMessenger.of(context);
  final strings = context.l10n;
  unawaited(
    NamePromptDialog.show(
      context,
      title: context.l10n.addSubfolder,
      confirmLabel: context.l10n.add,
      onConfirm: (name) {
        bloc.add(AddFolder(name, parentId: node.id));
        showAppSnackBarVia(
          messenger,
          strings.folderCreated(name),
          routine: true,
        );
      },
    ),
  );
}

Future<void> _exportNode(BuildContext context, CollectionNodeEntity node) {
  if (CredentialReview.scan([node]).isNotEmpty) {
    return reviewCredentials(context, [node]);
  }
  // Capture snackbar ownership before the action sheet/menu is disposed.
  return saveJsonFileWithFeedback(
    context,
    jsonString: compute(
      PostmanCollectionMapper.toJson,
      node,
      debugLabel: 'export.postmanCollection',
    ),
    fileName: '${slugFilename(node.name)}.postman_collection.json',
    dialogTitle: context.l10n.exportCollection,
  );
}
