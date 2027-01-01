// Shared CONNECT, CANCEL and DISCONNECT control for WebSocket, SSE and MCP.
// A pending gesture belongs to one tab, transport and action. Retire it when
// that target changes, while preserving keyboard focus and semantic actions.
import 'package:flutter/services.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class ConnectionActionButton extends StatefulWidget {
  const new({
    required this.buttonKey,
    required this.target,
    required this.label,
    required this.canStop,
    required this.isNarrow,
    required this.onPressed,
    super.key,
  });

  final Key buttonKey;
  final Object target;
  final String label;
  final bool canStop;
  final bool isNarrow;
  final VoidCallback? onPressed;

  @override
  State<ConnectionActionButton> createState() => _ConnectionActionButtonState();
}

class _ConnectionActionButtonState extends State<ConnectionActionButton> {
  final _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final layout = context.appLayout;
    return Focus(
      // InkWell normally invokes the latest callback on pointer release.
      // A stop gesture must never become a fresh CONNECT.
      key: ValueKey(widget.target),
      canRequestFocus: false,
      includeSemantics: false,
      onKeyEvent: (_, event) {
        if (event is! KeyRepeatEvent) return KeyEventResult.ignored;
        return switch (event.logicalKey) {
          LogicalKeyboardKey.enter ||
          LogicalKeyboardKey.numpadEnter ||
          LogicalKeyboardKey.space => KeyEventResult.handled,
          _ => KeyEventResult.ignored,
        };
      },
      child: context.appDecoration.wrapInteractive(
        child: ElevatedButton(
          key: widget.buttonKey,
          focusNode: _focusNode,
          onPressed: widget.onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: widget.canStop ? colors.error : null,
            foregroundColor: widget.canStop ? colors.onError : null,
            padding: EdgeInsets.symmetric(
              horizontal: widget.isNarrow
                  ? layout.controlSpacing
                  : layout.buttonPaddingHorizontal,
              vertical: layout.inputPaddingVertical,
            ),
            visualDensity: VisualDensity.standard,
            minimumSize: Size(0, layout.controlHeight),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              fontSize: layout.fontSizeTitle,
              fontWeight: context.appTypography.displayWeight,
            ),
          ),
        ),
      ),
    );
  }
}
