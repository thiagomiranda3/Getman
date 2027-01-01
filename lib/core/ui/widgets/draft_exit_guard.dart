// Confirm an implicit exit from a changed dialog. SAVE and explicit CANCEL
// still pop directly. Read the draft only on exit, never on every keystroke.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/l10n/l10n.dart';

class DraftExitGuard extends StatefulWidget {
  const new({
    required this.hasChanges,
    required this.child,
    this.isComposing,
    super.key,
  });

  final bool Function() hasChanges;
  final bool Function()? isComposing;
  final Widget child;

  @override
  State<DraftExitGuard> createState() => _DraftExitGuardState();
}

class _DraftExitGuardState extends State<DraftExitGuard> {
  bool _confirming = false;

  Future<void> _requestExit() async {
    if (!mounted || _confirming || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (!widget.hasChanges()) {
      dismissCurrentDialog(context);
      return;
    }
    _confirming = true;
    final s = context.l10n;
    try {
      await ConfirmDialog.show(
        context,
        title: s.unsaved,
        message: s.discardDraftQuestion,
        cancelLabel: s.keepEditing,
        confirmLabel: s.discard,
        focusCancel: true,
        onConfirm: () => dismissCurrentDialog(context),
      );
    } finally {
      _confirming = false;
    }
  }

  // Inner shortcuts (Find, completion) get first refusal. A dialog's
  // Scaffold can shadow Flutter's route-level DismissIntent.
  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    final input = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<EditableText>();
    if (input?.controller.value.composing.isCollapsed == false ||
        widget.isComposing?.call() == true) {
      return KeyEventResult.skipRemainingHandlers;
    }
    if (event is KeyDownEvent) unawaited(_requestExit());
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_requestExit());
    },
    child: Focus(
      canRequestFocus: false,
      includeSemantics: false,
      onKeyEvent: _onKey,
      child: widget.child,
    ),
  );
}
