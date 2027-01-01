// The tab strip, compact sheet and panel menu share Flutter's reorder
// gesture and accessible move actions. An old drop can have valid indices
// that point at the wrong rows now.
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';

class WorkspaceReorderableList extends StatefulWidget {
  const new tabs({
    required String this.panelId,
    required this.itemCount,
    required this.itemBuilder,
    this.scrollController,
    this.scrollDirection = Axis.vertical,
    this.padding,
    this.proxyDecorator,
    super.key,
  }) : panels = null;

  const new panels({
    required this.panels,
    required this.itemCount,
    required this.itemBuilder,
    this.proxyDecorator,
    super.key,
  }) : panelId = null,
       scrollController = null,
       scrollDirection = Axis.vertical,
       padding = null;

  final String? panelId;
  final PanelOrder? panels;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final ScrollController? scrollController;
  final Axis scrollDirection;
  final EdgeInsets? padding;
  final ReorderItemProxyDecorator? proxyDecorator;

  @override
  State<WorkspaceReorderableList> createState() =>
      _WorkspaceReorderableListState();
}

enum _Proxy { idle, dragging, dropping }

class _WorkspaceReorderableListState extends State<WorkspaceReorderableList> {
  int _generation = 0;
  int? _pointer;
  _Proxy _proxy = _Proxy.idle;
  WorkspaceOrder? _pressed;

  void _release(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    // A second tap must not clear the first drag's proxy while it animates
    // back into the list. On a return to the same slot the SDK sends no
    // reorder callback. Only the structural order survives in that case.
    if (_proxy == _Proxy.dragging) {
      _proxy = event is PointerCancelEvent ? _Proxy.idle : _Proxy.dropping;
    }
    if (_proxy == _Proxy.idle) _pressed = null;
  }

  WorkspaceOrder? _shownOrder(BuildContext context, TabsBloc tabs) {
    final panelId = widget.panelId;
    if (panelId == null) return widget.panels;
    // The shell rebuilds for membership and order. A pin at the boundary
    // or a restored workspace can preserve every id at its old index.
    final state = tabs.state;
    final panel = state.panels.byId(panelId);
    final shown = panel == null ? null : TabOrder.capture(state, panel);
    context.select<TabsBloc, Record>((bloc) {
      final next = bloc.state;
      return (next.openings, next.isLoading, shown?.sameBoundary(next.tabs));
    });
    return shown;
  }

  @override
  Widget build(BuildContext context) {
    final tabs = context.read<TabsBloc>();
    final shown = _shownOrder(context, tabs);
    // A native reorder proxy still owns the original child's global key.
    // Replace only the interrupted list, before new rows can steal that key.
    if (_pressed?.matches(tabs.state) == false) {
      _generation++;
      _proxy = _Proxy.idle;
      _pointer = null;
      _pressed = null;
    }
    return Listener(
      onPointerDown: (event) {
        if (event.buttons != kPrimaryButton || _pointer != null) return;
        _pointer = event.pointer;
        _pressed ??= shown;
      },
      onPointerCancel: _release,
      onPointerUp: _release,
      child: ReorderableListView.builder(
        key: ValueKey(_generation),
        shrinkWrap: widget.panelId == null,
        scrollController: widget.scrollController,
        scrollDirection: widget.scrollDirection,
        padding: widget.padding,
        itemCount: widget.itemCount,
        itemBuilder: widget.itemBuilder,
        proxyDecorator: widget.proxyDecorator,
        buildDefaultDragHandles: false,
        onReorderStart: (_) => _proxy = _Proxy.dragging,
        onReorderItem: (from, to) {
          // Assistive move actions have no preceding pointer gesture.
          final order = _pressed ?? shown;
          _proxy = _Proxy.idle;
          if (_pointer == null) _pressed = null;
          if (!mounted ||
              tabs.isClosed ||
              order == null ||
              !order.matches(tabs.state)) {
            return;
          }
          tabs.add(order.move(from, to));
        },
      ),
    );
  }
}
