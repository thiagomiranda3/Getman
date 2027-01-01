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
import 'package:getman/core/ui/widgets/app_focus_outline.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
import 'package:getman/core/utils/json_path.dart';
import 'package:getman/core/utils/json_path_builder.dart';
import 'package:getman/features/tabs/presentation/widgets/response/json_tree_filter.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_reading_position.dart';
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
    this.reading,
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

  /// The parent supplies this only for the lifetime of one result. A mounted
  /// tree reconciles new data itself, without consulting a saved position.
  final ResponseTreePosition? reading;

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
    required String this._path,
    required String label,
    required this.value,
    required this.depth,
    this.isDepthTruncation = false,
  }) : _part = label,
       _parent = null;

  new _child(this._parent, this._part, this.value, this.depth)
    : isDepthTruncation = false;

  // A wide array can have tens of thousands of leaves. Only a laid-out
  // leaf needs its own index label or a copy of the entire parent path.
  final String? _parent;
  final Object _part;
  (String, Object) get _identity => (_parent ?? path, _part);
  String? _path;
  String get path => _path ??= _part is int
      ? JsonPathBuilder.appendIndex(_parent!, _part)
      : JsonPathBuilder.appendKey(_parent!, _part as String);
  String get label => _part is int ? '[$_part]' : _part as String;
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

  void children(
    Object? value,
    String parent,
    int depth, {
    required bool underMatch,
  }) {
    final lens = underMatch ? null : filter;
    void add(Object key, Object? child) {
      final node = JsonTreeNode._child(parent, key, child, depth);
      final matched = lens?.matchedPaths.contains(node.path) ?? false;
      if (lens != null && !matched && !lens.ancestorPaths.contains(node.path)) {
        return;
      }
      out.add(node);
      if (!node.isContainer || !expanded.contains(node.path)) return;
      if (depth + 1 >= maxDepth) {
        if (child is Map ? child.isNotEmpty : (child! as List).isNotEmpty) {
          out.add(
            _depthTruncationNode(
              localizations ?? english,
              node.path,
              child,
              depth + 1,
            ),
          );
        }
        return;
      }
      children(child, node.path, depth + 1, underMatch: underMatch || matched);
    }

    // A scan already counted the matches. For wide siblings, select only
    // possible children from its bounded paths. The exact path check in add
    // is still authoritative, including keys containing dots or brackets.
    final count = value is Map ? value.length : (value! as List).length;
    final paths =
        lens != null &&
            count > lens.matchedPaths.length + lens.ancestorPaths.length
        ? lens.matchedPaths.followedBy(lens.ancestorPaths)
        : null;
    if (value is Map) {
      if (paths == null) {
        for (final e in value.entries) {
          add(e.key.toString(), e.value);
        }
      } else {
        final names = _candidateKeys(parent, paths);
        for (final key in value.keys) {
          final name = key.toString();
          if (names.contains(name)) add(name, value[key]);
        }
      }
    } else if (value is List) {
      if (paths == null) {
        for (var i = 0; i < value.length; i++) {
          add(i, value[i]);
        }
      } else {
        for (final index in _candidateIndices(parent, paths)) {
          if (index >= 0 && index < count) add(index, value[index]);
        }
      }
    }
  }

  if (data is Map || data is List) {
    children(data, JsonPathBuilder.root, 0, underMatch: false);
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

Set<String> _candidateKeys(String parent, Iterable<String> paths) {
  final dot = '$parent.';
  final quoted = '$parent[';
  return {
    for (final path in paths)
      if (path.startsWith(dot))
        path.substring(dot.length)
      else if (path.startsWith(quoted) && path.length >= parent.length + 4)
        path.substring(parent.length + 2, path.length - 2),
  };
}

List<int> _candidateIndices(String parent, Iterable<String> paths) {
  final prefix = '$parent[';
  final indices = <int>{};
  for (final path in paths) {
    if (!path.startsWith(prefix) || !path.endsWith(']')) continue;
    final index = int.tryParse(path.substring(prefix.length, path.length - 1));
    if (index != null) indices.add(index);
  }
  return indices.toList()..sort();
}

typedef _Anchor = ({Object part, double displacement});

/// Keying the list to its document and query creates a fresh position.
/// Seed it before layout so inserted rows never cause a one-frame jump,
/// even in an offstage tab. A removed top row can fall back to its neighbor.
class _TreeScrollController extends ScrollController {
  new() : super(keepScrollOffset: false);

  final _visible = <String, _Anchor>{};
  final _beforeFilter = <String, _Anchor>{};
  double _start = 0;
  double _unfilteredTop = 0;
  double get currentTop => hasClients ? math.max(0, offset) : _start;
  double _extent = 0;
  double _padding = 0;

  @override
  double get initialScrollOffset => _start;

  void resetAnchor() {
    _start = 0;
    _visible.clear();
  }

  // Keep only the visible paths and their offsets, never the old document.
  // A new query starts at zero. Clearing it returns to the manual tree.
  void changeFilter(
    List<JsonTreeNode>? rows, {
    required bool entering,
    required bool leaving,
  }) {
    if (entering) {
      _unfilteredTop = currentTop;
      remember(rows);
      _beforeFilter.addAll(_visible);
    }
    resetAnchor();
    if (leaving) {
      // An evicted tree knows the unfiltered offset for this exact document.
      // A mounted tree can use the more precise path anchors as usual.
      if (_beforeFilter.isEmpty) _start = _unfilteredTop;
      _unfilteredTop = 0;
      _visible.addAll(_beforeFilter);
      _beforeFilter.clear();
    }
  }

  void reconcile(Object? data, {required bool waiting}) {
    _unfilteredTop = 0;
    bool removed(String path, _Anchor _) => !JsonPath.lookup(data, path).found;
    _beforeFilter.removeWhere(removed);
    // An inline refresh consumes visible anchors in prepare. A pending
    // search might be replaced again before its rows are ever built.
    if (waiting) _visible.removeWhere(removed);
  }

  void remember(List<JsonTreeNode>? rows) {
    if (rows == null || !hasClients || _extent == 0) return;
    resetAnchor();
    if (offset <= 0 || !position.hasViewportDimension) return;
    final start = math.max(0, ((offset - _padding) / _extent).floor());
    final end = start + (position.viewportDimension / _extent).ceil();
    for (var i = start; i < end && i < rows.length; i++) {
      final row = rows[i];
      _visible[row.path] = (
        part: row._part,
        displacement: offset - i * _extent,
      );
    }
  }

  void prepare(List<JsonTreeNode> rows, double extent, double padding) {
    _extent = extent;
    _padding = padding;
    if (_visible.isEmpty) return;
    // Avoid materializing every preceding JSONPath just to find a few
    // visible siblings when reading near the end of a large array.
    final parts = {for (final anchor in _visible.values) anchor.part};
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (!parts.contains(row._part)) continue;
      final anchor = _visible[row.path];
      if (anchor == null) continue;
      _start = math.max(0, i * extent + anchor.displacement);
      break;
    }
    _visible.clear();
  }
}

class _JsonTreeViewState extends State<JsonTreeView> {
  final _scroll = _TreeScrollController();
  Set<String> _expanded = {};

  // Invalidate on changes to data, expansion, filter or the localized
  // depth marker. Theme and hover rebuilds can reuse the same rows.
  AppLocalizations? _strings;
  List<JsonTreeNode>? _flat;

  // Only the focused row needs to move to a new index. A held pointer on
  // another row must not activate whatever moved under it. Keep the path
  // parts without retaining either the old document or an index of it.
  (String, Object)? _focusedRow;

  void _trackFocus(JsonTreeNode node, bool focused) {
    if (focused) {
      _focusedRow = node._identity;
    } else if (_focusedRow == node._identity) {
      _focusedRow = null;
    }
  }

  int _generation = 0;
  bool _filterRequested = false;
  bool _filterInFlight = false;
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

  bool get _loading =>
      widget.pending || (_lastFilterText.isNotEmpty && _filter == null);

  late JsonTreeInk _ink;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ink = context.appPalette.jsonTreeInk(
      Theme.of(context),
      highContrast: MediaQuery.highContrastOf(context),
    );
  }

  @override
  void initState() {
    super.initState();
    final reading = widget.reading;
    final expanded = reading?.expanded;
    if (expanded == null) {
      _seedExpansion();
    } else {
      _expanded = expanded.toSet();
    }
    if (reading != null) {
      _scroll
        .._start = reading.top
        .._unfilteredTop = reading.unfilteredTop;
      if (reading.filter case final input?) {
        _filterQuery.value = input;
        _lastFilterText = input.text.trim().toLowerCase();
        _filterCollapsedOverrides.addAll(reading.collapsed);
        _filter = _requestFilter(_lastFilterText);
      }
    }
    _filterQuery.addListener(_onFilterChanged);
  }

  // Never walk an unbounded set at memory pressure or retain a document
  // through substrings. Partial sets could collapse unvisited branches.
  static Set<String>? _boundedPaths(Set<String> paths) {
    if (paths.length > 128) return null;
    var remaining = 4096;
    final result = <String>{};
    for (final path in paths) {
      remaining -= path.length;
      if (remaining < 0) return null;
      result.add(String.fromCharCodes(path.codeUnits));
    }
    return result;
  }

  @override
  void deactivate() {
    final reading = widget.reading;
    if (reading != null && !widget.pending) {
      final input = _filterQuery.value;
      final keep = input.text.length <= 4096;
      final filtered = _lastFilterText.isNotEmpty;
      reading
        ..expanded = _boundedPaths(_expanded)
        ..filter = keep && input.text.isNotEmpty
            ? input.copyWith(
                text: String.fromCharCodes(input.text.codeUnits),
                composing: TextRange.empty,
              )
            : null
        ..collapsed = keep && filtered
            ? _boundedPaths(_filterCollapsedOverrides) ?? const {}
            : const {}
        ..top = filtered && !keep ? _scroll._unfilteredTop : _scroll.currentTop
        ..unfilteredTop = keep && filtered ? _scroll._unfilteredTop : 0;
    }
    super.deactivate();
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
        _filterRequested = false;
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
      _scroll.reconcile(widget.data, waiting: _loading);
      if (_filter != null) {
        _filterCollapsedOverrides.retainAll(_filter!.ancestorPaths);
      }
    }
  }

  JsonTreeFilterResult? _requestFilter(String query) {
    _generation++;
    _filterRequested = false;
    if (query.isEmpty || widget.pending) return null;
    final source = widget.source;
    if (source != null && source.length > kTreeInlineDecodeLimit) {
      _filterRequested = true;
      if (!_filterInFlight) unawaited(_drainFilters());
      return null;
    }
    return filterJsonTree(
      data: widget.data,
      query: query,
      maxDepth: widget.maxDepth,
    );
  }

  // At most one scan per viewer. Read the newest request when the current
  // worker finishes, skipping intermediate keystrokes and retired responses.
  Future<void> _drainFilters() async {
    _filterInFlight = true;
    try {
      while (mounted && _filterRequested) {
        _filterRequested = false;
        await _loadMatches(widget.source!, _lastFilterText, _generation);
      }
    } finally {
      _filterInFlight = false;
    }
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
      if (!mounted || generation != _generation) return;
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
    _scroll.changeFilter(
      _flat,
      entering: _lastFilterText.isEmpty,
      leaving: query.isEmpty,
    );
    _lastFilterText = query;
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
      _filterCollapsedOverrides
        ..clear()
        ..addAll(_filter?.ancestorPaths ?? const {});
      _flat = null;
    });
  }

  /// New top-level containers start open. Preserve the user's choices for
  /// surviving branches. Resolve only previously open nested paths instead
  /// of walking all descendants of every refreshed document.
  void _seedExpansion([Object? previous]) {
    final root = widget.data;
    final next = <String>{};
    void seed(Object? value, Object? old, Object part) {
      if (value is! Map && value is! List) return;
      final path = part is int
          ? JsonPathBuilder.appendIndex(JsonPathBuilder.root, part)
          : JsonPathBuilder.appendKey(JsonPathBuilder.root, part as String);
      if (old is! Map && old is! List || _expanded.contains(path)) {
        next.add(path);
      }
    }

    if (root is Map) {
      for (final e in root.entries) {
        seed(
          e.value,
          previous is Map ? previous[e.key] : null,
          e.key.toString(),
        );
      }
    } else if (root is List) {
      for (var i = 0; i < root.length; i++) {
        seed(
          root[i],
          previous is List && i < previous.length ? previous[i] : null,
          i,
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
    final filter = _filter;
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
                  color: _ink.control,
                ),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : LayoutBuilder(builder: _buildRows),
          ),
        ],
      ),
    );
  }

  Widget _buildRows(BuildContext context, BoxConstraints constraints) {
    final layout = context.appLayout;
    final strings = context.l10n;
    if (!identical(_strings, strings)) {
      _strings = strings;
      _flat = null;
    }
    final filter = _filter;
    final effectiveExpanded = filter == null
        ? _expanded
        : ({..._expanded, ...filter.ancestorPaths}
            ..removeAll(_filterCollapsedOverrides));
    final focus = _flat == null ? _focusedRow : null;
    final nodes = _flat ??= flattenVisibleJsonTree(
      localizations: strings,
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
      key: ValueKey(_generation),
      controller: _scroll,
      itemExtent: extent,
      padding: EdgeInsets.symmetric(vertical: layout.tabSpacing),
      itemCount: nodes.length,
      findChildIndexCallback: focus == null
          ? null
          : (key) {
              if (key != ValueKey(focus)) return null;
              final i = nodes.indexWhere(
                (node) => node._part == focus.$2 && node._identity == focus,
              );
              return i < 0 ? null : i;
            },
      itemBuilder: (context, i) => _TreeRow(
        key: ValueKey(nodes[i]._identity),
        onFocusChange: (focused) => _trackFocus(nodes[i], focused),
        ink: _ink,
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
    final style = AppFocusOutline.iconStyle(context, color: _ink.key);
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
              style: style,
              color: _ink.control,
              disabledColor: _ink.disabled,
              tooltip: context.l10n.expandAll,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.unfold_more, size: layout.iconSize),
              onPressed: _loading ? null : _expandAll,
            ),
          ),
          SizedBox.square(
            dimension: action,
            child: IconButton(
              key: const ValueKey('tree_collapse_all'),
              style: style,
              color: _ink.control,
              disabledColor: _ink.disabled,
              tooltip: context.l10n.collapseAll,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.unfold_less, size: layout.iconSize),
              onPressed: _loading ? null : _collapseAll,
            ),
          ),
        ],
      ),
    );
  }
}

class _TreeRow extends StatefulWidget {
  const new({
    required super.key,
    required this.onFocusChange,
    required this.ink,
    required this.node,
    required this.width,
    required this.expanded,
    required this.onToggle,
    required this.onCopyValue,
    required this.onCopyPath,
    required this.onExtract,
  });

  final JsonTreeNode node;
  final JsonTreeInk ink;
  final ValueChanged<bool> onFocusChange;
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
    final layout = context.appLayout;
    final ink = widget.ink;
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
        onFocusChange: widget.onFocusChange,
        onTap: node.isContainer ? widget.onToggle : null,
        child: AppFocusOutline(
          color: ink.key,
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
                          color: ink.control,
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
                      color: ink.key,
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
                      color: node.isContainer ? ink.summary : ink.value,
                    ),
                  ),
                ),
                // The depth-truncation marker is informational only: it has no
                // value to copy and no JSONPath, so it gets no actions menu.
                if (!node.isDepthTruncation)
                  CopyFeedback(
                    source: node,
                    builder: (copy, status) => PopupMenuButton<String>(
                      key: ValueKey('tree_menu_${node.path}'),
                      tooltip: context.l10n.nodeActions,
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
                      child: AppFocusOutline(
                        color: ink.key,
                        child: Semantics(
                          button: true,
                          child: SizedBox.square(
                            dimension: kMinInteractiveDimension,
                            child: Builder(
                              builder: (context) => Icon(
                                status ?? Icons.more_vert,
                                size: layout.iconSize,
                                color:
                                    _hovered ||
                                        status != null ||
                                        Focus.of(context).hasPrimaryFocus
                                    ? ink.control
                                    : ink.menu,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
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
