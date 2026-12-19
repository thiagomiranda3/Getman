// A single collection-tree row (folder or request), with hover highlight,
// long-press action sheet on phone, right-click context menu (the same menu
// as the trailing "⋮" button), and desktop drag-and-drop. Expansion is owned
// by the parent tree coordinator (CollectionsList): this row only reflects
// `isExpanded` and calls `onToggle` — it never tracks expansion itself (the
// H2 fix).
//
// Gotchas: drag targets always accept (never reject) so a release over a
// row doesn't fall through to the list-level root target and move the node
// to root; illegal moves (onto self/a descendant) are still visually
// rejected via onWillAcceptWithDetails and separately guarded by the bloc.
// Drag payload is the typed NodeDragData wrapper, not a bare String, so a
// dragged tab-strip tab is never highlighted or accepted here (D4/D5).
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/method_badge.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_node_menu.dart';
import 'package:getman/features/collections/presentation/widgets/node_action_sheet.dart';
import 'package:getman/features/collections/presentation/widgets/node_drag_data.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/l10n/l10n.dart';

/// A single collection-tree row (folder or request) with hover highlight and
/// drag-and-drop. Expansion is owned by the parent coordinator: this row only
/// reflects [isExpanded] and asks for a toggle via [onToggle]; it never tracks
/// expansion itself (the H2 fix).
class CollectionNodeRow extends StatelessWidget {
  const new({
    required this.node,
    required this.isExpanded,
    required this.depth,
    required this.onToggle,
    required this.rowWidth,
    required this.rowHeight,
    this.isSelected = false,
    super.key,
  });
  final CollectionNodeEntity node;
  final bool isExpanded;
  final int depth;
  final VoidCallback onToggle;
  final double rowWidth;
  final double rowHeight;

  /// Whether this row is the saved request linked to the currently-focused
  /// tab — painted with an accent bar + tint so the user can see which tree
  /// node their active tab came from.
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final child = _NodeInteraction(row: this, child: _NodeLabel(this));
    if (context.isPhone) return child;
    return Draggable<NodeDragData>(
      data: NodeDragData(node.id),
      feedback: context.appMotion.treeDragFeedback(
        context,
        child: Material(
          color: Colors.transparent,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: layout.inputPadding,
              vertical: layout.inputPaddingVertical,
            ),
            decoration: context.appDecoration.panelBox(
              context,
              color: theme.colorScheme.primary,
            ),
            child: Text(
              node.name,
              style: TextStyle(
                fontSize: layout.fontSizeNormal,
                fontWeight: context.appTypography.displayWeight,
                color: theme.colorScheme.onPrimary,
              ),
            ),
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.5, child: child),
      child: child,
    );
  }
}

class _NodeInteraction extends StatefulWidget {
  const new({required this.row, required this.child});
  final CollectionNodeRow row;
  final Widget child;
  @override
  State<_NodeInteraction> createState() => _NodeInteractionState();
}

class _NodeInteractionState extends State<_NodeInteraction> {
  bool _isHovered = false;
  bool _isDragOver = false;
  CollectionNodeEntity get node => widget.row.node;
  void _open() {
    final config = node.config;
    if (config == null) return;
    context.read<TabsBloc>().add(
      AddTab(
        config: config,
        collectionNodeId: node.id,
        collectionName: node.name,
      ),
    );
    Scaffold.maybeOf(context)?.closeDrawer();
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final isPhone = context.isPhone;
    final onLongPress = isPhone
        ? () => NodeActionSheet.show(context, node)
        : null;
    // Right-click anywhere on the row opens the same menu as the trailing
    // "⋮" button, at the cursor.
    void onSecondaryTapDown(TapDownDetails details) => unawaited(
      showCollectionNodeMenuAt(context, node, details.globalPosition),
    );

    final inner = SizedBox(
      width: row.rowWidth,
      height: row.rowHeight,
      child: context.appDecoration.wrapInteractive(
        child: InkWell(
          onTap: node.isFolder ? row.onToggle : _open,
          onLongPress: onLongPress,
          onSecondaryTapDown: onSecondaryTapDown,
          child: MouseRegion(
            onEnter: (_) => setState(() => _isHovered = true),
            onExit: (_) => setState(() => _isHovered = false),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),

              decoration: _decoration(context),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
    if (isPhone) return inner;
    return DragTarget<NodeDragData>(
      // Always accept: rejecting (returning false) lets the release
      // fall through to the list-level root target, which would move
      // the node to the root — releasing a drag over its own row (the
      // natural "cancel" gesture) must be swallowed instead. Only
      // legal drops highlight; the bloc guards illegal moves too.
      // Typed to NodeDragData (not a bare String) so a dragged TAB
      // neither highlights this target nor gets accepted (D4).
      onWillAcceptWithDetails: (details) {
        final legal =
            details.data.nodeId != node.id &&
            !CollectionsTreeHelper.isDescendantOrSelf(
              context.read<CollectionsBloc>().state.collections,
              details.data.nodeId,
              node.id,
            );
        if (legal) setState(() => _isDragOver = true);
        return true;
      },
      onLeave: (_) => setState(() => _isDragOver = false),
      onAcceptWithDetails: (details) {
        setState(() => _isDragOver = false);
        if (details.data.nodeId == node.id) return; // self: swallow

        final bloc = context.read<CollectionsBloc>();
        final target = node.isFolder
            ? node.id
            : CollectionsTreeHelper.parentIdOf(bloc.state.collections, node.id);
        bloc.add(MoveNode(details.data.nodeId, target));
      },
      builder: (context, candidateData, rejectedData) => context.appMotion
          .treeDropHighlight(context, active: _isDragOver, child: inner),
    );
  }

  BoxDecoration _decoration(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final base = _isHovered ? theme.hoverColor : Colors.transparent;
    if (node.isFolder) {
      return BoxDecoration(
        color: _isDragOver
            ? theme.colorScheme.primary.withValues(alpha: 0.3)
            : base,
        border: Border.all(
          color: _isDragOver ? theme.colorScheme.primary : Colors.transparent,
          width: layout.borderThin,
        ),
      );
    }
    return BoxDecoration(
      color: widget.row.isSelected
          ? theme.colorScheme.primary.withValues(alpha: 0.12)
          : base,
      border: widget.row.isSelected
          ? Border(
              left: BorderSide(
                color: theme.colorScheme.primary,
                width: layout.borderThick,
              ),
            )
          : null,
    );
  }
}

class _NodeLabel extends StatelessWidget {
  const new(this.row);
  final CollectionNodeRow row;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final node = row.node;
    final tags = context.select<CollectionsBloc?, Set<String>?>(
      (bloc) => bloc?.state.library.tags[node.id],
    );
    String label(String title, Set<String> values) =>
        '$title · ${values.map((tag) => '#$tag').join(' ')}';
    final tagIndicator =
        (tags == null || tags.isEmpty) && node.sharedTags.isEmpty
        ? null
        : Tooltip(
            message: [
              if (tags != null && tags.isNotEmpty)
                label(context.l10n.personalTags, tags),
              if (node.sharedTags.isNotEmpty)
                label(context.l10n.sharedTags, node.sharedTags),
            ].join('\n'),
            child: Icon(
              Icons.label_outline,
              size: layout.iconSize,
              color: theme.colorScheme.primary,
            ),
          );

    return Padding(
      padding: EdgeInsets.only(left: row.depth * layout.depthPaddingMultiplier),
      child: Row(
        children: [
          _expander(context),
          if (node.isFolder)
            Icon(
              node.isFavorite ? Icons.star : Icons.folder,
              size: layout.iconSize,
              // `colorScheme.primary` (the brand accent), not
              // `primaryColor`: AURIS leaves `primaryColor` unset, so
              // Material defaults it to `colorScheme.surface`
              // (near-black) in dark mode — the star vanished into
              // the background. Other themes set the two the same.
              color: node.isFavorite
                  ? theme.colorScheme.primary
                  : theme.colorScheme.secondary,
            )
          else
            MethodBadge(
              // Non-HTTP kinds (WS/SSE/MCP) have no method — show the
              // protocol label instead of a misleading "GET".
              method: switch (node.config?.kind ?? RequestKind.http) {
                RequestKind.http => node.config?.method ?? 'GET',
                final kind => kind.label,
              },
              small: true,
            ),

          SizedBox(width: layout.treeLabelGap),
          Expanded(child: _name(context)),
          if (!node.isFolder && node.examples.isNotEmpty)
            Text(
              '${node.examples.length}',
              style: TextStyle(
                fontSize: layout.fontSizeSmall,
                fontWeight: context.appTypography.bodyWeight,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ?tagIndicator,
          CollectionNodeMenu(node: node),
        ],
      ),
    );
  }

  Widget _name(BuildContext context) {
    final node = row.node;
    final label = Text(
      node.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: context.appLayout.fontSizeNormal,
        fontWeight: node.isFolder
            ? context.appTypography.displayWeight
            : context.appTypography.titleWeight,
      ),
    );
    // Leave long press to the row's action sheet.
    if (context.isPhone) return label;
    return Tooltip(
      message: node.name,
      excludeFromSemantics: true,
      child: label,
    );
  }

  Widget _expander(BuildContext context) {
    final node = row.node;
    final layout = context.appLayout;
    if (node.isFolder ? node.children.isEmpty : node.examples.isEmpty) {
      return SizedBox(width: layout.smallIconSize);
    }
    final icon = context.appMotion.treeExpandFlourish(
      context,
      expanded: row.isExpanded,
      child: Icon(
        row.isExpanded ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_right,
        size: layout.smallIconSize,
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
      ),
    );
    return node.isFolder ? icon : InkWell(onTap: row.onToggle, child: icon);
  }
}
