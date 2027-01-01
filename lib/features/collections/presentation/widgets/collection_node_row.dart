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
import 'package:getman/core/ui/widgets/action_menu_item.dart';
import 'package:getman/core/ui/widgets/method_badge.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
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
    this.origin,
    this.canOpen,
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
  final CollectionActionOrigin? origin;
  final bool Function()? canOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final child = _NodeInteraction(row: this, child: _NodeLabel(this));
    if (context.isPhone) return child;
    return Draggable<NodeDragData>(
      maxSimultaneousDrags: 1,
      data: NodeDragData(node.id, canApply: origin?.current),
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
    if (config == null ||
        widget.row.origin?.current() == false ||
        widget.row.canOpen?.call() == false) {
      return;
    }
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
        ? () {
            if (row.origin?.current() != false) {
              unawaited(NodeActionSheet.show(context, node));
            }
          }
        : null;
    // Right-click anywhere on the row opens the same menu as the trailing
    // "⋮" button, at the cursor.
    void showMenuAt(Offset position) {
      if (row.origin?.current() != false) {
        unawaited(showCollectionNodeMenuAt(context, node, position));
      }
    }

    final inner = SizedBox(
      width: row.rowWidth,
      height: row.rowHeight,
      child: context.appDecoration.wrapInteractive(
        child: InkWell(
          onTap: node.isFolder ? row.onToggle : _open,
          onLongPress: onLongPress,
          onSecondaryTapUp: (details) => showMenuAt(details.globalPosition),
          child: MouseRegion(
            onEnter: (_) => setState(() => _isHovered = true),
            onExit: (_) => setState(() => _isHovered = false),
            child: AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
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
            details.data.canApply?.call() != false &&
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
        // A sync can remove the destination during a drag. Never confuse
        // this with an intentional release in the root's empty space.
        final tree = bloc.state.collections;
        final live = CollectionsTreeHelper.findNode(tree, node.id);
        if (live == null || live.isFolder != node.isFolder) return;
        final parent = live.isFolder
            ? live.id
            : CollectionsTreeHelper.parentIdOf(tree, live.id);
        final id = details.data.nodeId;
        if (CollectionsTreeHelper.parentIdOf(tree, id) == parent) return;
        bloc.add(MoveNode(id, parent, canApply: details.data.canApply));
      },
      builder: (context, candidateData, rejectedData) => ActionMenuShortcuts(
        onOpen: showMenuAt,
        child: context.appMotion.treeDropHighlight(
          context,
          active: _isDragOver,
          child: inner,
        ),
      ),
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
      // Keep the same inset during hover and selection. Animating a
      // border from zero width shifts the label under the pointer.
      border: Border(
        left: BorderSide(
          color: widget.row.isSelected
              ? theme.colorScheme.primary
              : Colors.transparent,
          width: layout.borderThick,
        ),
      ),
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
      padding: EdgeInsets.only(
        left: layout.treeIndent(width: row.rowWidth, depth: row.depth),
      ),
      child: Row(
        children: [
          _expander(context),
          Expanded(child: LayoutBuilder(builder: _title)),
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
          CollectionNodeMenu(node: node, origin: row.origin),
        ],
      ),
    );
  }

  Widget _title(BuildContext context, BoxConstraints constraints) {
    final layout = context.appLayout;
    final theme = Theme.of(context);
    final node = row.node;
    final gap = layout.treeLabelGap;
    // Reserve at least half the remaining space for the clickable name
    // when a long method badge shares a narrow row with counts and tags.
    final badgeWidth =
        (constraints.maxWidth - gap).clamp(0.0, constraints.maxWidth) / 2;
    return Row(
      children: [
        if (node.isFolder)
          Icon(
            node.isFavorite ? Icons.star : Icons.folder,
            size: layout.iconSize,
            color: node.isFavorite
                ? theme.colorScheme.primary
                : theme.colorScheme.secondary,
          )
        else
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: badgeWidth),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: MethodBadge(
                method: switch (node.config?.kind ?? RequestKind.http) {
                  RequestKind.http => node.config?.method ?? 'GET',
                  final kind => kind.label,
                },
                small: true,
              ),
            ),
          ),
        SizedBox(width: gap),
        Expanded(child: _name(context)),
      ],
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
      return SizedBox(width: layout.tabActionSize);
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
    final target = SizedBox(
      width: layout.tabActionSize,
      height: row.rowHeight,
      child: Center(child: icon),
    );
    if (node.isFolder) return target;
    return Semantics(
      label: context.l10n.savedExamples,
      expanded: row.isExpanded,
      child: InkWell(onTap: row.onToggle, child: target),
    );
  }
}
