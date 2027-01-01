// Per-messenger feedback for the whole app. Routine confirmations replace
// one another, important notices wait for undo, and a newer deletion replaces
// the previous undo. Use showAppSnackBarVia after an async gap or dialog.
import 'dart:async';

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
void showAppSnackBarVia(
  ScaffoldMessengerState messenger,
  String message, {
  Color? backgroundColor,
  Duration duration = const Duration(seconds: 2),
  String? actionLabel,
  VoidCallback? onAction,
  Object? actionOwner,
  int? undoOrder,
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
}) {
  final lane = _lane(messenger);
  if (actionLabel != null && onAction != null && !lane.acceptUndo(undoOrder)) {
    return;
  }
  final theme = Theme.of(themeContext);
  final layout = themeContext.appLayout;
  final fill = backgroundColor ?? theme.colorScheme.primary;
  final ink = backgroundColor == null
      ? theme.colorScheme.onPrimary
      : themeContext.appPalette.onColor(fill);
  final action = actionLabel != null && onAction != null
      ? SnackBarAction(label: actionLabel, textColor: ink, onPressed: onAction)
      : null;
  // Flutter defaults to persistent for every action, even with a duration.
  // Allow extra time and an explicit close when using accessible navigation.
  final persistent =
      action != null && MediaQuery.accessibleNavigationOf(themeContext);
  final bar = SnackBar(
    backgroundColor: fill,
    elevation: 0,
    behavior: SnackBarBehavior.floating,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(themeContext.appShape.panelRadius),
      side: BorderSide(color: theme.dividerColor, width: layout.borderThick),
    ),
    content: Text(
      message,
      style: TextStyle(
        color: ink,
        fontSize: layout.fontSizeNormal,
        fontWeight: themeContext.appTypography.displayWeight,
      ),
    ),
    action: action,
    duration: duration,
    persist: persistent,
    showCloseIcon: persistent,
    closeIconColor: ink,
  );
  lane.show(messenger, (
    bar: bar,
    message: message,
    routine: routine && action == null,
    owner: action == null ? null : actionOwner,
  ));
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

typedef _Notice = ({SnackBar bar, String message, bool routine, Object? owner});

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
  final _waiting = <String, _Notice>{};

  void show(ScaffoldMessengerState messenger, _Notice next) {
    final current = _active;
    if (current != null) {
      if (next.routine) {
        if (!current.routine || current.message == next.message) return;
      } else if (!current.routine && next.bar.action == null) {
        // Preserve distinct failures and coalesce identical reports.
        if (current.message != next.message || current.bar.action != null) {
          _waiting[next.message] = next;
        }
        return;
      }
      if (current.bar.action == null && !current.routine) {
        // An undo interrupted this notice. Show it again afterwards.
        _waiting[current.message] = current;
      }
      messenger.removeCurrentSnackBar();
    }
    _active = next;
    final controller = messenger.showSnackBar(next.bar);
    unawaited(
      controller.closed.then((_) {
        // A removed bar can finish after its replacement is already active.
        if (!identical(_active?.bar, next.bar)) return;
        _active = null;
        if (!messenger.mounted || _waiting.isEmpty) return;
        show(messenger, _waiting.remove(_waiting.keys.first)!);
      }),
    );
  }
}
