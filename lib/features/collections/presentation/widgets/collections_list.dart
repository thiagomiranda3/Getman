// Collections tree screen: search bar (name/URL/method match) + collapse-all
// button, branch chip + import menu, and the scrollable TreeView (folders +
// saved-example rows) with drag-and-drop moves. Sole consumer of
// two_dimensional_scrollables' TreeView in the app. Tracks the tab-linked
// node to highlight + auto-scroll on focus change.
//
// Gotchas: expansion is owned manually via _expandedIds (a Set<String>
// keyed by CollectionNodeEntity.id, reseeded into TreeViewNode(expanded:)
// each rebuild) because TreeView has no id-keyed expansion hook and
// collection mutations rebuild non-equal entities — value-keyed expansion
// would collapse every folder on every edit (the H2 fix). Rows use
// TreeViewIndentationType.none + manual depthPaddingMultiplier padding, a
// fixed AppLayout.treeRowExtent row height, and a LayoutBuilder-derived
// viewport-width SizedBox (rows have unbounded cross-axis width in the 2D
// viewport). Drag-and-drop carries node ids via the typed NodeDragData
// wrapper (Draggable<NodeDragData>/DragTarget<NodeDragData>) — not a bare
// String — so a dragged tab-strip tab can't be mistakenly accepted here.
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/action_menu_item.dart';
import 'package:getman/core/ui/widgets/escape_drag_region.dart';
import 'package:getman/core/ui/widgets/pane_empty_state.dart';
import 'package:getman/core/ui/widgets/sidebar_search_field.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/core/utils/postman/postman_collection_mapper.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/entities/saved_example_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/collections/presentation/widgets/branch_chip.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/features/collections/presentation/widgets/collection_import.dart';
import 'package:getman/features/collections/presentation/widgets/collection_library_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/collection_node_row.dart';
import 'package:getman/features/collections/presentation/widgets/example_row.dart';
import 'package:getman/features/collections/presentation/widgets/migration_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/new_folder_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/node_drag_data.dart';
import 'package:getman/features/collections/presentation/widgets/openapi_sync_dialog.dart';
import 'package:getman/features/collections/presentation/widgets/review_changes_button.dart';
import 'package:getman/features/collections/presentation/widgets/spec_import_dialog.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';

part 'package:getman/features/collections/presentation/widgets/collection_filter.dart';
part 'package:getman/features/collections/presentation/widgets/collection_position.dart';
part 'package:getman/features/collections/presentation/widgets/collection_toolbar.dart';

/// Retain IDs and reading position across drawer visits, never the library
/// or filtered tree. The first build always uses the live collection state.
class CollectionsListSession {
  final _list = SidebarListSession();
  final _expandedIds = <String>{};
  // Search force-expands matches. Clearing it must restore the manual set
  // even across multiple visits to the drawer while the search was active.
  Set<String>? _preSearchExpandedIds;
  String? _lastLinkedId;
  _TreePlace? _preSearchPlace;
  _TreePlace? _closedPlace;
  int _visit = 0;
  String _appliedQuery = '';
}

class CollectionsList extends StatefulWidget {
  const new({this.session, super.key});

  final CollectionsListSession? session;

  @override
  State<CollectionsList> createState() => _CollectionsListState();
}

class _CollectionsListState extends State<CollectionsList> {
  late final CollectionsListSession _session =
      widget.session ?? CollectionsListSession();
  late final int _visit;
  double _viewportRows = 0;
  final TreeViewController _treeController = TreeViewController();
  // The flattened forest fed to the TreeView, rebuilt from bloc state. Content
  // is a [_TreeItem] union: a collection node, or one of a leaf's saved
  // examples (examples aren't tree children, so they ride as synthetic
  // expandable rows beneath their request).
  List<TreeViewNode<_TreeItem>> _tree = const <TreeViewNode<_TreeItem>>[];
  // Expansion is tracked by [CollectionNodeEntity.id] rather than node identity
  // (the H2 fix). two_dimensional_scrollables has no id-keyed override hook, so
  // each rebuild reseeds `TreeViewNode(expanded:)` from this set; tapping a
  // node updates it via [TreeView.onNodeToggle]. Collection mutations rebuild
  // non-equal entities (copyWith rewrites the ancestor chain), so a value-keyed
  // set would lose expansion and collapse folders on every edit.
  late final Set<String> _expandedIds = _session._expandedIds;
  final _filter = _CollectionFilter();
  late String _query = _session._list.query.toLowerCase();
  late final _searchController = SidebarSearchController((input) {
    final query = input.toLowerCase();
    if (query == _query) return;
    _query = query;
    _rebuildTree();
  }, session: _session._list);
  // Owns the TreeView's vertical scroll so we can scroll the selected row into
  // view when the focused tab changes.
  late final _verticalController = SidebarScrollController(_session._list);
  Future<void>? _revealMotion;
  bool _revealScheduled = false;
  bool _treeLayoutPending = false;
  int _projection = 0;
  bool _waitingForTree = true;

  @override
  void initState() {
    super.initState();
    _visit = ++_session._visit;
    _rebuildTree();
  }

  @override
  void dispose() {
    // On a breakpoint change the replacement list can already be reading
    // the shared offset. Do not leave a stale snapshot from the old drawer.
    if (widget.session != null && _session._visit == _visit) {
      _session._closedPlace = _tree._placeAt(
        _verticalController.rowOffset,
        _viewportRows,
      );
    }
    _verticalController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  /// The collectionNodeId of the active panel's focused tab, or null when the
  /// tab is unlinked, there are no tabs, or the index is out of range.
  String? _activeLinkedNodeId(TabsState s) => s.activeTab?.collectionNodeId;

  /// React to the focused tab changing: update the highlight, then (if the tab
  /// links to a known node) expand its ancestor folders and scroll it in.
  void _onSelectedNodeChanged(String? id) {
    if (!_waitingForTree) _session._lastLinkedId = id;
    // Stop only a reveal we started. A new tab may be unlinked or already
    // visible, in which case the old destination must not pull us past it.
    if (_revealMotion != null && _verticalController.hasClients) {
      _revealMotion = null;
      _verticalController.jumpTo(_verticalController.offset);
    }
    if (id == null || _revealScheduled) return;
    // Several focus changes can arrive before the next paint. Reveal only
    // the final row, even when reduced motion makes movement instantaneous.
    _revealScheduled = true;
    WidgetsBinding.instance.scheduleFrameCallback((_) {
      _revealScheduled = false;
      if (!mounted) return;
      final linked = _activeLinkedNodeId(context.read<TabsBloc>().state);
      if (linked != null) _revealAndScrollTo(linked);
    });
  }

  /// Expand the ancestor folders of [id] and scroll its row into view. No-op if
  /// the node isn't in the current tree.
  void _revealAndScrollTo(String id) {
    // Focus can move to a request outside the current search. Only reveal
    // ancestor folders that actually belong to the displayed result.
    final collections = _filter.matches;
    if (CollectionsTreeHelper.findNode(collections, id) == null) return;
    final ancestors = CollectionsTreeHelper.ancestorFolderIds(collections, id);
    final before = _expandedIds.length;
    _expandedIds.addAll(ancestors);
    if (_expandedIds.length != before) _rebuildTree(expansionChanged: true);
    if (!_treeLayoutPending) {
      unawaited(_scrollToNode(id));
      return;
    }
    // A reload or expanded ancestors can change the available scroll extent.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _activeLinkedNodeId(context.read<TabsBloc>().state) == id) {
        unawaited(_scrollToNode(id));
      }
    });
  }

  /// Preserve the exact scroll offset if the whole row is visible. Otherwise
  /// reveal its clipped edge without moving it all the way to the top.
  Future<void> _scrollToNode(String id) async {
    if (!_verticalController.hasClients) return;
    final position = _verticalController.position;
    if (!position.hasContentDimensions || !position.hasViewportDimension) {
      return;
    }
    final index = _tree._visibleRowIndexOf(id);
    if (index == null) return;
    final height = _rowHeight();
    final top = index * height;
    final bottom = top + height;
    final viewport = position.viewportDimension;
    final current = position.pixels;
    if (top >= current && bottom <= current + viewport) return;

    final edge = top < current || height >= viewport ? top : bottom - viewport;
    final target = edge.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target == current) return;
    if (MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      position.jumpTo(target);
      return;
    }
    final motion = _revealMotion = position.animateTo(
      target,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
    await motion;
    if (identical(_revealMotion, motion)) _revealMotion = null;
  }

  // Input can arrive just before the repaint, or a focused InkWell can
  // outlive its removed row until a ripple fades. Only check the live
  // request during these gaps. Ordinary taps need no tree traversal.
  bool _canOpen(_TreeItem item, int projection) {
    if (!mounted) return false;
    final tree = context.read<CollectionsBloc>().state.collections;
    if (projection == _projection && identical(tree, _filter._source)) {
      return true;
    }
    return switch (item) {
      _NodeItem(:final node) => identical(
        CollectionsTreeHelper.findNode(tree, node.id),
        node,
      ),
      _ExampleItem(:final nodeId, :final example) =>
        CollectionsTreeHelper.findNode(
              tree,
              nodeId,
            )?.examples.any((e) => identical(e, example)) ??
            false,
    };
  }

  /// The fixed row height the TreeView uses (mirrors the build()-time calc).
  double _rowHeight() =>
      context.appLayout.treeRowExtent > context.touchTargetMin
      ? context.appLayout.treeRowExtent
      : context.touchTargetMin;

  // Imported siblings may have an explicit order. Sort each immutable
  // list once, and release it when the list or its order is replaced.
  Map<String, int> _sourceOrder = const {};
  var _ordered = Expando<List<CollectionNodeEntity>>();

  /// Recompute the tree from the current collections state + search query, and
  /// force-expand matching folders while searching. Called outside of `build`
  /// to avoid mutating state during paint.
  void _rebuildTree({bool reuse = false, bool expansionChanged = false}) {
    final state = context.read<CollectionsBloc>().state;
    final orderChanged = !identical(_sourceOrder, state.library.sourceOrder);
    if (orderChanged) {
      _sourceOrder = state.library.sourceOrder;
      _ordered = Expando<List<CollectionNodeEntity>>();
    }
    final collections = state.collections;
    // Startup reads run in parallel. If the tab arrived first, reveal it
    // once the tree exists. Later mutations must respect manual scrolling.
    if (_waitingForTree && collections.isNotEmpty) {
      _waitingForTree = false;
      // Reopening after a manual scroll should not reveal the same request
      // again. A different active request while closed still needs a reveal.
      final linked = _activeLinkedNodeId(context.read<TabsBloc>().state);
      if (_session._lastLinkedId != linked) _onSelectedNodeChanged(linked);
    }
    final query = _query;
    final previous = _filter.matches;
    final filtered = _filter.filter(collections, state.library.tags, query);
    final queryChanged = _session._appliedQuery != query;
    _session._appliedQuery = query;
    late final currentPlace =
        _session._closedPlace ??
        _tree._placeAt(_verticalController.rowOffset, _viewportRows);
    if (query.isNotEmpty) {
      _session._preSearchExpandedIds ??= {..._expandedIds};
      _session._preSearchPlace ??= currentPlace;
      final expanded = _expandedIds.length;
      _collectFolderIds(filtered, _expandedIds);
      if (!expansionChanged &&
          !orderChanged &&
          identical(filtered, previous) &&
          _expandedIds.length == expanded) {
        return;
      }
    }
    var place = currentPlace;
    _session._closedPlace = null;
    if (query.isEmpty && _session._preSearchExpandedIds != null) {
      final beforeSearch = _session._preSearchExpandedIds!;
      place = _session._preSearchPlace ?? _TreePlace.top;
      _session._preSearchPlace = null;
      _expandedIds
        ..clear()
        ..addAll(beforeSearch);
      _session._preSearchExpandedIds = null;
    }
    final next = _buildItems(
      filtered,
      previous: reuse && !orderChanged ? _tree : const [],
    );
    if (_verticalController.hasClients) next._releaseRemovedFocus(this);
    if (_revealMotion != null &&
        _verticalController.hasClients &&
        _verticalController.position.isScrollingNotifier.value) {
      final linked = _activeLinkedNodeId(context.read<TabsBloc>().state);
      if (linked != null &&
          _tree._visibleRowIndexOf(linked) != next._visibleRowIndexOf(linked)) {
        _onSelectedNodeChanged(linked);
      }
    }
    _verticalController.restoreRowOffset(
      next._offsetFor(place, queryChanged: queryChanged),
    );
    if (!_treeLayoutPending) {
      _treeLayoutPending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _treeLayoutPending = false;
      });
    }
    _projection++;
    if (mounted) {
      setState(() => _tree = next);
    } else {
      _tree = next;
    }
  }

  /// Map the entity forest onto [TreeViewNode]s, seeding expansion by id. A
  /// folder's children are its sub-nodes; a leaf's "children" are its saved
  /// examples (so a request with examples becomes expandable).

  // Only reuse a subtree under the same parent when the immutable source
  // instance survived a mutation. Expansion changes always start fresh.
  List<TreeViewNode<_TreeItem>> _buildItems(
    List<CollectionNodeEntity> nodes, {
    List<TreeViewNode<_TreeItem>> previous = const [],
  }) {
    final old = {
      for (final item in previous)
        if (item.content case _NodeItem(:final node)) node.id: item,
    };
    final ordered = _sourceOrder.isEmpty || nodes.length < 2
        ? nodes
        : _ordered[nodes] ??= inSourceOrder(nodes, _sourceOrder);
    return [for (final node in ordered) _item(node, old[node.id])];
  }

  TreeViewNode<_TreeItem> _item(
    CollectionNodeEntity node,
    TreeViewNode<_TreeItem>? old,
  ) {
    if (old != null && identical((old.content as _NodeItem).node, node)) {
      return old;
    }
    return TreeViewNode<_TreeItem>(
      _NodeItem(node),
      expanded: _expandedIds.contains(node.id),
      children: node.isFolder
          ? _buildItems(node.children, previous: old?.children ?? const [])
          : _examples(node),
    );
  }

  List<TreeViewNode<_TreeItem>>? _examples(CollectionNodeEntity node) {
    if (node.examples.isEmpty) return null;
    return [
      for (final e in node.examples)
        TreeViewNode<_TreeItem>(_ExampleItem(node.id, node.name, e)),
    ];
  }

  /// Add every folder id in [nodes] (recursively) to [out] — replicates the old
  /// expandAll() behaviour while searching.
  void _collectFolderIds(List<CollectionNodeEntity> nodes, Set<String> out) {
    for (final node in nodes) {
      if (node.isFolder) {
        out.add(node.id);
        _collectFolderIds(node.children, out);
      }
    }
  }

  /// D2: collapses every folder by clearing the manual id-keyed expansion
  /// state (the H2 set). If a search is active its force-expansion re-adds
  /// matching folder ids on the next rebuild (searching owns expansion by
  /// design); the pre-search snapshot is emptied so clearing the query lands
  /// on a fully collapsed tree instead of restoring the old expansion.
  void _collapseAll() {
    _expandedIds.clear();
    _session._preSearchExpandedIds?.clear();
    _rebuildTree();
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocListener(
      listeners: [
        BlocListener<CollectionsBloc, CollectionsState>(
          listenWhen: (prev, next) =>
              prev.collections != next.collections ||
              prev.library.sourceOrder != next.library.sourceOrder ||
              (_query.isNotEmpty && prev.library.tags != next.library.tags),
          listener: (_, _) => _rebuildTree(
            reuse: _query.isEmpty && _session._preSearchExpandedIds == null,
          ),
        ),
        BlocListener<TabsBloc, TabsState>(
          listenWhen: (prev, next) =>
              _activeLinkedNodeId(prev) != _activeLinkedNodeId(next),
          listener: (_, state) =>
              _onSelectedNodeChanged(_activeLinkedNodeId(state)),
        ),
      ],
      child: Column(
        children: [
          _CollectionToolbar(
            controller: _searchController,
            onCollapse: _collapseAll,
          ),
          Expanded(child: _viewport(context)),
        ],
      ),
    );
  }

  Widget _viewport(BuildContext context) =>
      BlocBuilder<CollectionsBloc, CollectionsState>(
        // Only switch between loading / empty / tree — not on every tree
        // mutation (the TreeView is driven by _tree, rebuilt in
        // _rebuildTree via the BlocListener above).
        buildWhen: (p, n) =>
            p.workspaceOpening != n.workspaceOpening ||
            p.isLoading != n.isLoading ||
            (n.collections.isEmpty && p.saveFailed != n.saveFailed) ||
            p.collections.isEmpty != n.collections.isEmpty,
        builder: (context, state) {
          if (state.isLoading && state.collections.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }
          if (state.collections.isEmpty) {
            return _buildEmptyState(context, state);
          }
          if (_query.isNotEmpty && _tree.isEmpty) {
            return PaneEmptyState(
              icon: Icons.search_off,
              title: context.l10n.noResults,
              hint: context.l10n.collectionsSearchMiss,
            );
          }
          // Rows have unbounded cross-axis width in the 2D TreeView, so
          // we bound each one to the viewport width (restores the
          // Expanded layout + makes horizontal scroll a no-op). Row
          // height is fixed (the TreeView has no content-sized extent).
          final origin = CollectionActionOrigin.capture(
            context,
            context.read<CollectionsBloc>(),
          );
          final rowHeight = _rowHeight();
          _verticalController.rowExtent = rowHeight;
          final row = TreeRow(extent: FixedTreeRowExtent(rowHeight));
          return LayoutBuilder(
            builder: (context, constraints) {
              final rowWidth = constraints.maxWidth;
              _viewportRows = constraints.maxHeight / rowHeight;
              final projection = _projection;
              final tree = TreeView<_TreeItem>(
                tree: _tree,
                controller: _treeController,
                verticalDetails: ScrollableDetails.vertical(
                  controller: _verticalController,
                ),
                // Indentation is applied manually in the row (see
                // CollectionNodeRow) so the hover/drag highlight spans
                // the full row width.
                indentation: TreeViewIndentationType.none,
                treeRowBuilder: (_) => row,
                onNodeToggle: (node) {
                  final item = node.content;
                  if (item is! _NodeItem) return;
                  final id = item.node.id;
                  if (node.isExpanded) {
                    _expandedIds.add(id);
                  } else {
                    _expandedIds.remove(id);
                  }
                },
                treeNodeBuilder: (context, node, animationStyle) {
                  final item = node.content;
                  if (item is _ExampleItem) {
                    return KeyedSubtree(
                      key: _TreeRowKey(
                        this,
                        state.workspaceOpening,
                        item.rowId,
                      ),
                      child: ExampleRow(
                        origin: origin,
                        canOpen: () => _canOpen(item, projection),
                        key: ValueKey('${item.nodeId}/${item.example.id}'),
                        nodeId: item.nodeId,
                        nodeName: item.nodeName,
                        example: item.example,
                        depth: node.depth ?? 0,
                        rowWidth: rowWidth,
                        rowHeight: rowHeight,
                      ),
                    );
                  }
                  final nodeItem = item as _NodeItem;

                  return BlocSelector<TabsBloc, TabsState, bool>(
                    // A press on a row from a previous workspace must end
                    // there, even if the replacement reuses this node ID.
                    key: _TreeRowKey(this, state.workspaceOpening, item.rowId),
                    selector: (state) =>
                        _activeLinkedNodeId(state) == nodeItem.node.id,
                    builder: (context, selected) => CollectionNodeRow(
                      key: ValueKey(nodeItem.node.id),
                      node: nodeItem.node,
                      origin: origin,
                      canOpen: () => _canOpen(item, projection),
                      isExpanded: node.isExpanded,
                      depth: node.depth ?? 0,
                      onToggle: () => _treeController.toggleNode(node),
                      rowWidth: rowWidth,
                      rowHeight: rowHeight,
                      isSelected: selected,
                    ),
                  );
                },
              );
              // Removing the wrapper during a resize would briefly mount
              // two TreeViews on the same controller. Disable drops in place.
              final allowDrop = !context.isPhone;
              // Typed to NodeDragData (not a bare String) so a dragged
              // TAB neither highlights nor gets accepted by the
              // root-of-tree drop target (D4).
              // Keep cancellation on the tree. A source row may be
              // recycled by the viewport before the drag finishes.
              return EscapeDragRegion(
                enabled: allowDrop,
                child: TextFieldTapRegion(
                  enabled: allowDrop,
                  child: DragTarget<NodeDragData>(
                    onWillAcceptWithDetails: (_) => allowDrop,
                    onAcceptWithDetails: (details) {
                      if (!allowDrop) return;
                      final bloc = context.read<CollectionsBloc>();
                      final id = details.data.nodeId;
                      final parent = CollectionsTreeHelper.parentIdOf(
                        bloc.state.collections,
                        id,
                      );
                      if (parent != null) {
                        bloc.add(
                          MoveNode(id, null, canApply: details.data.canApply),
                        );
                      }
                    },
                    builder: (context, candidateData, rejectedData) => tree,
                  ),
                ),
              );
            },
          );
        },
      );

  Widget _buildEmptyState(BuildContext context, CollectionsState state) {
    final strings = context.l10n;
    if (!state.saveFailed) {
      return PaneEmptyState(
        icon: Icons.folder_open_outlined,
        title: strings.noCollections,
        hint: strings.collectionsHint,
      );
    }
    return PaneEmptyState(
      icon: Icons.folder_off_outlined,
      title: strings.collectionsUnconfirmed,
      // A modal drawer covers the workspace Retry button. Retry just
      // this store here, keeping the query and drawer session mounted.
      footer: Scaffold.hasDrawer(context)
          ? TextButton.icon(
              icon: Icon(Icons.refresh, size: context.appLayout.smallIconSize),
              label: Text(strings.persistenceRetry),
              onPressed: _retrying ? null : _retryCollections,
            )
          : null,
    );
  }

  bool _retrying = false;

  Future<void> _retryCollections() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      // This covers both an unread tree and an unconfirmed last deletion.
      await context.read<CollectionsBloc>().flushPendingSaves();
    } on PersistenceFailure {
      // The bloc keeps the recovery prompt visible.
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }
}

/// TreeView content: either a collection node or one of a leaf's saved
/// examples.
sealed class _TreeItem {
  // Native IDs for nodes. Example IDs are unique only within one request.
  Object get rowId;
}

class _NodeItem extends _TreeItem {
  new(this.node);
  final CollectionNodeEntity node;

  @override
  String get rowId => node.id;
}

class _ExampleItem extends _TreeItem {
  new(this.nodeId, this.nodeName, this.example);
  final String nodeId;
  final String nodeName;
  final SavedExampleEntity example;

  @override
  (String, String) get rowId => (nodeId, example.id);
}

// No widget/BuildContext capture when the importer sends this to a worker.
List<CollectionNodeEntity> _parsePostmanCollection(String content) => [
  PostmanCollectionMapper.fromJson(content),
];
