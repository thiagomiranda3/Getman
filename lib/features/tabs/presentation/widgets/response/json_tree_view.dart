// The TREE body mode: a collapsible, virtualized row list over already-
// decoded JSON, with per-node Copy value / Copy path (JSONPath) / Extract to
// {{var}}. flattenVisibleJsonTree is a pure, unit-testable flatten pass; the
// widget reconciles expanded paths and the visible rows when data changes.
// Keep it mounted with pending=true while a replacement is decoding.
// The C2 toolbar (filter + expand/collapse-all) lives in _buildToolbar;
// filtering unions filter.ancestorPaths into the effective expansion without
// mutating the user's own _expanded set.
// The flatten pass never recurses past kTreeMaxDepth (stack-overflow guard,
// shared with json_tree_filter.dart's walks): content below the cap renders
// as a single "[nested too deep — N more levels]" leaf.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:flutter/services.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/processing/engine.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/action_menu_item.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
import 'package:getman/core/utils/json_path.dart';
import 'package:getman/core/utils/json_path_builder.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_tree_filter.dart';
import 'package:getman/l10n/l10n.dart';

/// A collapsible, virtualized tree view of decoded JSON. Each node offers
/// copy-value and copy-path (JSONPath) actions; container rows toggle on tap.
///
/// [onExtract] (optional) adds an "Extract to {{var}}" action carrying the
/// node's JSONPath. The response pane currently provides copy actions only.
class JsonTreeView extends StatefulWidget {
  const new({
    required this.data,
    this.onExtract,
    this.source,
    this.filterFocusNode,
    this.pending = false,
    @visibleForTesting this.maxDepth = kTreeMaxDepth,
    super.key,
  });

  /// Already-decoded JSON (object / array / scalar).
  final Object? data;
  final String? source;

  /// Keep the filter and reading position while waiting for a new document.
  /// The outgoing rows and their copy actions are unavailable in this state.
  final bool pending;

  /// Called with a node's JSONPath when the user picks "Extract to {{var}}".
  final void Function(String jsonPath)? onExtract;

  /// Focus node for the TREE filter field. C1's find button focuses it when
  /// the body mode is TREE. Owned (created/disposed) by the caller.
  final FocusNode? filterFocusNode;

  /// Recursion ceiling threaded into every walk (flatten / filter /
  /// expand-all planning). Production always uses [kTreeMaxDepth]; tests
  /// override it so the "[nested too deep]" marker is reachable on a
  /// shallow, cheap fixture.
  final int maxDepth;

  @override
  State<JsonTreeView> createState() => _JsonTreeViewState();
}

/// A single visible row in the JSON tree.
class JsonTreeNode {
  new({
    required this.path,
    required this.label,
    required this.value,
    required this.depth,
    this.isDepthTruncation = false,
  });

  final String path;
  final String label;
  final Object? value;
  final int depth;

  /// True for the synthetic "[nested too deep — N more levels]" leaf emitted
  /// in place of content past the depth cap (see [kTreeMaxDepth]). Its
  /// [path] is not a JSONPath and it carries no value, so the row renders
  /// without a preview or an actions menu.
  final bool isDepthTruncation;

  bool get isContainer => value is Map || value is List;

  /// Compact preview shown to the right of the key.
  String get preview {
    if (isDepthTruncation) return '';
    final v = value;
    if (v is Map) return '{ ${v.length} }';
    if (v is List) return '[ ${v.length} ]';
    if (v is String) return '"$v"';
    return v == null ? 'null' : v.toString();
  }
}

/// Max nesting depth of [root]'s subtree, walked with an explicit stack so
/// the measurement itself can't overflow — feeds the "N more levels" count
/// in the depth-truncation marker. Direct children are 1 level below.
int _levelsBelow(Object? root) {
  var deepest = 0;
  final stack = <(Object?, int)>[(root, 0)];
  while (stack.isNotEmpty) {
    final (value, depth) = stack.removeLast();
    final children = value is Map
        ? value.values
        : value is List
        ? value
        : const <Object?>[];
    for (final child in children) {
      if (depth + 1 > deepest) deepest = depth + 1;
      if (child is Map || child is List) stack.add((child, depth + 1));
    }
  }
  return deepest;
}

/// The single leaf emitted in place of [parent]'s children when they would
/// render past the depth cap. The synthetic `#truncated` path suffix keeps
/// the row id unique per truncated container without colliding with any
/// JSONPath the builder can produce.
JsonTreeNode _depthTruncationNode(
  AppLocalizations strings,
  String parentPath,
  Object? parent,
  int depth,
) {
  final levels = _levelsBelow(parent);
  return JsonTreeNode(
    path: '$parentPath#truncated',
    label: levels == 1 ? strings.deepOne : strings.deepMore(levels),
    value: null,
    depth: depth,
    isDepthTruncation: true,
  );
}

/// Flattens [data] into the visible row list given the set of [expanded] paths.
/// Pure (no widget/state deps) so it is unit-testable and benchmarkable, and so
/// the view can memoize its result across rebuilds that don't change
/// data/expansion. Paths use [JsonPathBuilder] grammar.
///
/// When [filter] is non-null, only kept rows are emitted: matched nodes, their
/// ancestors, and descendants of matched nodes (so an expanded matched
/// container still shows its children).
///
/// Recursion never descends past [maxDepth] (default [kTreeMaxDepth], the
/// stack-overflow guard): an expanded container whose children would render
/// past the cap gets a single "[nested too deep — N more levels]" leaf
/// instead.
List<JsonTreeNode> flattenVisibleJsonTree({
  required Object? data,
  required Set<String> expanded,
  AppLocalizations? localizations,
  JsonTreeFilterResult? filter,
  int maxDepth = kTreeMaxDepth,
}) {
  final out = <JsonTreeNode>[];

  void flatten(
    Object? value,
    String path,
    String label,
    int depth, {
    required bool underMatch,
  }) {
    final kept =
        filter == null ||
        underMatch ||
        filter.matchedPaths.contains(path) ||
        filter.ancestorPaths.contains(path);
    if (!kept) return;
    out.add(JsonTreeNode(path: path, label: label, value: value, depth: depth));
    if (!expanded.contains(path)) return;
    final hasChildren = value is Map
        ? value.isNotEmpty
        : value is List && value.isNotEmpty;
    if (hasChildren && depth + 1 >= maxDepth) {
      // Depth guard (kTreeMaxDepth): don't recurse — stand in for the whole
      // subtree with one marker leaf.
      out.add(
        _depthTruncationNode(localizations ?? english, path, value, depth + 1),
      );
      return;
    }
    final childUnderMatch =
        underMatch || (filter?.matchedPaths.contains(path) ?? false);
    if (value is Map) {
      for (final e in value.entries) {
        flatten(
          e.value,
          JsonPathBuilder.appendKey(path, e.key.toString()),
          e.key.toString(),
          depth + 1,
          underMatch: childUnderMatch,
        );
      }
    } else if (value is List) {
      for (var i = 0; i < value.length; i++) {
        flatten(
          value[i],
          JsonPathBuilder.appendIndex(path, i),
          '[$i]',
          depth + 1,
          underMatch: childUnderMatch,
        );
      }
    }
  }

  if (data is Map) {
    for (final e in data.entries) {
      flatten(
        e.value,
        JsonPathBuilder.appendKey(JsonPathBuilder.root, e.key.toString()),
        e.key.toString(),
        0,
        underMatch: false,
      );
    }
  } else if (data is List) {
    for (var i = 0; i < data.length; i++) {
      flatten(
        data[i],
        JsonPathBuilder.appendIndex(JsonPathBuilder.root, i),
        '[$i]',
        0,
        underMatch: false,
      );
    }
  } else if (filter == null ||
      filter.matchedPaths.contains(JsonPathBuilder.root)) {
    out.add(
      JsonTreeNode(
        path: JsonPathBuilder.root,
        label: r'$',
        value: data,
        depth: 0,
      ),
    );
  }
  return out;
}

/// Keying the list to its document creates a fresh position. Seed that
/// position before layout so inserted rows never cause a one-frame jump,
/// even in an offstage tab. A removed top row can fall back to its neighbor.
class _TreeScrollController extends ScrollController {
  new() : super(keepScrollOffset: false);

  final _visible = <String, double>{};
  double _start = 0;
  double _extent = 0;
  double _padding = 0;

  @override
  double get initialScrollOffset => _start;

  void resetAnchor() {
    _start = 0;
    _visible.clear();
  }

  void remember(List<JsonTreeNode>? rows) {
    if (rows == null || !hasClients || _extent == 0) return;
    resetAnchor();
    if (offset <= _padding || !position.hasViewportDimension) return;
    final start = ((offset - _padding) / _extent).floor();
    final end = start + (position.viewportDimension / _extent).ceil();
    for (var i = start; i < end && i < rows.length; i++) {
      _visible[rows[i].path] = offset - i * _extent;
    }
  }

  void prepare(List<JsonTreeNode> rows, double extent, double padding) {
    _extent = extent;
    _padding = padding;
    if (_visible.isEmpty) return;
    for (var i = 0; i < rows.length; i++) {
      final displacement = _visible[rows[i].path];
      if (displacement == null) continue;
      _start = math.max(0, i * extent + displacement);
      break;
    }
    _visible.clear();
  }
}

class _JsonTreeViewState extends State<JsonTreeView> {
  final _scroll = _TreeScrollController();
  Set<String> _expanded = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _flat = null;
  }

  // Cached flattened rows; invalidated only when data, expansion, or the
  // filter changes — not on theme/hover-driven rebuilds.
  List<JsonTreeNode>? _flat;

  int _generation = 0;
  // Large filters run in workers. Their ancestorPaths are unioned into
  // the effective expansion (a transient lens; the user's own expansion set
  // is restored untouched when the filter clears).
  //
  // Toggling is always relative to the *effective* expansion, but only paths
  // that are effectively expanded via `_expanded` itself get persisted there.
  // A path that's effectively expanded ONLY because it's a filter ancestor
  // never touches `_expanded` when toggled — collapsing/re-expanding it is
  // recorded in `_filterCollapsedOverrides` instead, a session-visual layer
  // scoped to the current filter. Without this split, tapping a
  // filter-revealed ancestor to collapse it would find it absent from
  // `_expanded` and *add* it (toggle sees "not expanded" -> "expand"),
  // silently persisting an expansion the user never asked for — so clearing
  // the filter would leave that node (and its children) visible when they
  // shouldn't be. Overrides are cleared whenever the filter clears, the
  // query text changes to a different value (a changed query IS a new
  // filter — a collapse recorded under the old query must not suppress
  // auto-expansion under the new one). A refresh keeps overrides only for
  // paths that are still ancestors of matches.
  final TextEditingController _filterQuery = TextEditingController();
  JsonTreeFilterResult? _filter;
  final Set<String> _filterCollapsedOverrides = {};

  @override
  void initState() {
    super.initState();
    _filterQuery.addListener(_onFilterChanged);
    _seedExpansion();
  }

  @override
  void dispose() {
    _filterQuery.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(JsonTreeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pending != oldWidget.pending ||
        !identical(oldWidget.data, widget.data) ||
        oldWidget.maxDepth != widget.maxDepth) {
      _scroll.remember(_flat);
      _flat = null;
      _filter = null;
      if (widget.pending) {
        _generation++;
        return;
      }
      if (oldWidget.maxDepth != widget.maxDepth) {
        _expanded.clear();
        _filterCollapsedOverrides.clear();
        _seedExpansion();
      } else {
        _seedExpansion(oldWidget.data);
      }
      _filter = _requestFilter(_lastFilterText);
      if (_filter != null) {
        _filterCollapsedOverrides.retainAll(_filter!.ancestorPaths);
      }
    }
  }

  JsonTreeFilterResult? _requestFilter(String query) {
    final generation = ++_generation;
    if (query.isEmpty || widget.pending) return null;
    final source = widget.source;
    if (source != null && source.length > kTreeInlineDecodeLimit) {
      unawaited(_loadMatches(source, query, generation));
      return _filter;
    }
    return filterJsonTree(
      data: widget.data,
      query: query,
      maxDepth: widget.maxDepth,
    );
  }

  Future<void> _loadMatches(String source, String query, int generation) async {
    final depth = widget.maxDepth;
    JsonTreeFilterResult? result;
    if (kIsWeb) {
      final raw = await processDocument<String>(
        DocumentTask.treeFilter,
        source,
        jsonEncode([query, depth, kTreeFilterMaxRevealedNodes]),
      );
      if (raw != null) {
        final row = jsonDecode(raw) as List;
        result = JsonTreeFilterResult(
          matchedPaths: Set<String>.from(row[0] as List),
          ancestorPaths: Set<String>.from(row[1] as List),
          matchCount: row[2] as int,
          truncated: row[3] as bool,
        );
      }
    }
    result ??= await compute(_scanTree, (
      source,
      query,
      depth,
    ), debugLabel: 'tree.filter');
    if (!mounted || generation != _generation) return;
    setState(() {
      _filterCollapsedOverrides.retainAll(result!.ancestorPaths);
      _filter = result;
      _flat = null;
    });
  }

  /// Last filter text acted on — a TextEditingController also notifies on
  /// SELECTION-only changes (clicking back into the field to refine the
  /// query), which must not clear the collapse overrides or re-run the
  /// filter: only an actual text change starts a new filter session.
  String _lastFilterText = '';

  void _onFilterChanged() {
    final query = _filterQuery.text.trim().toLowerCase();
    if (query == _lastFilterText) return;
    _lastFilterText = query;
    _scroll.resetAnchor();
    setState(() {
      final next = _requestFilter(query);
      // The override layer is scoped to "the currently active filter" — ANY
      // query change (including to a different non-empty query, not just to
      // empty) starts a new filter session, so overrides from the previous
      // query must never carry over: otherwise a collapse recorded under
      // query A could keep suppressing auto-expansion for a match that only
      // exists under query B.
      _filterCollapsedOverrides.clear();
      _filter = next;
      _flat = null;
    });
  }

  void _expandAll() {
    final plan = planExpandAll(data: widget.data, maxDepth: widget.maxDepth);
    setState(() {
      _expanded
        ..clear()
        ..addAll(plan.containerPaths);
      _filterCollapsedOverrides.clear();
      _flat = null;
    });
    if (plan.limitedToDepth) {
      showAppSnackBar(context, context.l10n.largeTree);
    }
  }

  void _collapseAll() {
    setState(() {
      _expanded.clear();
      _filterCollapsedOverrides.clear();
      _flat = null;
    });
  }

  /// New top-level containers start open. Preserve the user's choices for
  /// surviving branches. Resolve only previously open nested paths instead
  /// of walking all descendants of every refreshed document.
  void _seedExpansion([Object? previous]) {
    final root = widget.data;
    final next = <String>{};
    void seed(Object? value, Object? old, String path) {
      if (value is! Map && value is! List) return;
      if (old is! Map && old is! List || _expanded.contains(path)) {
        next.add(path);
      }
    }

    if (root is Map) {
      for (final e in root.entries) {
        seed(
          e.value,
          previous is Map ? previous[e.key] : null,
          JsonPathBuilder.appendKey(JsonPathBuilder.root, e.key.toString()),
        );
      }
    } else if (root is List) {
      for (var i = 0; i < root.length; i++) {
        seed(
          root[i],
          previous is List && i < previous.length ? previous[i] : null,
          JsonPathBuilder.appendIndex(JsonPathBuilder.root, i),
        );
      }
    }
    for (final path in _expanded) {
      if (next.contains(path)) continue;
      final value = JsonPath.read(root, path);
      if (value is Map || value is List) next.add(path);
    }
    _expanded = next;
  }

  void _toggle(String path) {
    setState(() {
      final filter = _filter;
      if (filter != null && filter.ancestorPaths.contains(path)) {
        // This node is open only because the active filter auto-expanded it
        // as an ancestor of a match — never persist a toggle of it into
        // `_expanded` (see the field-doc comment above `_filter`).
        if (!_filterCollapsedOverrides.remove(path)) {
          _filterCollapsedOverrides.add(path);
        }
      } else {
        if (!_expanded.remove(path)) _expanded.add(path);
      }
      _flat = null;
    });
  }

  void _copyValue(JsonTreeNode node, CopyText copy) {
    final text = node.value is Map || node.value is List
        ? const JsonEncoder.withIndent('  ').convert(node.value)
        : node.value?.toString() ?? 'null';
    copy(text, context.l10n.valueCopied);
  }

  void _copyPath(JsonTreeNode node, CopyText copy) {
    // Same guard as the extract action: a key the builder can't represent
    // (e.g. containing `]`) yields a path JsonPath will never parse — copying
    // it as a usable path would give the user a broken query.
    if (!JsonPath.isValid(node.path)) {
      showAppSnackBar(context, context.l10n.invalidPath);
      return;
    }
    copy(node.path, context.l10n.pathCopied(node.path));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final layout = context.appLayout;
    final theme = Theme.of(context);
    final filter = _filter;
    final loading =
        widget.pending || (_lastFilterText.isNotEmpty && filter == null);

    return ColoredBox(
      color: palette.codeBackground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(builder: _buildToolbar),
          if (filter != null && filter.truncated)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: layout.pagePadding),
              child: Text(
                context.l10n.refineFilter,
                key: const ValueKey('tree_filter_truncated'),
                style: TextStyle(
                  fontSize: layout.fontSizeSmall,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : LayoutBuilder(builder: _buildRows),
          ),
        ],
      ),
    );
  }

  Widget _buildRows(BuildContext context, BoxConstraints constraints) {
    final layout = context.appLayout;
    final filter = _filter;
    final effectiveExpanded = filter == null
        ? _expanded
        : ({..._expanded, ...filter.ancestorPaths}
            ..removeAll(_filterCollapsedOverrides));
    final nodes = _flat ??= flattenVisibleJsonTree(
      localizations: context.l10n,
      data: widget.data,
      expanded: effectiveExpanded,
      filter: filter,
      maxDepth: widget.maxDepth,
    );
    final extent = math.max(
      math.max(context.touchTargetMin, layout.treeRowExtent),
      MediaQuery.textScalerOf(context).scale(layout.fontSizeCode) * 2,
    );
    _scroll.prepare(nodes, extent, layout.tabSpacing);
    return ListView.builder(
      key: ObjectKey(widget.data),
      controller: _scroll,
      itemExtent: extent,
      padding: EdgeInsets.symmetric(vertical: layout.tabSpacing),
      itemCount: nodes.length,
      itemBuilder: (context, i) => _TreeRow(
        node: nodes[i],
        width: constraints.maxWidth,
        expanded: effectiveExpanded.contains(nodes[i].path),
        onToggle: () => _toggle(nodes[i].path),
        onCopyValue: (copy) => _copyValue(nodes[i], copy),
        onCopyPath: (copy) => _copyPath(nodes[i], copy),
        onExtract: widget.onExtract == null
            ? null
            : () => widget.onExtract!(nodes[i].path),
      ),
    );
  }

  /// C2 toolbar: filter field (+ match count suffix) and expand/collapse-all.
  Widget _buildToolbar(BuildContext context, BoxConstraints bounds) {
    final layout = context.appLayout;
    final filter = _filter;
    final gap = bounds.maxWidth < layout.responseFilterMinWidth
        ? layout.tabSpacing
        : layout.pagePadding;
    final width = math.max<double>(0, bounds.maxWidth - 2 * gap);
    final action = math.max(layout.treeRowExtent, context.touchTargetMin);
    final stacked = width < 5 * action;
    return Padding(
      padding: EdgeInsets.fromLTRB(gap, layout.tabSpacing, gap, 0),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.end,
        children: [
          SizedBox(
            width: stacked ? width : width - 2 * action,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape):
                    _filterQuery.clear,
              },
              child: TextField(
                key: const ValueKey('tree_filter_field'),
                selectAllOnFocus: false,
                controller: _filterQuery,
                focusNode: widget.filterFocusNode,
                decoration: InputDecoration(
                  hintText: context.l10n.filter,
                  isDense: true,
                  prefixIcon: stacked
                      ? null
                      : Icon(Icons.search, size: layout.iconSize),
                  suffixText: filter == null
                      ? null
                      : stacked
                      ? filter.matchCount.toString()
                      : (filter.matchCount == 1
                            ? context.l10n.match
                            : context.l10n.matches(filter.matchCount)),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: stacked ? gap : layout.inputPadding,
                    vertical: layout.inputPaddingVertical,
                  ),
                ),
              ),
            ),
          ),
          SizedBox.square(
            dimension: action,
            child: IconButton(
              key: const ValueKey('tree_expand_all'),
              tooltip: context.l10n.expandAll,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.unfold_more, size: layout.iconSize),
              onPressed: widget.pending ? null : _expandAll,
            ),
          ),
          SizedBox.square(
            dimension: action,
            child: IconButton(
              key: const ValueKey('tree_collapse_all'),
              tooltip: context.l10n.collapseAll,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.unfold_less, size: layout.iconSize),
              onPressed: widget.pending ? null : _collapseAll,
            ),
          ),
        ],
      ),
    );
  }
}

class _TreeRow extends StatefulWidget {
  const new({
    required this.node,
    required this.width,
    required this.expanded,
    required this.onToggle,
    required this.onCopyValue,
    required this.onCopyPath,
    required this.onExtract,
  });

  final JsonTreeNode node;
  final double width;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<CopyText> onCopyValue;
  final ValueChanged<CopyText> onCopyPath;
  final VoidCallback? onExtract;

  @override
  State<_TreeRow> createState() => _TreeRowState();
}

class _TreeRowState extends State<_TreeRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final palette = context.appPalette;
    final typography = context.appTypography;
    final node = widget.node;
    // Reserve the menu target and at least 40% of the rest for key + value.
    // Deep paths grow their indentation only while the pane can afford it.
    final space = math.max<double>(0, widget.width - kMinInteractiveDimension);
    final gap = math.min(layout.tabSpacing, space / 20);
    final inset = math.min(layout.pagePadding, space / 10);
    final arrow = math.min(layout.iconSize, space / 5);
    final indent = math.min(
      inset + node.depth * layout.depthPaddingMultiplier,
      space / 5,
    );
    final labelWidth = space - indent - inset - arrow - 2 * gap;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        onTap: node.isContainer ? widget.onToggle : null,
        child: Padding(
          padding: EdgeInsets.only(left: indent, right: inset),
          child: Row(
            children: [
              SizedBox(
                width: arrow,
                child: node.isContainer
                    ? Icon(
                        widget.expanded
                            ? Icons.arrow_drop_down
                            : Icons.arrow_right,
                        size: arrow,
                        color: theme.colorScheme.onSurface,
                      )
                    : null,
              ),
              SizedBox(width: gap),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: node.isDepthTruncation
                      ? labelWidth
                      : labelWidth / 2,
                ),
                child: Text(
                  node.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: typography.codeFontFamily,
                    fontSize: layout.fontSizeCode,
                    color: theme.colorScheme.primary,
                    fontWeight: typography.titleWeight,
                  ),
                ),
              ),
              SizedBox(width: gap),
              Flexible(
                child: Text(
                  node.preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: typography.codeFontFamily,
                    fontSize: layout.fontSizeCode,
                    color: node.isContainer
                        ? theme.colorScheme.secondary
                        : palette.variableResolved,
                  ),
                ),
              ),
              // The depth-truncation marker is informational only: it has no
              // value to copy and no JSONPath, so it gets no actions menu.
              if (!node.isDepthTruncation)
                CopyFeedback(
                  source: node,
                  builder: (copy, status) => AnimatedOpacity(
                    opacity: _hovered || status != null ? 1 : 0.25,
                    duration: const Duration(milliseconds: 120),
                    child: PopupMenuButton<String>(
                      key: ValueKey('tree_menu_${node.path}'),
                      tooltip: context.l10n.nodeActions,
                      icon: Icon(
                        status ?? Icons.more_vert,
                        size: layout.iconSize,
                        color: theme.colorScheme.onSurface,
                      ),
                      padding: EdgeInsets.zero,
                      onSelected: (action) {
                        switch (action) {
                          case 'value':
                            widget.onCopyValue(copy);
                          case 'path':
                            widget.onCopyPath(copy);
                          case 'extract':
                            widget.onExtract?.call();
                        }
                      },
                      itemBuilder: (context) => [
                        actionMenuItem(
                          context,
                          'value',
                          context.l10n.copyValue,
                          Icons.copy,
                        ),
                        actionMenuItem(
                          context,
                          'path',
                          context.l10n.copyPath,
                          Icons.account_tree_outlined,
                        ),
                        if (widget.onExtract != null)
                          actionMenuItem(
                            context,
                            'extract',
                            context.l10n.extractVar,
                            Icons.data_object,
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

JsonTreeFilterResult _scanTree((String, String, int) input) => filterJsonTree(
  data: jsonDecode(input.$1),
  query: input.$2,
  maxDepth: input.$3,
);
