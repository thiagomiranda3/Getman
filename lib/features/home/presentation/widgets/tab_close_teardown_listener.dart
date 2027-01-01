// Release WebSocket, SSE and MCP sessions when their owner disappears or
// changes protocol. TabsBloc must not depend on the transport blocs.
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_event.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_event.dart';
import 'package:getman/features/tabs/presentation/bloc/graph_editor_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';

/// Track ownership across every panel, including additions after mount.
/// A pending handshake can have no visible session yet. Always retire the
/// old transport, and forget GraphQL indexes only on an actual tab close.
class TabCloseTeardownListener extends StatefulWidget {
  const new({required this.child, super.key});
  final Widget child;

  @override
  State<TabCloseTeardownListener> createState() =>
      _TabCloseTeardownListenerState();
}

class _TabCloseTeardownListenerState extends State<TabCloseTeardownListener> {
  late Map<String, RequestKind> _owners;

  static Map<String, RequestKind> _kinds(TabsState state) => {
    for (final panel in state.panels)
      for (final tab in panel.tabs) tab.tabId: tab.config.kind,
  };

  @override
  void initState() {
    super.initState();
    _owners = _kinds(context.read<TabsBloc>().state);
  }

  // Skip unchanged panel lists. Editing a field or receiving a response
  // needs no map allocation or comparison of request/response contents.
  static bool _ownersMayChange(TabsState before, TabsState after) {
    if (identical(before.panels, after.panels)) return false;
    if (before.panels.length != after.panels.length) return true;
    for (var i = 0; i < before.panels.length; i++) {
      final a = before.panels[i].tabs;
      final b = after.panels[i].tabs;
      if (identical(a, b)) continue;
      if (a.length != b.length) return true;
      for (var j = 0; j < a.length; j++) {
        if (identical(a[j], b[j])) continue;
        if (a[j].tabId != b[j].tabId || a[j].config.kind != b[j].config.kind) {
          return true;
        }
      }
    }
    return false;
  }

  void _update(BuildContext context, TabsState state) {
    final next = _kinds(state);
    final closed = <String>{};
    final realtime = <String>{};
    final mcp = <String>{};
    for (final MapEntry(key: id, value: kind) in _owners.entries) {
      final current = next[id];
      if (current == kind) continue;
      if (current == null) closed.add(id);
      if (current == null || kind == RequestKind.mcp) mcp.add(id);
      if (current == null ||
          kind == RequestKind.webSocket ||
          kind == RequestKind.sse) {
        realtime.add(id);
      }
    }
    _owners = next;
    if (closed.isNotEmpty) context.read<GraphEditorCubit?>()?.forget(closed);
    if (realtime.isNotEmpty) {
      context.read<RealtimeBloc>().add(RealtimeTabsClosed(realtime));
    }
    if (mcp.isNotEmpty) context.read<McpBloc>().add(McpTabsClosed(mcp));
  }

  @override
  Widget build(BuildContext context) => BlocListener<TabsBloc, TabsState>(
    listenWhen: _ownersMayChange,
    listener: _update,
    child: widget.child,
  );
}
