// Local pointer overlay, outside the captured window and pointer hit tests.
// Active only while sharing. Window semantics are enabled lazily per session.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/features/collections/presentation/widgets/collection_node_row.dart';
import 'package:getman/features/home/presentation/widgets/request_tab_chip.dart';
import 'package:getman/features/mcp/presentation/bloc/agent_server_cubit.dart';

final GlobalKey<AgentCursorState> agentCursorKey =
    GlobalKey<AgentCursorState>();

class AgentCursor extends StatefulWidget {
  const AgentCursor({super.key});
  @override
  AgentCursorState createState() => AgentCursorState();
}

class AgentCursorState extends State<AgentCursor> {
  Offset? _point;
  Timer? _timer;
  SemanticsHandle? _semantics;
  void enableSemantics() =>
      _semantics ??= SemanticsBinding.instance.ensureSemantics();
  void mark(Offset position) {
    _timer?.cancel();
    setState(() => _point = position);
    _timer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _point = null);
    });
  }

  void _end() {
    _timer?.cancel();
    _semantics?.dispose();
    _semantics = null;
    _point = null;
  }

  @override
  void dispose() {
    _end();
    super.dispose();
  }

  void _locate(String target) {
    final root = context.findAncestorWidgetOfExactType<Stack>();
    if (root == null) return;
    Offset? result;
    void visit(Element e) {
      if (result != null ||
          e.widget is Offstage && (e.widget as Offstage).offstage) {
        return;
      }
      final w = e.widget;
      if (w is RequestTabChip && w.tabId == target ||
          w is CollectionNodeRow && w.node.id == target) {
        final box = e.findRenderObject();
        if (box is RenderBox && box.attached && box.hasSize) {
          final point = box.localToGlobal(box.size.center(Offset.zero));
          if (point.isFinite && MediaQuery.sizeOf(context).contains(point)) {
            result = point;
          }
        }
      } else {
        e.visitChildElements(visit);
      }
    }

    context.visitAncestorElements((e) {
      if (e.widget != root) return true;
      e.visitChildElements(visit);
      return false;
    });
    if (result != null) mark(result!);
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<AgentServerCubit, AgentServerState>(
        listenWhen: (a, b) => a.tick != b.tick || a.running != b.running,
        listener: (_, state) {
          if (!state.running) {
            setState(_end);
            return;
          }
          if (state.target case final id?) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && context.read<AgentServerCubit>().state == state) {
                _locate(id);
              }
            });
          }
        },
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: Stack(
              children: [
                if (_point case final point?)
                  Positioned(
                    left: point.dx,
                    top: point.dy,
                    child: Material(
                      type: MaterialType.circle,
                      color: Theme.of(context).colorScheme.primary,
                      child: Padding(
                        padding: EdgeInsets.all(context.appLayout.tabSpacing),
                        child: Icon(
                          Icons.smart_toy_outlined,
                          size: context.appLayout.iconSize,
                          color: Theme.of(context).colorScheme.onPrimary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}
