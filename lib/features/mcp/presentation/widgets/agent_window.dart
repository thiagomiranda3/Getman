// Full-session fallback for controls that have no typed MCP command.
// Capture only Getman's Flutter surface. Never inject OS input or use the
// system clipboard to enter text. The session management dialog is private.
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/mcp/domain/agent_commands.dart';
import 'package:getman/features/mcp/domain/agent_edits.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_cursor.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_semantics.dart';
import 'package:re_editor/re_editor.dart';

final GlobalKey agentShellKey = GlobalKey(debugLabel: 'MCP editor');
final GlobalKey agentSurfaceKey = GlobalKey(debugLabel: 'MCP window');
final GlobalKey agentDialogKey = GlobalKey(debugLabel: 'MCP session');
int _nextPointer = 1000000000;

Future<AgentJson> operateWindow(
  AgentCommand command,
  AgentJson args,
  bool Function() active,
) async {
  bool available() => active() && agentDialogKey.currentContext == null;
  if (!available()) return {'error': 'Close the MCP session dialog first'};
  if (command == AgentCommand.ui) {
    agentCursorKey.currentState?.enableSemantics();
  }
  final binding = WidgetsBinding.instance;
  await binding.endOfFrame.timeout(const Duration(seconds: 3));
  if (!available()) return {'error': 'Window unavailable'};
  final surface = agentSurfaceKey.currentContext?.findRenderObject();
  if (surface is! RenderRepaintBoundary ||
      !surface.attached ||
      !surface.hasSize) {
    return {'error': 'Window unavailable'};
  }
  switch (command) {
    case AgentCommand.ui:
      return useSemantics(
        surface,
        args,
        View.of(agentSurfaceKey.currentContext!).devicePixelRatio,
      );
    case AgentCommand.screen:
      final image = await surface.toImage();
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null || !available()) {
          return {'error': 'Capture unavailable'};
        }
        return {
          'width': image.width,
          'height': image.height,
          'png': base64Encode(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          ),
        };
      } finally {
        image.dispose();
      }
    case AgentCommand.pointer:
      await _pointer(surface, args, available);
    case AgentCommand.type:
      _type(args.string('text')!, replace: args['replace'] == true);
    case AgentCommand.key:
      _key(args.require('action'));
    // This helper handles just the window commands.
    // ignore: no_default_cases
    default:
      throw const FormatException('Unknown window action');
  }
  return {'dispatched': true};
}

void _type(String text, {required bool replace}) {
  final ctx = FocusManager.instance.primaryFocus?.context;
  final editor = ctx?.findAncestorStateOfType<EditableTextState>();
  if (editor != null && !editor.widget.readOnly) {
    final old = editor.widget.controller.value;
    final selection = replace || !old.selection.isValid
        ? TextSelection(baseOffset: 0, extentOffset: old.text.length)
        : old.selection;
    final change = old.replaced(selection, text);
    editor.userUpdateTextEditingValue(
      change.copyWith(
        selection: TextSelection.collapsed(
          offset: selection.start + text.length,
        ),
        composing: TextRange.empty,
      ),
      SelectionChangedCause.keyboard,
    );
    return;
  }
  final code = ctx?.findAncestorWidgetOfExactType<CodeEditor>();
  final controller = code?.controller;
  if (controller == null || code?.readOnly == true) {
    throw const FormatException('Focus an editable field first');
  }
  if (replace) {
    controller.text = text;
  } else {
    controller.replaceSelection(text);
  }
}

void _key(String key) {
  const keys = {
    'enter': (LogicalKeyboardKey.enter, PhysicalKeyboardKey.enter),
    'escape': (LogicalKeyboardKey.escape, PhysicalKeyboardKey.escape),
    'tab': (LogicalKeyboardKey.tab, PhysicalKeyboardKey.tab),
    'up': (LogicalKeyboardKey.arrowUp, PhysicalKeyboardKey.arrowUp),
    'down': (LogicalKeyboardKey.arrowDown, PhysicalKeyboardKey.arrowDown),
    'left': (LogicalKeyboardKey.arrowLeft, PhysicalKeyboardKey.arrowLeft),
    'right': (LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight),
    'backspace': (LogicalKeyboardKey.backspace, PhysicalKeyboardKey.backspace),
    'space': (LogicalKeyboardKey.space, PhysicalKeyboardKey.space),
  };
  final (logical, physical) = keys[key]!;
  final keyboard = HardwareKeyboard.instance;
  if (keyboard.physicalKeysPressed.isNotEmpty) {
    throw const FormatException('Release keyboard keys first');
  }
  final time = WidgetsBinding.instance.currentSystemFrameTimeStamp;
  final focus = FocusManager.instance.primaryFocus;
  if (focus == null) throw const FormatException('No active editor');
  for (final event in <KeyEvent>[
    KeyDownEvent(physicalKey: physical, logicalKey: logical, timeStamp: time),
    KeyUpEvent(physicalKey: physical, logicalKey: logical, timeStamp: time),
  ]) {
    for (final node in [focus, ...focus.ancestors]) {
      final result = node.onKeyEvent?.call(node, event);
      if (result != null && result != KeyEventResult.ignored) break;
    }
  }
}

Future<void> _pointer(
  RenderRepaintBoundary surface,
  AgentJson args,
  bool Function() available,
) async {
  double number(String key) =>
      (args[key] as num?)?.toDouble() ??
      (throw FormatException('Missing $key'));
  Offset point(String x, String y) {
    final p = Offset(number(x), number(y));
    if (!surface.size.contains(p)) {
      throw const FormatException('Outside window');
    }
    return surface.localToGlobal(p);
  }

  final action = args.require('action');
  final start = point('x', 'y');
  agentCursorKey.currentState?.mark(start);
  final end = action == 'drag' ? point('endX', 'endY') : start;
  final send = GestureBinding.instance.handlePointerEvent;
  final pointer = _nextPointer++;
  const kind = PointerDeviceKind.mouse;
  const device = -555;
  final time = Stopwatch()..start();
  final buttons = action == 'right'
      ? kSecondaryMouseButton
      : kPrimaryMouseButton;
  send(PointerHoverEvent(position: start, kind: kind, device: device));
  if (action == 'hover') return;
  if (action == 'scroll') {
    send(
      PointerScrollEvent(
        position: start,
        device: device,
        scrollDelta: Offset(0, number('deltaY')),
      ),
    );
    return;
  }
  send(
    PointerDownEvent(
      pointer: pointer,
      position: start,
      kind: kind,
      device: device,
      buttons: buttons,
      timeStamp: time.elapsed,
    ),
  );
  var last = start;
  if (action == 'drag') {
    for (var i = 1; i <= 16; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
      if (!available() || !surface.attached) {
        send(
          PointerCancelEvent(
            pointer: pointer,
            kind: kind,
            device: device,
            position: last,
          ),
        );
        return;
      }
      final next = Offset.lerp(start, end, i / 16)!;
      send(
        PointerMoveEvent(
          pointer: pointer,
          kind: kind,
          device: device,
          buttons: buttons,
          position: next,
          delta: next - last,
          timeStamp: time.elapsed,
        ),
      );
      agentCursorKey.currentState?.mark(next);
      last = next;
    }
  }
  send(
    PointerUpEvent(
      pointer: pointer,
      position: last,
      kind: kind,
      device: device,
      timeStamp: time.elapsed,
    ),
  );
}
