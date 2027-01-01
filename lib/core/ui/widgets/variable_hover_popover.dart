// Hover popover resolving a `{{var}}` token: VariableHoverPopover renders
// the name/value/source card (with a reveal toggle for secrets);
// VariableHoverController ties the reveal to its field through OverlayPortal.
// The short travel delay applies only to pointer exits.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/variable_resolution_helper.dart';
import 'package:getman/l10n/l10n.dart';

/// The hover card. Not a stock Tooltip — secrets need an interactive reveal
/// toggle and the card must stay open while the pointer is over it.
class VariableHoverPopover extends StatefulWidget {
  const new({required this.data, super.key});

  final ResolvedVariable data;

  @override
  State<VariableHoverPopover> createState() => _VariableHoverPopoverState();
}

class _VariableHoverPopoverState extends State<VariableHoverPopover> {
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.appPalette;
    final layout = context.appLayout;
    final typography = context.appTypography;
    final data = widget.data;

    final nameStyle = TextStyle(
      fontFamily: typography.codeFontFamily,
      fontSize: layout.fontSizeNormal,
      fontWeight: typography.titleWeight,
      color: theme.colorScheme.onSurface,
    );
    final valueStyle = TextStyle(
      fontFamily: typography.codeFontFamily,
      fontSize: layout.fontSizeNormal,
      color: palette.variableResolved,
    );
    final sourceStyle = TextStyle(
      fontSize: layout.fontSizeSmall,
      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
    );

    return Material(
      type: MaterialType.transparency,
      child: context.appDecoration.frost(
        context,
        borderRadius: BorderRadius.circular(context.appShape.panelRadius),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 320),
          padding: EdgeInsets.all(layout.isCompact ? 8 : 12),
          decoration: context.appDecoration.panelBox(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('{{${data.name}}}', style: nameStyle),
              SizedBox(height: layout.tabSpacing),
              ..._body(
                context,
                valueStyle: valueStyle,
                sourceStyle: sourceStyle,
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _body(
    BuildContext context, {
    required TextStyle valueStyle,
    required TextStyle sourceStyle,
  }) {
    final data = widget.data;
    switch (data.kind) {
      case VariableValueKind.resolved:
        return [
          SelectableText(data.value ?? '', style: valueStyle),
          if (data.environmentName != null) ...[
            SizedBox(height: context.appLayout.tabSpacing),
            Text(
              context.l10n.fromEnv(data.environmentName!),
              style: sourceStyle,
            ),
          ],
        ];
      case VariableValueKind.secret:
        return [
          Row(
            children: [
              Flexible(
                child: _revealed
                    ? SelectableText(data.value ?? '', style: valueStyle)
                    : Text(context.l10n.secret, style: valueStyle),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  _revealed ? Icons.visibility_off : Icons.visibility,
                  size: context.appLayout.isCompact ? 18 : 20,
                ),
                tooltip: _revealed
                    ? context.l10n.hideValue
                    : context.l10n.revealValue,
                onPressed: () => setState(() => _revealed = !_revealed),
              ),
            ],
          ),
          if (data.environmentName != null) ...[
            SizedBox(height: context.appLayout.tabSpacing),
            Text(
              context.l10n.fromEnv(data.environmentName!),
              style: sourceStyle,
            ),
          ],
        ];
      case VariableValueKind.dynamicValue:
        return [
          Text(context.l10n.generatedPerRequest, style: sourceStyle),
          SizedBox(height: context.appLayout.tabSpacing),
          SelectableText(data.value ?? '', style: valueStyle),
        ];
      case VariableValueKind.unresolved:
        return [
          Text(
            data.environmentName == null
                ? context.l10n.noActiveEnvironment
                : context.l10n.undefinedIn(data.environmentName!),
            style: TextStyle(
              fontSize: context.appLayout.fontSizeSmall,
              color: context.appPalette.variableUnresolved,
            ),
          ),
        ];
    }
  }
}

/// The overlay belongs to the field's route and visibility subtree. A tab
/// can stay mounted offstage, so disposing the field alone is insufficient.
class VariableHoverController with WidgetsBindingObserver {
  final _portal = OverlayPortalController();
  Widget? _card;
  Timer? _hideTimer;
  TextEditingController? _field;
  String? _text;
  int? _viewId;

  bool get isShowing => _card != null;

  Widget wrap(Widget child) => Focus(
    canRequestFocus: false,
    includeSemantics: false,
    // Descendant menus (including autocomplete) get Escape first. A new
    // route or overlay has its own focus chain and never reaches this one.
    onKeyEvent: (_, event) {
      if (_card == null ||
          event is! KeyDownEvent ||
          event.logicalKey != LogicalKeyboardKey.escape) {
        return KeyEventResult.ignored;
      }
      hideNow();
      return KeyEventResult.handled;
    },
    onFocusChange: (focused) {
      if (!focused) hideNow();
    },
    child: OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) {
        if (!TickerMode.valuesOf(context).enabled ||
            ModalRoute.isCurrentOf(context) == false) {
          hideNow();
        }
        return _card ?? const SizedBox.shrink();
      },
      child: child,
    ),
  );

  /// Shows (or re-anchors) the popover near [globalAnchor] (the pointer).
  void showFor(
    BuildContext context,
    ResolvedVariable data,
    Offset globalAnchor, {
    TextEditingController? field,
  }) {
    hideNow();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    final overlay = Overlay.of(context);
    final box = overlay.context.findRenderObject() as RenderBox?;
    final overlaySize = box?.size ?? MediaQuery.sizeOf(context);
    final local = box?.globalToLocal(globalAnchor) ?? globalAnchor;
    // Keep the 320-wide card + 4px gutter on-screen at the right edge.
    final maxLeft = (overlaySize.width - 324).clamp(0.0, double.infinity);
    final left = local.dx.clamp(0.0, maxLeft);
    final top = local.dy + 18;

    _field = field?..addListener(_checkText);
    _text = field?.text;
    _viewId = View.maybeOf(context)?.viewId;
    WidgetsBinding.instance.addObserver(this);
    _card = Positioned(
      left: left,
      top: top,
      child: MouseRegion(
        onEnter: (_) => cancelHide(),
        onExit: (_) => scheduleHide(),
        child: TapRegion(
          onTapOutside: (_) => hideNow(),
          child: TextFieldTapRegion(
            child: VariableHoverPopover(key: UniqueKey(), data: data),
          ),
        ),
      ),
    );
    _portal.show();
  }

  void _checkText() {
    if (_field?.text != _text) hideNow();
  }

  @override
  void didChangeMetrics() => hideNow();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) hideNow();
  }

  @override
  void didChangeViewFocus(ui.ViewFocusEvent event) {
    if (event.viewId == _viewId && event.state == ui.ViewFocusState.unfocused) {
      hideNow();
    }
  }

  /// Cancels any pending hide timer (e.g. when pointer re-enters the card).
  void cancelHide() => _hideTimer?.cancel();

  /// Schedules a hide after a short delay so the pointer can travel into the
  /// card without it disappearing.
  void scheduleHide() {
    if (_card == null) return;
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 120), hideNow);
  }

  /// Immediately removes the popover from the overlay.
  void hideNow() {
    if (_card == null) return;
    _hideTimer?.cancel();
    _hideTimer = null;
    _field?.removeListener(_checkText);
    _field = null;
    _text = null;
    _card = null;
    WidgetsBinding.instance.removeObserver(this);
    // The builder above must stop painting the value in this very frame.
    // Flutter only allows changing the portal's open state outside build.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_card == null && _portal.isShowing) _portal.hide();
      });
    } else if (_portal.isShowing) {
      _portal.hide();
    }
  }

  /// Disposes the controller and removes any visible popover.
  void dispose() => hideNow();
}
