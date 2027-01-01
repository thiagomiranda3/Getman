// Responsive dialog chrome: ResponsiveDialogScaffold renders as a centered
// AlertDialog (or a frosted card on themes with a dialogSurface) on wide
// viewports and a full-screen Scaffold page on narrow ones;
// showResponsiveDialog picks the right presentation via
// BuildContext.isDialogFullscreen. Swap an existing AlertDialog(...) for
// this 1:1.
import 'package:flutter/services.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/l10n/l10n.dart';

/// An action can fire again during the closing animation, or after a
/// keyboard submission. Never pop the underlying page or repeat the action.
bool dismissCurrentDialog<T extends Object>(BuildContext context, [T? result]) {
  if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
    return false;
  }
  Navigator.of(context).pop<T>(result);
  return true;
}

/// A dialog-local ScaffoldMessenger needs a surface above the desktop
/// barrier to show validation and Undo. The full-screen dialog already has
/// one. Place this inside the state that owns the draft and tab controller.
class DialogFeedbackSurface extends StatelessWidget {
  const new({required this.child, this.respectPopScope = false, super.key});
  final Widget child;
  // Use ModalBarrier's native maybePop when a draft guards implicit exits.
  final bool respectPopScope;

  @override
  Widget build(BuildContext context) {
    if (context.isDialogFullscreen) return child;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          ModalBarrier(
            onDismiss: respectPopScope
                ? null
                : () => dismissCurrentDialog(context),
          ),
          child,
        ],
      ),
    );
  }
}

/// Renders its children as either an [AlertDialog] or a full-screen [Scaffold]
/// page based on `BuildContext.isDialogFullscreen`.
///
/// Use inside widgets whose build previously returned an `AlertDialog` — just
/// swap `AlertDialog(...)` for `ResponsiveDialogScaffold(...)` with the same
/// arguments.
class ResponsiveDialogScaffold extends StatelessWidget {
  const new({
    required this.title,
    required this.content,
    super.key,
    this.actions,
    this.contentPadding,
    this.contentHandlesScroll = false,
  });
  final Widget title;
  final Widget content;
  final List<Widget>? actions;
  final EdgeInsetsGeometry? contentPadding;

  /// Keep the viewport bounded on glass too when the body owns its scroll
  /// position, e.g. a fixed search field above a keyboard-navigated list.
  final bool contentHandlesScroll;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final inset = layout.pagePadding;
    final titleInsets = EdgeInsets.fromLTRB(inset, inset, inset, 0);
    final bodyInsets =
        contentPadding ??
        EdgeInsets.fromLTRB(
          inset,
          layout.inputPadding,
          inset,
          layout.inputPadding,
        );
    final footerInsets = EdgeInsets.fromLTRB(
      inset,
      layout.tabSpacing,
      inset,
      layout.inputPadding,
    );
    if (!context.isDialogFullscreen) {
      final surface = context.appDecoration.dialogSurface;
      if (surface == null) {
        return AlertDialog(
          title: title,
          titlePadding: titleInsets,
          actionsPadding: footerInsets,
          actionsOverflowButtonSpacing: layout.tabSpacing,
          buttonPadding: EdgeInsets.symmetric(
            horizontal: layout.tabSpacing / 2,
          ),
          content: content,
          contentPadding: bodyInsets,
          actions: actions,
        );
      }
      // Frosted-card path (glass, full effects). Reuse the base Dialog for the
      // same centering / insetPadding / min-width as AlertDialog, but transparent
      // so the frosted surface is the only visible card.
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: surface(
          context,
          borderRadius: BorderRadius.circular(context.appShape.dialogRadius),
          // Match AlertDialog's intrinsic sizing before the body stretches
          // its children; otherwise even explicitly sized content fills the
          // window under Dialog's loose constraints.
          // Ink belongs above the frosted background, including list tiles.
          child: Material(
            type: MaterialType.transparency,
            child: IntrinsicWidth(
              child: _DialogBody(
                title: title,
                content: content,
                contentHandlesScroll: contentHandlesScroll,
                actions: actions,
                contentPadding: bodyInsets,
                titlePadding: titleInsets,
                actionsPadding: footerInsets,
              ),
            ),
          ),
        ),
      );
    }

    final theme = Theme.of(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final screen = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final available = screen.height - safe.vertical - keyboard;
    final toolbar = theme.appBarTheme.toolbarHeight ?? kToolbarHeight;
    final padding = contentPadding ?? EdgeInsets.all(inset);
    final hasActions = actions?.isNotEmpty ?? false;
    // A phone on its side can leave less than one editable line above the
    // keyboard. Allow for wrapped actions (one target per row) as well
    // as the field itself before deciding to share the toolbar.
    final tight =
        keyboard > 0 &&
        hasActions &&
        available <
            toolbar +
                padding.vertical +
                footerInsets.vertical +
                context.touchTargetMin * (actions!.length + 1);
    final shareToolbar = tight && screen.width > screen.height;
    final heading = DefaultTextStyle.merge(
      style: TextStyle(
        fontSize: layout.fontSizeSubtitle,
        fontWeight: context.appTypography.displayWeight,
        color: theme.colorScheme.onSurface,
      ),
      child: title,
    );

    return Scaffold(
      // Scene and glass scaffolds are translucent by design. A dialog
      // covers its parent route even when a desktop window shrinks.
      backgroundColor: theme.colorScheme.surface,
      appBar: AppBar(
        toolbarHeight: tight && !shareToolbar ? kMinInteractiveDimension : null,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).maybePop(),
          tooltip: context.l10n.back,
        ),
        title: heading,
        titleSpacing: shareToolbar ? layout.tabSpacing : null,
        leadingWidth: shareToolbar ? toolbar : null,
        actions: shareToolbar
            ? [
                // Leave a slot for the title and another for the back button.
                // Keep the trailing action visible for long labels.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth:
                        (screen.width -
                                safe.horizontal -
                                toolbar * 2 -
                                layout.tabSpacing * 2)
                            .clamp(0.0, screen.width),
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: layout.tabSpacing,
                      children: actions!,
                    ),
                  ),
                ),
              ]
            : null,
      ),
      body: SafeArea(
        child: Padding(
          padding: tight && contentPadding == null
              ? EdgeInsets.symmetric(horizontal: inset)
              : padding,
          child: content,
        ),
      ),
      bottomNavigationBar: !hasActions || shareToolbar
          ? null
          : SafeArea(
              // Scaffold resizes the body above the taller of the keyboard
              // and footer. Include the keyboard in the footer's height so
              // its actions remain reachable without insetting the body twice.
              minimum: EdgeInsets.only(bottom: keyboard),
              child: Padding(
                padding: tight ? EdgeInsets.zero : footerInsets,
                child: _DialogActions(actions!),
              ),
            ),
    );
  }
}

class _DialogActions extends StatelessWidget {
  const new(this.actions);
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => OverflowBar(
    alignment: MainAxisAlignment.end,
    spacing: context.appLayout.tabSpacing,
    overflowSpacing: context.appLayout.tabSpacing,
    overflowAlignment: OverflowBarAlignment.end,
    children: actions,
  );
}

/// Leading glyph and a wrapping title for editor tools and their subdialogs.
class DialogHeading extends StatelessWidget {
  const new(this.icon, this.label, {super.key});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: context.appLayout.controlSpacing,
    children: [
      Icon(icon, size: context.appLayout.iconSize),
      Flexible(child: Text(label)),
    ],
  );
}

/// Bounded scroll area shared by standard and frosted dialogs. Short lists
/// size to their content, long lists keep the footer in view.
class DialogList extends StatelessWidget {
  const new(this.children, {super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return SizedBox(
      width: layout.settingsDialogWidth,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: layout.settingsDialogHeight),
        child: ListTileTheme.merge(
          contentPadding: EdgeInsets.zero,
          horizontalTitleGap: layout.controlSpacing,
          minLeadingWidth: layout.iconSize,
          child: ListView.separated(
            shrinkWrap: true,
            primary: false,
            padding: EdgeInsets.symmetric(vertical: layout.tabSpacing),
            itemCount: children.length,
            itemBuilder: (_, i) => children[i],
            separatorBuilder: (_, i) => SizedBox(
              height: children[i] is ListTile && children[i + 1] is ListTile
                  ? 0
                  : layout.controlSpacing,
            ),
          ),
        ),
      ),
    );
  }
}

/// The inner column of a frosted-card dialog: title, scrollable content, and
/// an actions bar — mirroring `AlertDialog`'s structure so content does not
/// reflow.
///
/// By default, unlike `AlertDialog` (which bounds content via `Flexible`), the
/// content here gets *unbounded* height inside a `SingleChildScrollView`, so a
/// caller passing a bare `Column`/`ListView` must self-bound it (e.g. a
/// `ConstrainedBox`/`SizedBox`/`shrinkWrap`) — exactly as every current dialog
/// already does. Only the glass full-effects path renders this, so a missing
/// bound would surface as a glass-only "unbounded height" error.
class _DialogBody extends StatelessWidget {
  const new({
    required this.title,
    required this.content,
    required this.contentHandlesScroll,
    required this.contentPadding,
    required this.titlePadding,
    required this.actionsPadding,
    this.actions,
  });

  final EdgeInsetsGeometry titlePadding;
  final EdgeInsetsGeometry actionsPadding;
  final Widget title;
  final Widget content;
  final bool contentHandlesScroll;
  final List<Widget>? actions;
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) {
    final dialogTheme = Theme.of(context).dialogTheme;
    final body = DefaultTextStyle.merge(
      style: dialogTheme.contentTextStyle ?? const TextStyle(),
      child: content,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: titlePadding,
          // namesRoute mirrors AlertDialog so screen readers announce the
          // dialog by its title (the AlertDialog path gets this for free).
          child: Semantics(
            namesRoute: true,
            container: true,
            child: DefaultTextStyle.merge(
              style: dialogTheme.titleTextStyle ?? const TextStyle(),
              child: title,
            ),
          ),
        ),
        Flexible(
          child: contentHandlesScroll
              ? Padding(padding: contentPadding, child: body)
              : SingleChildScrollView(padding: contentPadding, child: body),
        ),
        if (actions != null && actions!.isNotEmpty)
          Padding(padding: actionsPadding, child: _DialogActions(actions!)),
      ],
    );
  }
}

/// Keep a dialog's own Undo actions above its barrier. Reparent the
/// content on a width change so the current query and selection survive.
Future<void> showDialogWithFeedback(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  final key = GlobalKey();
  return showResponsiveDialog<void>(
    context,
    handleEscape: true,
    builder: (_) => ScaffoldMessenger(
      child: DialogFeedbackSurface(
        child: Builder(key: key, builder: builder),
      ),
    ),
  );
}

/// Opens [builder] as either a centered [AlertDialog]-style modal or a full-
/// screen [MaterialPageRoute] based on the viewport width.
///
/// The builder should typically return a [ResponsiveDialogScaffold] so the
/// chrome adapts automatically.
///
/// Use [handleEscape] for viewers, temporary searches and dialogs with a
/// guarded draft. The page route normally ignores Escape, and a Scaffold
/// with a focused control shadows even a dismissible route's DismissIntent.
Future<T?> showResponsiveDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool handleEscape = false,
}) {
  final fallback = handleEscape && barrierDismissible;
  Widget content(BuildContext ctx) {
    final child = builder(ctx);
    return fallback ? _DialogEscape(child: child) : child;
  }

  if (context.isDialogFullscreen) {
    return Navigator.of(context, rootNavigator: true).push<T>(
      MaterialPageRoute(
        fullscreenDialog: true,
        barrierDismissible: fallback,
        builder: content,
      ),
    );
  }
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: content,
  );
}

// Focus events bubble outwards. A menu, Find or an editor inside the sheet
// can consume the key first. Do not register a global keyboard listener.
class _DialogEscape extends StatelessWidget {
  const new({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => FocusScope(
    autofocus: true,
    includeSemantics: false,
    onKeyEvent: (_, event) {
      const escape = SingleActivator(LogicalKeyboardKey.escape);
      if (!escape.accepts(event, HardwareKeyboard.instance)) {
        return KeyEventResult.ignored;
      }
      final field = FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>();
      if (field?.controller.value.composing.isCollapsed == false) {
        return KeyEventResult.skipRemainingHandlers;
      }
      if (event is KeyDownEvent && ModalRoute.isCurrentOf(context) == true) {
        Navigator.of(context).maybePop();
      }
      return KeyEventResult.handled;
    },
    child: child,
  );
}
