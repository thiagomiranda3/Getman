// Keeps a capped LRU set of live RequestView instances alive in a Stack so
// switching tabs doesn't rebuild the editor tree from scratch; see class doc
// below for the reconciliation algorithm and per-tab focus-scope handling.

import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/splitter.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/screens/request_view.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart'
    as re_editor
    show CodeLineEditingController;

/// Maximum number of live [RequestView] instances kept in memory.
/// Each live view holds two [re_editor.CodeLineEditingController]s and their
/// render state. Values beyond this cap are evicted with LRU policy.
const int kMaxLiveTabViews = 5;

/// Keeps up to [kMaxLiveTabViews] [RequestView]s alive in a [Stack]/[Offstage]
/// so that switching tabs does not rebuild the editor tree from scratch.
///
/// Reconciliation runs synchronously on every `build` call:
///  1. Ids belonging to closed tabs are evicted.
///  2. The active tab is added to the live set when not already present.
///  3. The oldest non-active tab is evicted when the live set exceeds the cap.
///
/// A [FocusScopeNode] is created per live id so that switching back to a tab
/// restores focus to the same descendant widget that last had it. A
/// post-frame callback requests focus into the selected scope on navigation,
/// keeping keyboard shortcuts wired inside [RequestView]
/// (SaveRequestIntent, BeautifyJsonIntent) reachable without relying on
/// autofocus from a fresh mount.
///
/// [childBuilder] is exposed for testing — production code leaves it null so
/// the default [RequestView] builder is used.
class TabContentStack extends StatefulWidget {
  const new({
    required this.tabs,
    required this.activeIndex,
    super.key,
    this.childBuilder,
    this.splitLeftId,
    this.splitRightId,
    this.onActivate,
    this.tabSplitRatio = 0.5,
    this.onSplitResize,
  });
  final List<HttpRequestTabEntity> tabs;
  final int activeIndex;
  final double tabSplitRatio;
  final ValueChanged<double>? onSplitResize;
  final String? splitLeftId;
  final String? splitRightId;
  final ValueChanged<String>? onActivate;

  /// Overrides the child builder. Provide a lightweight stand-in in tests to
  /// avoid setting up the full BLoC/provider tree that [RequestView] needs.
  final Widget Function(String tabId)? childBuilder;

  String? get _activeId =>
      tabs.isEmpty ? null : tabs[activeIndex.clamp(0, tabs.length - 1)].tabId;

  @override
  State<TabContentStack> createState() => _TabContentStackState();
}

class _TabContentStackState extends State<TabContentStack> {
  /// Ordered list of ids that currently have a live child widget.
  /// Append-only (except evictions/removals) so that stable keys survive
  /// position shifts.
  final List<String> _liveIds = [];

  /// Monotonic counter used to assign LRU timestamps.
  int _useCounter = 0;

  /// Last-use timestamp per live id.
  final Map<String, int> _lastUsed = {};

  /// One FocusScopeNode per live id, created on first use. Nodes are disposed
  /// in a post-frame callback after eviction (not inline during build) so that
  /// the framework can cleanly detach them before disposal.
  final Map<String, FocusScopeNode> _scopeNodes = {};

  /// Nodes collected during [_reconcile] that need deferred disposal, keyed by
  /// the tab id they were evicted from. Keying by id lets [_scopeFor] recover
  /// the same node when the same id is re-added before the post-frame flush
  /// (e.g. a tab closed and reopened within the same frame).
  final Map<String, FocusScopeNode> _pendingDispose = {};

  // The actual editors subscribe to their own tab. Reuse their widget
  // instances when a sibling opens, closes or moves, up to the live LRU cap.
  final _views = <String, RequestView>{};

  Widget _view(String id) {
    final custom = widget.childBuilder;
    if (custom != null) return custom(id);
    final independent = id == widget.splitRightId;
    final cached = _views[id];
    if (cached != null && cached.independentSections == independent) {
      return cached;
    }
    return _views[id] = RequestView(
      key: ValueKey('view_$id'),
      tabId: id,
      independentSections: independent,
    );
  }

  final _drag = ValueNotifier<double?>(null);

  @override
  void initState() {
    super.initState();
    _focusAfterLayout();
  }

  @override
  void didUpdateWidget(TabContentStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.splitLeftId != widget.splitLeftId ||
        oldWidget.splitRightId != widget.splitRightId) {
      _drag.value = null;
    }
    _focusAfterLayout(oldWidget);
  }

  void _focusAfterLayout([TabContentStack? previous]) {
    final target = widget._activeId;
    final oldId = previous?._activeId;
    if (target == null || target == oldId) return;
    // If a sibling replaces a closed tab, leave the workspace's focused
    // child alone when it survives the frame. A deliberate tab or panel
    // switch still transfers focus to the selected editor.
    final replacement =
        previous != null &&
        oldId != null &&
        !identical(previous.tabs, widget.tabs) &&
        widget.tabs.byId(oldId) == null &&
        previous.tabs.byId(target) != null;
    final retained = replacement
        ? FocusScope.of(context, createDependency: false).focusedChild
        : null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          widget._activeId != target ||
          retained?.context?.mounted == true) {
        return;
      }
      // A route or search overlay can own the keyboard. Remember which
      // editor to resume when the workspace regains focus in that case.
      final scope = _scopeNodes[target];
      if (scope == null) return;
      final workspace = FocusScope.of(context, createDependency: false);
      if (!workspace.hasFocus &&
          FocusManager.instance.primaryFocus?.context?.mounted == true) {
        workspace.setFirstFocus(scope);
      } else {
        scope.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _drag.dispose();
    for (final node in _scopeNodes.values) {
      node.dispose();
    }
    for (final node in _pendingDispose.values) {
      node.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Reconciliation helpers
  // ---------------------------------------------------------------------------

  /// Returns a [FocusScopeNode] for [id], creating one if this is the first
  /// time this id is seen. If the id was recently evicted but the post-frame
  /// flush has not yet run, the pending node is recovered to avoid creating a
  /// duplicate that would leak its predecessor.
  FocusScopeNode _scopeFor(String id) {
    final pending = _pendingDispose.remove(id);
    if (pending != null) {
      _scopeNodes[id] = pending;
      return pending;
    }
    return _scopeNodes.putIfAbsent(id, FocusScopeNode.new);
  }

  /// Removes bookkeeping for [id] and queues its [FocusScopeNode] for deferred
  /// disposal (via a post-frame callback) so we never dispose a node while it
  /// is still referenced by a [FocusScope] widget in the current frame.
  void _evict(String id) {
    _liveIds.remove(id);
    _lastUsed.remove(id);
    _views.remove(id);
    final node = _scopeNodes.remove(id);
    if (node != null) {
      _pendingDispose[id] = node;
    }
  }

  /// Disposes all nodes that were queued by [_evict] since the last flush.
  void _flushPendingDispose() {
    for (final node in _pendingDispose.values) {
      node.dispose();
    }
    _pendingDispose.clear();
  }

  /// Runs full reconciliation and returns the current active tab id, or null
  /// when `widget.tabs` is empty.
  ///
  /// Called once per `build` invocation (synchronous, no setState). Evicted
  /// [FocusScopeNode]s are collected for deferred disposal via a post-frame
  /// callback.
  String? _reconcile() {
    final currentIds = {for (final t in widget.tabs) t.tabId};

    // 1. Remove ids of closed tabs. Materialize with toList() first so _evict
    // can mutate _liveIds without a concurrent-modification error.
    _liveIds.where((id) => !currentIds.contains(id)).toList().forEach(_evict);

    final activeId = widget._activeId;
    if (activeId == null) return null;

    // 2. Add the active id to the live set if it is not already present.
    if (!_liveIds.contains(activeId)) {
      _liveIds.add(activeId);
    }

    for (final id in [widget.splitLeftId, widget.splitRightId]) {
      if (id == null || !currentIds.contains(id)) continue;
      if (!_liveIds.contains(id)) _liveIds.add(id);
      _lastUsed[id] = ++_useCounter;
    }

    // 3. Stamp the active id as most-recently used.
    _lastUsed[activeId] = ++_useCounter;

    // 4. Evict the LRU non-active tab when over the cap.
    while (_liveIds.length > kMaxLiveTabViews) {
      // Find the non-active id with the smallest last-use timestamp.
      String? lruId;
      var lruStamp = _useCounter + 1;
      for (final id in _liveIds) {
        if (id == activeId ||
            id == widget.splitLeftId ||
            id == widget.splitRightId) {
          continue;
        }
        final stamp = _lastUsed[id] ?? 0;
        if (stamp < lruStamp) {
          lruStamp = stamp;
          lruId = id;
        }
      }
      if (lruId == null) break; // Shouldn't happen, but don't loop forever.
      _evict(lruId);
    }

    return activeId;
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final activeId = _reconcile();

    if (_pendingDispose.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _flushPendingDispose();
      });
    }

    if (activeId == null) return const SizedBox.shrink();
    return _layout(activeId);
  }

  Widget _layout(String activeId) {
    // Use Stack + Offstage rather than IndexedStack. IndexedStack wraps
    // children in anonymous Offstage nodes internally, so Flutter cannot match
    // keyed children across rebuilds when the children list changes — the
    // entire set gets disposed and remounted. With an explicit Stack whose
    // direct children carry the ValueKey, Flutter's element reconciliation
    // matches by key and keeps existing subtrees alive across evictions and
    // list reorders.
    // Offstage children skip paint and hit-testing but still participate in
    // ancestor relayout — every resize or splitter drag lays out all live views
    // (up to kMaxLiveTabViews). This is an intentional trade-off; the cap keeps
    // the cost bounded.
    return LayoutBuilder(
      builder: (context, constraints) {
        final left = widget.splitLeftId;
        final right = widget.splitRightId;
        final split =
            left != null && right != null && constraints.maxWidth > kPhoneMax;
        bool visible(String id) =>
            id == activeId || (split && (id == left || id == right));
        void activate(String id) {
          if (split && visible(id) && id != activeId) {
            widget.onActivate?.call(id);
          }
        }

        final media = MediaQuery.of(context);
        final handle = split ? context.appLayout.splitterThickness : 0.0;
        final available = constraints.maxWidth - handle;
        // Keep the compact editor usable even when the window shrinks.
        final minWidth = (kPhoneMax - handle) / 2;
        final minRatio = split ? minWidth / available : 0.0;
        final views = {for (final id in _liveIds) id: _view(id)};
        return ValueListenableBuilder<double?>(
          valueListenable: _drag,
          builder: (context, local, _) {
            double clamp(double value) => value.clamp(minRatio, 1 - minRatio);
            final ratio = clamp(local ?? widget.tabSplitRatio);
            final leftWidth = available * ratio;
            double widthFor(String id) => !split
                ? available
                : id == right
                ? available - leftWidth
                : leftWidth;
            return Stack(
              fit: StackFit.expand,
              children: [
                for (final id in _liveIds)
                  Offstage(
                    key: ValueKey('offstage_$id'),
                    offstage: !visible(id),
                    child: Align(
                      alignment: id == right
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: SizedBox(
                        width: widthFor(id),
                        height: constraints.maxHeight,
                        child: MediaQuery(
                          data: split
                              ? media.copyWith(
                                  size: Size(
                                    widthFor(id),
                                    constraints.maxHeight,
                                  ),
                                )
                              : media,
                          child: Listener(
                            onPointerDown: (_) => activate(id),
                            child: ExcludeFocus(
                              excluding: !visible(id),
                              child: FocusScope(
                                node: _scopeFor(id),
                                onFocusChange: (focused) {
                                  if (focused) activate(id);
                                },
                                child: TickerMode(
                                  enabled: visible(id),
                                  child: views[id]!,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (split)
                  Positioned(
                    left: leftWidth,
                    top: 0,
                    bottom: 0,
                    width: handle,
                    child: _SplitHandle(
                      ratio: ratio,
                      available: available,
                      minRatio: minRatio,
                      drag: _drag,
                      onCommit: widget.onSplitResize,
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

class _SplitHandle extends StatelessWidget {
  const new({
    required this.ratio,
    required this.available,
    required this.minRatio,
    required this.drag,
    required this.onCommit,
  });
  final double ratio;
  final double available;
  final double minRatio;
  final ValueNotifier<double?> drag;
  final ValueChanged<double>? onCommit;
  double clamp(double value) => value.clamp(minRatio, 1 - minRatio);
  @override
  Widget build(BuildContext context) {
    String percent(double value) => '${(value * 100).round()}%';
    final larger = clamp(ratio + 0.05);
    final smaller = clamp(ratio - 0.05);
    void commit(double value) {
      drag.value = null;
      onCommit?.call(value);
    }

    void resize(double delta) {
      drag.value = clamp((drag.value ?? ratio) + delta / available);
    }

    return Semantics(
      label: context.l10n.resizeSplit,
      value: percent(ratio),
      increasedValue: percent(larger),
      decreasedValue: percent(smaller),
      onTap: () => commit(0.5),
      onIncrease: () => commit(larger),
      onDecrease: () => commit(smaller),
      child: Tooltip(
        message: context.l10n.resizeSplit,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const VerticalDivider(),
            Splitter(
              key: const ValueKey('tab_splitter'),
              isVertical: false,
              onUpdate: resize,
              onCancel: () => drag.value = null,
              onEnd: () {
                final value = drag.value;
                if (value != null) commit(value);
              },
              onDoubleTap: () => commit(0.5),
            ),
          ],
        ),
      ),
    );
  }
}
