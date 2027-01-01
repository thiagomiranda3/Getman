// Touch-first replacement for the desktop three-dot context menu. Opened
// via long-press on a collection node when `BuildContext.isPhone`. Mirrors
// CollectionNodeMenu's actions (favorite, rename, describe, add subfolder,
// variables, export, delete — instant + UNDO for requests, confirm + UNDO
// for folders via delete_node_with_undo.dart) plus a MOVE TO... folder
// picker that makes up for the lack of drag-and-drop on narrow screens.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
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
import 'package:getman/features/collections/presentation/widgets/collection_node_menu.dart'
    show renameOpenTabsForNode;
import 'package:getman/features/collections/presentation/widgets/collection_variables_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/credential_review_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/delete_node_with_undo.dart';
import 'package:getman/features/collections/presentation/widgets/export_api_docs_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/folder_defaults_dialog.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/l10n/l10n.dart';

/// Touch-first replacement for the three-dot context menu. Opened via long-
/// press on a collection node when `BuildContext.isPhone` is true. Exposes
/// the same actions (favorite, rename, add subfolder, export, delete) plus a
/// Move-to picker that makes up for the lack of drag-drop on narrow screens.
class NodeActionSheet {
  static Future<void> show(BuildContext context, CollectionNodeEntity node) {
    final collectionsBloc = context.read<CollectionsBloc>();
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      useSafeArea: true,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(context.appShape.sheetRadius),
        ),
      ),
      builder: (sheetContext) => BlocProvider.value(
        value: collectionsBloc,
        child: sheetContext.appDecoration.frost(
          sheetContext,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(sheetContext.appShape.sheetRadius),
          ),
          child: ColoredBox(
            color: Theme.of(sheetContext).scaffoldBackgroundColor,
            child: SingleChildScrollView(child: _SheetBody(node: node)),
          ),
        ),
      ),
    );
  }
}

class _SheetBody extends StatelessWidget {
  const new({required this.node});
  final CollectionNodeEntity node;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: layout.inputPadding,
              vertical: layout.headerPaddingVertical,
            ),
            child: Row(
              children: [
                Icon(
                  node.isFolder
                      ? (node.isFavorite ? Icons.star : Icons.folder)
                      : Icons.link,
                  color: theme.colorScheme.secondary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    node.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: layout.headerFontSize,
                      fontWeight: context.appTypography.displayWeight,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(
            color: theme.dividerColor,
            height: 0,
            thickness: layout.borderThick,
          ),
          if (node.isFolder && node.config == null)
            _Action(
              icon: node.isFavorite ? Icons.star_border : Icons.star,
              label: node.isFavorite
                  ? context.l10n.unfavorite
                  : context.l10n.favorite,
              onTap: () {
                context.read<CollectionsBloc>().add(ToggleFavorite(node.id));
                Navigator.of(context).pop();
              },
            ),
          _Action(
            icon: Icons.group_outlined,
            label: context.l10n.sharedTags,
            onTap: () {
              Navigator.of(context).pop();
              unawaited(editTags(context, node.id, shared: true));
            },
          ),
          _Action(
            icon: Icons.label_outline,
            label: context.l10n.workTags,
            onTap: () {
              Navigator.of(context).pop();
              unawaited(editTags(context, node.id));
            },
          ),
          _Action(
            icon: Icons.edit,
            label: context.l10n.rename,
            onTap: () {
              final bloc = context.read<CollectionsBloc>();
              final tabsBloc = context.read<TabsBloc>();
              Navigator.of(context).pop();
              unawaited(
                NamePromptDialog.show(
                  context,
                  title: context.l10n.rename,
                  initialText: node.name,
                  onConfirm: (name) {
                    bloc.add(RenameNode(node.id, name));
                    // Same tab-title carry-over as the desktop context menu
                    // (see collection_node_menu.renameOpenTabsForNode).
                    renameOpenTabsForNode(tabsBloc, node.id, name);
                  },
                ),
              );
            },
          ),
          _Action(
            icon: Icons.description_outlined,
            label: context.l10n.editDescription,
            onTap: () {
              final bloc = context.read<CollectionsBloc>();
              Navigator.of(context).pop();
              unawaited(
                NamePromptDialog.show(
                  context,
                  title: context.l10n.description,
                  initialText: node.description ?? '',
                  hintText: context.l10n.notes(
                    node.isFolder
                        ? context.l10n.folder
                        : context.l10n.requestNoun,
                  ),
                  allowEmpty: true,
                  multiline: true,
                  onConfirm: (text) =>
                      bloc.add(UpdateNodeDescription(node.id, text.trim())),
                ),
              );
            },
          ),
          if (node.isFolder)
            _Action(
              icon: Icons.create_new_folder,
              label: context.l10n.addSubfolder,
              onTap: () {
                final bloc = context.read<CollectionsBloc>();
                Navigator.of(context).pop();
                unawaited(
                  NamePromptDialog.show(
                    context,
                    title: context.l10n.addSubfolder,
                    confirmLabel: context.l10n.add,
                    onConfirm: (name) =>
                        bloc.add(AddFolder(name, parentId: node.id)),
                  ),
                );
              },
            ),
          if (node.isFolder)
            _Action(
              icon: Icons.data_object,
              label: context.l10n.variables,
              onTap: () {
                Navigator.of(context).pop();
                unawaited(CollectionVariablesDialog.show(context, node));
              },
            ),
          if (node.isFolder)
            _Action(
              icon: Icons.tune,
              label: context.l10n.folderDefaults,
              onTap: () {
                Navigator.of(context).pop();
                unawaited(showFolderDefaults(context, node));
              },
            ),
          _Action(
            icon: Icons.drive_file_move_outline,
            label: context.l10n.moveTo,
            onTap: () {
              final bloc = context.read<CollectionsBloc>();
              Navigator.of(context).pop();
              unawaited(_MoveToSheet.show(context, node, bloc));
            },
          ),
          _Action(
            icon: Icons.file_download,
            label: context.l10n.exportPostman,
            onTap: () {
              // Live re-fetch BEFORE popping: while the search filter is
              // active this sheet holds a filtered copy (children pruned to
              // matches) — exporting it silently dropped the rest.
              final live = _liveNode(context, node);
              Navigator.of(context).pop();
              unawaited(_exportNode(context, live));
            },
          ),
          _Action(
            icon: Icons.article_outlined,
            label: context.l10n.exportDocsMenu,
            onTap: () {
              final live = _liveNode(context, node);
              Navigator.of(context).pop();
              unawaited(ExportApiDocsDialog.show(context, live));
            },
          ),
          _Action(
            icon: Icons.delete_outline,
            label: context.l10n.delete,
            isDestructive: true,
            onTap: () => deleteNodeWithUndo(
              context,
              node,
              onDeleted: () => Navigator.of(context).pop(), // close the sheet
            ),
          ),
          SizedBox(height: layout.tabSpacing),
        ],
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDestructive = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final color = isDestructive
        ? theme.colorScheme.error
        : theme.colorScheme.onSurface;

    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: BoxConstraints(minHeight: context.touchTargetMin),
        padding: EdgeInsets.symmetric(
          horizontal: layout.inputPadding,
          vertical: layout.inputPadding,
        ),
        child: Row(
          children: [
            Icon(icon, color: color, size: layout.iconSize),
            SizedBox(width: layout.inputPadding),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: layout.fontSizeNormal,
                  fontWeight: context.appTypography.displayWeight,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MoveToSheet {
  static Future<void> show(
    BuildContext context,
    CollectionNodeEntity source,
    CollectionsBloc bloc,
  ) {
    final folders = _flattenFolders(bloc.state.collections, exclude: source.id);
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      useSafeArea: true,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(context.appShape.sheetRadius),
        ),
      ),
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final layout = sheetContext.appLayout;
        // Keep destinations still under the finger. A reload can invalidate a
        // row before the tap reaches the bloc, so ask for the live decision.
        Future<void> choose(String? parentId) async {
          final messenger = ScaffoldMessenger.of(sheetContext);
          final message = sheetContext.l10n.collectionMoveCancelled;
          Navigator.of(sheetContext).pop();
          if (bloc.isClosed) return;
          final accepted = Completer<bool>();
          bloc.add(MoveNode(source.id, parentId, accepted: accepted));
          if (!await accepted.future) showAppSnackBarVia(messenger, message);
        }

        return FractionallySizedBox(
          heightFactor: 0.6,
          child: sheetContext.appDecoration.frost(
            sheetContext,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(sheetContext.appShape.sheetRadius),
            ),
            child: ColoredBox(
              color: theme.scaffoldBackgroundColor,
              child: SafeArea(
                top: false,
                child: Column(
                  children: [
                    Padding(
                      padding: EdgeInsets.all(layout.inputPadding),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              sheetContext.l10n.moveNamed(source.name),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: layout.fontSizeSubtitle,
                                fontWeight:
                                    sheetContext.appTypography.displayWeight,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(
                      color: theme.dividerColor,
                      height: 0,
                      thickness: layout.borderThick,
                    ),
                    Expanded(
                      // Lazy build: a deep collection can flatten to many
                      // folders; only the visible window needs constructing.
                      child: ListView.builder(
                        itemCount: folders.length + 1,
                        itemBuilder: (context, index) {
                          if (index == 0) {
                            return _Action(
                              icon: Icons.home_outlined,
                              label: context.l10n.root,
                              onTap: () => unawaited(choose(null)),
                            );
                          }
                          final f = folders[index - 1];
                          return _Action(
                            icon: Icons.folder,
                            label: '${'  ' * f.depth}${f.node.name}',
                            onTap: () => unawaited(choose(f.node.id)),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  static List<_FolderEntry> _flattenFolders(
    List<CollectionNodeEntity> nodes, {
    required String exclude,
    int depth = 0,
  }) {
    final result = <_FolderEntry>[];
    for (final node in nodes) {
      if (!node.isFolder) continue;
      if (node.id == exclude) continue;
      result
        ..add(_FolderEntry(node: node, depth: depth))
        ..addAll(
          _flattenFolders(node.children, exclude: exclude, depth: depth + 1),
        );
    }
    return result;
  }
}

class _FolderEntry {
  const new({required this.node, required this.depth});
  final CollectionNodeEntity node;
  final int depth;
}

/// Live re-fetch by id — this sheet may hold a SEARCH-FILTERED copy of the
/// node (children pruned to matches); anything that serializes children must
/// use the live tree (same rationale as collection_node_menu's copy).
CollectionNodeEntity _liveNode(
  BuildContext context,
  CollectionNodeEntity node,
) =>
    CollectionsTreeHelper.findNode(
      context.read<CollectionsBloc>().state.collections,
      node.id,
    ) ??
    node;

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
