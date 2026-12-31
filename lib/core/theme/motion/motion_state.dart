// Themed motion follows both the system setting and the visible window/tab.
// A hidden animation keeps its phase. Reduced motion uses the static design.
import 'dart:ui' as ui;

import 'package:getman/core/ui/material.dart';

abstract class MotionState<W extends StatefulWidget> extends State<W>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  bool get animate;
  bool _enabled = false;
  bool _onStage = false;
  int? _viewId;
  bool _viewFocused = true;

  /// May use a controller and render the animated variant.
  bool get motionEnabled => _enabled;

  /// May actually run the clock and listen for interaction.
  bool get motionActive =>
      _onStage &&
      _viewFocused &&
      (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
          AppLifecycleState.resumed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _configure();
  }

  @override
  void didUpdateWidget(W oldWidget) {
    super.didUpdateWidget(oldWidget);
    _configure();
  }

  void _configure() {
    final enabled = animate && !MediaQuery.disableAnimationsOf(context);
    if (_enabled != enabled) {
      _enabled = enabled;
      if (enabled) {
        WidgetsBinding.instance.addObserver(this);
      } else {
        WidgetsBinding.instance.removeObserver(this);
      }
    }
    _onStage = enabled && TickerMode.valuesOf(context).enabled;
    final id = enabled ? View.maybeOf(context)?.viewId : null;
    if (_viewId != id) {
      _viewId = id;
      _viewFocused = true;
    }
    configureMotion();
    syncMotion();
  }

  /// Resolve inherited inputs on widget changes, outside lifecycle callbacks.
  @protected
  void configureMotion() {}

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => syncMotion();

  @override
  void didChangeViewFocus(ui.ViewFocusEvent event) {
    if (event.viewId != _viewId) return;
    _viewFocused = event.state == ui.ViewFocusState.focused;
    syncMotion();
  }

  @protected
  void syncMotion();

  @override
  void dispose() {
    if (_enabled) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
