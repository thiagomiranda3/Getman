// Per-messenger feedback for the whole app. Routine confirmations replace
// one another, important notices wait for undo, and a newer deletion replaces
// the previous undo. Use showAppSnackBarVia after an async gap or dialog.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

/// Pass [routine] for confirmations the user can already see elsewhere.
/// Errors and warnings use the default. Pass both [actionLabel] and [onAction]
/// for a time-sensitive action such as undo. A local [actionOwner] can
/// retire its own action with [dismissAppAction] when its editor closes.
void showAppSnackBar(
  BuildContext context,
  String message, {
  Color? backgroundColor,
  Duration duration = const Duration(seconds: 2),
  String? actionLabel,
  VoidCallback? onAction,
  Object? actionOwner,
  bool routine = false,
}) {
  _showVia(
    ScaffoldMessenger.of(context),
    context,
    message,
    backgroundColor: backgroundColor,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
    actionOwner: actionOwner,
    routine: routine,
  );
}

/// Like [showAppSnackBar] but takes a [ScaffoldMessengerState] captured
/// before a dialog or async operation that can outlive its caller.
/// A [retry] is a failure with a recovery action. It waits for Undo and
/// stays available if interrupted by a deletion.
void showAppSnackBarVia(
  ScaffoldMessengerState messenger,
  String message, {
  Color? backgroundColor,
  Duration duration = const Duration(seconds: 2),
  String? actionLabel,
  VoidCallback? onAction,
  Object? actionOwner,
  int? undoOrder,
  bool retry = false,
  bool routine = false,
}) {
  if (!messenger.mounted) return;
  _showVia(
    messenger,
    messenger.context,
    message,
    backgroundColor: backgroundColor,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
    actionOwner: actionOwner,
    undoOrder: undoOrder,
    retry: retry,
    routine: routine,
  );
}

void _showVia(
  ScaffoldMessengerState messenger,
  BuildContext themeContext,
  String message, {
  required Color? backgroundColor,
  required Duration duration,
  required String? actionLabel,
  required VoidCallback? onAction,
  required bool routine,
  Object? actionOwner,
  int? undoOrder,
  bool retry = false,
}) {
  final lane = _lane(messenger);
  if (!retry &&
      actionLabel != null &&
      onAction != null &&
      !lane.acceptUndo(undoOrder)) {
    return;
  }
  final theme = Theme.of(themeContext);
  final layout = themeContext.appLayout;
  final fill = backgroundColor ?? theme.colorScheme.primary;
  final ink = backgroundColor == null
      ? theme.colorScheme.onPrimary
      : themeContext.appPalette.onColor(fill);
  late final _Notice notice;
  final action = actionLabel != null && onAction != null
      ? SnackBarAction(
          label: actionLabel,
          textColor: ink,
          onPressed: () {
            if (!messenger.mounted ||
                !identical(lane._active, notice) ||
                notice.handled) {
              return;
            }
            notice.handled = true;
            onAction();
          },
        )
      : null;
  // Flutter defaults to persistent for every action, even with a duration.
  // Allow extra time and an explicit close when using accessible navigation.
  final persistent =
      action != null && MediaQuery.accessibleNavigationOf(themeContext);
  final style = TextStyle(
    color: ink,
    fontSize: layout.fontSizeNormal,
    fontWeight: themeContext.appTypography.displayWeight,
  );
  final bar = SnackBar(
    backgroundColor: fill,
    elevation: 0,
    behavior: SnackBarBehavior.floating,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(themeContext.appShape.panelRadius),
      side: BorderSide(color: theme.dividerColor, width: layout.borderThick),
    ),
    content: action == null
        ? Text(message, style: style)
        : _ActionMessage(message, style: style),
    action: action,
    duration: duration,
    persist: persistent,
    showCloseIcon: persistent,
    closeIconColor: ink,
  );
  notice = _Notice(
    bar: bar,
    message: message,
    retry: retry && action != null,
    routine: routine && action == null,
    owner: action == null ? null : actionOwner,
  );
  lane.show(messenger, notice);
}

// SnackBarAction is a sibling of the content. Only intercept Escape while
// this exact snackbar owns focus, before a surrounding dialog's exit guard.
class _ActionMessage extends Text {
  const new(super.data, {required super.style});

  @override
  Widget build(BuildContext context) => _ActionEscape(super.build(context));
}

class _ActionEscape extends StatefulWidget {
  const new(this.child);
  final Widget child;

  @override
  State<_ActionEscape> createState() => _ActionEscapeState();
}

class _ActionEscapeState extends State<_ActionEscape> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_escape);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_escape);
    super.dispose();
  }

  KeyEventResult _escape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus == null || !focus.mounted) return KeyEventResult.ignored;
    final bar = context.findAncestorWidgetOfExactType<SnackBar>();
    if (bar == null ||
        !identical(focus.findAncestorWidgetOfExactType<SnackBar>(), bar)) {
      return KeyEventResult.ignored;
    }
    final messenger = ScaffoldMessenger.of(context);
    final notice = _lanes[messenger]?._active;
    if (notice != null && identical(notice.bar.content, bar.content)) {
      // A deletion during the exit animation must not revive this retry.
      notice.handled = true;
      messenger.hideCurrentSnackBar();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

// ScaffoldMessenger's internal FIFO cannot prioritize a new undo. Keep only
// one bar there. The expando releases this state with its owning messenger.
final _lanes = Expando<_SnackBarLane>();
_SnackBarLane _lane(ScaffoldMessengerState messenger) =>
    _lanes[messenger] ??= _SnackBarLane();

/// For an asynchronous deletion, reserve its position at the user's action.
/// Pass it as undoOrder to showAppSnackBarVia only if the deletion succeeds.
int reserveAppUndo(ScaffoldMessengerState messenger) =>
    ++_lane(messenger)._issued;

class _Notice {
  new({
    required this.bar,
    required this.message,
    required this.retry,
    required this.routine,
    required this.owner,
  });

  final SnackBar bar;
  final String message;
  final bool retry;
  final bool routine;
  final Object? owner;
  bool handled = false;

  bool get undo => bar.action != null && !retry;

  // Two failed restores can have the same localized label but different
  // targets. Only coalesce identical notices without a recovery action.
  Object get queueKey => retry ? this : message;
}

/// Safe during disposal. The next frame may already have replaced the
/// action, in which case it and any queued failures must remain visible.
void dismissAppAction(ScaffoldMessengerState messenger, Object owner) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (messenger.mounted &&
        identical(_lanes[messenger]?._active?.owner, owner)) {
      messenger.removeCurrentSnackBar();
    }
  });
}

class _SnackBarLane {
  int _issued = 0;
  int _shown = 0;

  bool acceptUndo(int? order) {
    final next = order ?? ++_issued;
    if (next <= _shown) return false;
    _shown = next;
    return true;
  }

  _Notice? _active;
  final _waiting = <Object, _Notice>{};

  void show(ScaffoldMessengerState messenger, _Notice next) {
    final current = _active;
    if (current != null) {
      // A failed restore can immediately replace its consumed action.
      // Waiting for the exit animation adds a second transition to Retry.
      final replace = next.undo || (next.retry && current.handled);
      if (next.routine) {
        if (!current.routine || current.message == next.message) return;
      } else if (!current.routine && !replace) {
        if (current.undo || current.queueKey != next.queueKey) {
          _waiting[next.queueKey] = next;
        }
        return;
      }
      if (!current.undo && !current.routine && !current.handled) {
        // An undo interrupted this notice. Show it again afterwards.
        _waiting[current.queueKey] = current;
      }
      messenger.removeCurrentSnackBar();
    }
    _active = next;
    final controller = messenger.showSnackBar(next.bar);
    unawaited(
      controller.closed.then((reason) {
        // A removed bar can finish after its replacement is already active.
        if (!identical(_active?.bar, next.bar)) return;
        _active = null;
        if (!messenger.mounted) return;
        // SnackBarAction hides the messenger's current bar after a tap.
        // If the tap belonged to a replaced action, keep the new one.
        if (reason == SnackBarClosedReason.action && !next.handled) {
          show(messenger, next);
        } else if (_waiting.isNotEmpty) {
          show(messenger, _waiting.remove(_waiting.keys.first)!);
        }
      }),
    );
  }
}
