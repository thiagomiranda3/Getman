// One lifecycle-aware clock for the visible workspace. Only the isolated
// canvas repaints, at 20 Hz. Static scenes never listen to pointer or pulse.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:getman/core/theme/motion/ambient_signals.dart';
import 'package:getman/core/theme/motion/workspace_pulse_controller.dart';
import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/ui/material.dart';
import 'package:provider/provider.dart';

class SceneBackground extends StatefulWidget {
  const new({
    required this.art,
    required this.animate,
    required this.child,
    super.key,
  });
  final SceneArt art;
  final bool animate;
  final Widget child;

  @override
  State<SceneBackground> createState() => _SceneBackgroundState();
}

class _SceneBackgroundState extends State<SceneBackground>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _frame = ValueNotifier<int>(0);
  final _pointer = ValueNotifier<Offset>(const Offset(.5, .5));
  AnimationController? _clock;
  WorkspacePulseController? _fallback;
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    _sync();
    unawaited(_loadShader());
  }

  @override
  void didUpdateWidget(SceneBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate != oldWidget.animate) _sync();
    if (widget.art.shaderAsset != oldWidget.art.shaderAsset) {
      _shader?.dispose();
      _shader = null;
      unawaited(_loadShader());
    }
  }

  Future<void> _loadShader() async {
    final asset = widget.art.shaderAsset;
    if (asset == null) return;
    try {
      final program = await ui.FragmentProgram.fromAsset(asset);
      if (mounted && widget.art.shaderAsset == asset && _shader == null) {
        setState(() => _shader = program.fragmentShader());
      }
    } on Object catch (error) {
      // The canvas star field also works on renderers without runtime effects.
      debugPrint('Using canvas fallback for $asset ($error)');
    }
  }

  void _sync() {
    if (!widget.animate) {
      WidgetsBinding.instance.removeObserver(this);
      _clock?.stop();
      return;
    }
    WidgetsBinding.instance.addObserver(this);
    _clock ??= AnimationController(
      vsync: this,
      duration: const Duration(minutes: 1),
    )..addListener(() => _frame.value = (_clock!.value * 1200).floor());
    didChangeAppLifecycleState(
      WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.animate && state == AppLifecycleState.resumed) {
      if (!_clock!.isAnimating) _clock!.repeat();
    } else {
      _clock?.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock?.dispose();
    _frame.dispose();
    _pointer.dispose();
    _fallback?.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final signals = widget.animate
        ? AmbientSignals(
            isDark: colors.brightness == Brightness.dark,
            pointer: _pointer,
            pulse:
                context.read<WorkspacePulseController?>() ??
                (_fallback ??= WorkspacePulseController()),
          )
        : null;
    return MouseRegion(
      onHover: signals == null
          ? null
          : (event) {
              final size = context.size;
              if (size == null || size.isEmpty) return;
              _pointer.value = Offset(
                event.localPosition.dx / size.width,
                event.localPosition.dy / size.height,
              );
              signals.pulse.touch();
            },
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _Landscape(
                  widget.art,
                  colors,
                  _frame,
                  signals,
                  _shader,
                ),
              ),
            ),
          ),
          SceneTimeline(frame: _frame, signals: signals, child: widget.child),
        ],
      ),
    );
  }
}

/// Foreground scene art can share the wallpaper clock and pointer without
/// an extra ticker. Frame changes repaint listeners, never the widget tree.
class SceneTimeline extends InheritedWidget {
  const new({
    required this.frame,
    required this.signals,
    required super.child,
    super.key,
  });
  final ValueListenable<int> frame;
  final AmbientSignals? signals;

  @override
  bool updateShouldNotify(SceneTimeline oldWidget) =>
      frame != oldWidget.frame || signals != oldWidget.signals;
}

class _Landscape extends CustomPainter {
  new(
    this.art,
    ColorScheme colors,
    this.frame,
    this.signals,
    ui.FragmentShader? shader,
  ) : pen = SceneCanvas(colors)..shader = shader,
      super(
        repaint: signals == null
            ? null
            : Listenable.merge([frame, signals.pulse]),
      );
  final SceneArt art;
  final SceneCanvas pen;
  final ValueNotifier<int> frame;
  final AmbientSignals? signals;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final scale = size.height / 600;
    final width = size.width / scale;
    final pointer = signals?.pointer.value ?? const Offset(.5, .5);
    pen
      ..canvas = canvas
      ..width = width
      ..seconds = signals == null ? 0 : frame.value / 20
      ..pointer = Offset(pointer.dx * width, pointer.dy * 600);
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..scale(scale);
    art.landscape(pen);
    final idle = signals?.pulse.idleFactor ?? 0;
    if (idle > 0) {
      pen.rect(
        0,
        0,
        width,
        600,
        pen.colors.surface.withValues(alpha: .32 * idle),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Landscape oldDelegate) =>
      oldDelegate.art != art ||
      oldDelegate.pen.colors != pen.colors ||
      oldDelegate.signals != signals ||
      oldDelegate.pen.shader != pen.shader ||
      oldDelegate.frame != frame;
}
