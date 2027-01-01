// Keeps a capped LRU set of live RequestView instances alive in a Stack so
// switching tabs doesn't rebuild the editor tree from scratch; see class doc
// below for the reconciliation algorithm and per-tab focus-scope handling.

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/splitter.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/screens/request_view.dart';
import 'package:getman/features/tabs/presentation/widgets/request_rows.dart';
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
///  3. Memory pressure can evict inactive editors without edits or work.
///  4. The oldest non-active tab is evicted when the live set exceeds the cap.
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
  new({
    required List<HttpRequestTabEntity> tabs,
    required this.activeIndex,
    super.key,
    this.childBuilder,
    this.splitLeftId,
    this.splitRightId,
    this.onActivate,
    this.tabSplitRatio = 0.5,
    this.onSplitResize,
  }) : tabIds = [for (final tab in tabs) tab.tabId];

  // Only IDs outlive a layout change. A tab snapshot also owns its payload.
  final List<String> tabIds;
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
      tabIds.isEmpty ? null : tabIds[activeIndex.clamp(0, tabIds.length - 1)];

  @override
  State<TabContentStack> createState() => _TabContentStackState();
}

class _TabContentStackState extends State<TabContentStack>
    with WidgetsBindingObserver {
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

  // Undo and Redo belong to the mounted inputs. Remember only a number,
  // never a request or its responses, to detect edits since first mount.
  final _mountedRevision = <String, int>{};
  bool _trimRequested = false;

  // A pane can be narrower than the window, even without split view.
  final _sizes = <String, ({Size pane, Size screen})>{};

  Widget _view(String id) {
    final custom = widget.childBuilder;
    if (custom != null) return custom(id);
    final independent = id == widget.splitRightId;
    final cached = _views[id];
    if (cached != null && cached.independentSections == independent) {
      return cached;
    }
    if (cached == null) {
      final tab = context.read<TabsBloc>().state.tabs.byId(id);
      if (tab != null) _mountedRevision[id] = tab.requestRevision;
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
    WidgetsBinding.instance.addObserver(this);
    _focusAfterLayout();
  }

  @override
  void didHaveMemoryPressure() {
    // Reconcile with the incoming selection, including a switch or split
    // already dispatched but not painted yet. Coalesce repeated signals.
    if (!mounted || _trimRequested || _liveIds.isEmpty) return;
    setState(() => _trimRequested = true);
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
        !widget.tabIds.contains(oldId) &&
        previous.tabIds.contains(target);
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
    WidgetsBinding.instance.removeObserver(this);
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
    _mountedRevision.remove(id);
    _sizes.remove(id);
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

  bool _canRelease(String id) {
    if (widget.childBuilder != null) return true;
    final tab = context.read<TabsBloc>().state.tabs.byId(id);
    if (tab == null || tab.requestRevision != _mountedRevision[id]) {
      return false;
    }
    // A running request needs its completion listener. An OAuth editor
    // can own a live token request and a session composer has its own Undo.
    return !tab.isSending &&
        tab.config.auth['type'] != AuthType.oauth2.wire &&
        tab.config.kind == RequestKind.http;
  }

  /// Runs full reconciliation and returns the current active tab id, or null
  /// when `widget.tabIds` is empty.
  ///
  /// Called once per `build` invocation (synchronous, no setState). Evicted
  /// [FocusScopeNode]s are collected for deferred disposal via a post-frame
  /// callback.
  String? _reconcile() {
    final trim = _trimRequested;
    _trimRequested = false;
    final currentIds = widget.tabIds.toSet();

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

    bool hidden(String id) =>
        id != activeId && id != widget.splitLeftId && id != widget.splitRightId;
    if (trim) {
      _liveIds
          .where((id) => hidden(id) && _canRelease(id))
          .toList()
          .forEach(_evict);
    }

    // 4. Evict the LRU non-active tab when over the cap.
    while (_liveIds.length > kMaxLiveTabViews) {
      // Find the non-active id with the smallest last-use timestamp.
      String? lruId;
      var lruStamp = _useCounter + 1;
      for (final id in _liveIds) {
        if (!hidden(id)) continue;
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
    return NotificationListener<RequestRowsEdited>(
      onNotification: (edit) {
        // An unchanged model cannot prove it is safe to lose local input.
        _mountedRevision.remove(edit.tabId);
        return true;
      },
      child: _layout(activeId),
    );
  }

  Widget _layout(String activeId) {
    // Use Stack + Offstage rather than IndexedStack. IndexedStack wraps
    // children in anonymous Offstage nodes internally, so Flutter cannot match
    // keyed children across rebuilds when the children list changes — the
    // entire set gets disposed and remounted. With an explicit Stack whose
    // direct children carry the ValueKey, Flutter's element reconciliation
    // matches by key and keeps existing subtrees alive across evictions and
    // list reorders.
    // Offstage suppresses paint and hit testing. Reuse each hidden pane's
    // geometry until reveal so resizing only lays out the visible editors.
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

            Widget page(String id) {
              final shown = visible(id);
              final pane = Size(widthFor(id), constraints.maxHeight);
              final screen = split ? pane : media.size;
              var last = _sizes[id];
              // Crossing the phone breakpoint replaces the panel that follows
              // a completed send. Keep that listener active even offstage.
              if (shown ||
                  last == null ||
                  (last.screen.width <= kPhoneMax) !=
                      (screen.width <= kPhoneMax)) {
                last = (pane: pane, screen: screen);
                _sizes[id] = last;
              }
              return Offstage(
                key: ValueKey('offstage_$id'),
                offstage: !shown,
                // A tight SizedBox under Align is still clamped by a shrinking
                // parent. OverflowBox can hold the last offstage constraints.
                child: OverflowBox(
                  alignment: id == right
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  minWidth: last.pane.width,
                  maxWidth: last.pane.width,
                  minHeight: last.pane.height,
                  maxHeight: last.pane.height,
                  child: MediaQuery(
                    data: last.screen == media.size
                        ? media
                        : media.copyWith(size: last.screen),
                    child: Listener(
                      onPointerDown: (_) => activate(id),
                      child: ExcludeFocus(
                        excluding: !shown,
                        child: FocusScope(
                          node: _scopeFor(id),
                          onFocusChange: (focused) {
                            if (focused) activate(id);
                          },
                          child: TickerMode(enabled: shown, child: views[id]!),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }

            return Stack(
              fit: StackFit.expand,
              children: [
                for (final id in _liveIds) page(id),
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
