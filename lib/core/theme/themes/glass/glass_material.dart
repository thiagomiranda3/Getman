// Liquid Glass optical layer. One program per workspace and an independent
// shader instance per lens. The stationary desktop shares its coordinates
// with navigation. A modal instead filters the actual content beneath it.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:getman/core/theme/motion/workspace_pulse_controller.dart';
import 'package:getman/core/theme/themes/glass/glass_palette.dart';
import 'package:getman/core/ui/material.dart';
import 'package:provider/provider.dart';

@visibleForTesting
double debugGlassLastIdleFactor = 0;

class GlassWallpaper extends StatefulWidget {
  const new({required this.child, required this.animate, super.key});
  final Widget child;
  final bool animate;

  @override
  State<GlassWallpaper> createState() => _GlassWallpaperState();
}

class _GlassWallpaperState extends State<GlassWallpaper>
    with SingleTickerProviderStateMixin {
  // A local highlight blooms under the contact and then recedes. Only the
  // lens painters listen to this animation, never the workspace widgets.
  AnimationController? _press;
  final _pointer = ValueNotifier<Offset>(Offset.zero);
  ui.FragmentProgram? _program;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'assets/liquid_glass.frag',
      );
      if (mounted) setState(() => _program = program);
    } on Object catch (error) {
      debugPrint('Liquid Glass using the material fallback: $error');
    }
  }

  @override
  void dispose() {
    _press?.dispose();
    _pointer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final interactive =
        widget.animate &&
        !MediaQuery.disableAnimationsOf(context) &&
        !MediaQuery.highContrastOf(context);
    if (interactive) {
      _press ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 110),
        reverseDuration: const Duration(milliseconds: 320),
      );
    } else {
      _press?.reset();
    }
    final pulse = interactive
        ? context.read<WorkspacePulseController?>()
        : null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return _Optics(
      program: MediaQuery.highContrastOf(context) ? null : _program,
      viewport: MediaQuery.sizeOf(context),
      press: interactive ? _press : null,
      pointer: interactive ? _pointer : null,
      pulse: pulse,
      child: Listener(
        onPointerDown: !interactive
            ? null
            : (event) {
                _pointer.value = event.position;
                pulse?.touch();
                _press?.forward();
              },
        onPointerUp: interactive ? (_) => _press?.reverse() : null,
        onPointerCancel: interactive ? (_) => _press?.reverse() : null,
        onPointerMove: interactive
            ? (event) => _pointer.value = event.position
            : null,
        child: MouseRegion(
          onHover: !interactive
              ? null
              : (event) {
                  _pointer.value = event.position;
                  pulse?.touch();
                },
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                color: dark
                    ? GlassPalette.wallpaperBaseDark
                    : GlassPalette.wallpaperBaseLight,
                child: const _OpticalLayer(role: _Layer.desktop, radius: 0),
              ),
              widget.child,
            ],
          ),
        ),
      ),
    );
  }
}

class _Optics extends InheritedWidget {
  const new({
    required this.program,
    required this.viewport,
    required this.press,
    required this.pointer,
    required this.pulse,
    required super.child,
  });
  final ui.FragmentProgram? program;
  final Size viewport;
  final Animation<double>? press;
  final ValueNotifier<Offset>? pointer;
  final WorkspacePulseController? pulse;
  @override
  bool updateShouldNotify(_Optics oldWidget) =>
      oldWidget.program != program ||
      oldWidget.viewport != viewport ||
      oldWidget.press != press ||
      oldWidget.pointer != pointer ||
      oldWidget.pulse != pulse;
}

// Keep these indexes in sync with the layer uniform in liquid_glass.frag.
enum _Layer { desktop, navigation, overlay }

class GlassMaterial extends StatelessWidget {
  const new({
    required this.curve,
    required this.child,
    this.overlay = false,
    this.reduced = false,
    super.key,
  });
  final BorderRadius curve;
  final Widget child;
  final bool overlay;
  final bool reduced;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final solid = reduced || MediaQuery.highContrastOf(context);
    final tint = theme.dialogTheme.backgroundColor ?? theme.cardColor;
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        color: solid ? tint : tint.withValues(alpha: overlay ? .59 : .52),
        borderRadius: curve,
        border: Border.all(
          color: solid
              ? theme.dividerColor
              : Colors.white.withValues(alpha: dark ? .19 : .65),
          width: .75,
        ),
      ),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          if (!solid)
            Positioned.fill(
              child: _OpticalLayer(
                role: overlay ? _Layer.overlay : _Layer.navigation,
                radius: curve.topLeft.x,
                bottomRadius: curve.bottomLeft.x,
              ),
            ),
          child,
        ],
      ),
    );
    return CustomPaint(
      painter: _OuterShadow(curve, dark: dark, overlay: overlay),
      child: ClipRRect(
        borderRadius: curve,
        child: !solid && overlay
            ? BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 17, sigmaY: 17),
                child: surface,
              )
            : surface,
      ),
    );
  }
}

// BoxShadow fills the interior too. Exclude it before filtering or the
// material ends up sampling its own shadow through the middle of a dialog.
class _OuterShadow extends CustomPainter {
  const new(this.curve, {required this.dark, required this.overlay});
  final BorderRadius curve;
  final bool dark;
  final bool overlay;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final outline = curve.toRRect(bounds);
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(bounds.inflate(80))
      ..addRRect(outline);
    final shadow = BoxShadow(
      color: Colors.black.withValues(alpha: dark ? .36 : .16),
      blurRadius: overlay ? 30 : 14,
      offset: Offset(0, overlay ? 10 : 4),
    );
    canvas
      ..save()
      ..clipPath(outside)
      ..drawRRect(outline.shift(shadow.offset), shadow.toPaint())
      ..restore();
  }

  @override
  bool shouldRepaint(_OuterShadow oldDelegate) =>
      oldDelegate.curve != curve ||
      oldDelegate.dark != dark ||
      oldDelegate.overlay != overlay;
}

class _OpticalLayer extends StatefulWidget {
  const new({required this.role, required this.radius, this.bottomRadius = 0});
  final _Layer role;
  final double radius;
  final double bottomRadius;
  @override
  State<_OpticalLayer> createState() => _OpticalLayerState();
}

class _OpticalLayerState extends State<_OpticalLayer> {
  ui.FragmentShader? _shader;

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  Offset _origin() {
    final box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero);
  }

  @override
  Widget build(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_Optics>();
    _shader ??= scope?.program?.fragmentShader();
    final desktop = widget.role == _Layer.desktop;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _LensPainter(
            shader: scope?.program == null ? null : _shader,
            role: widget.role,
            radius: widget.radius,
            bottomRadius: widget.bottomRadius,
            press: desktop ? null : scope?.press,
            dark: Theme.of(context).brightness == Brightness.dark,
            viewport: scope?.viewport ?? MediaQuery.sizeOf(context),
            origin: _origin,
            pointer: desktop ? null : scope?.pointer,
            pulse: scope?.pulse,
          ),
        ),
      ),
    );
  }
}

class _LensPainter extends CustomPainter {
  new({
    required this.shader,
    required this.bottomRadius,
    required this.press,
    required this.role,
    required this.radius,
    required this.dark,
    required this.viewport,
    required this.origin,
    required this.pointer,
    required this.pulse,
  }) : super(repaint: Listenable.merge([pointer, pulse, press]));
  final ui.FragmentShader? shader;
  final Animation<double>? press;
  final _Layer role;
  final double radius;
  final double bottomRadius;
  final bool dark;
  final Size viewport;
  final Offset Function() origin;
  final ValueNotifier<Offset>? pointer;
  final WorkspacePulseController? pulse;
  final _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final idle = pulse?.idleFactor ?? 0;
    debugGlassLastIdleFactor = idle;
    final effect = shader;
    if (effect == null || size.isEmpty || viewport.isEmpty) return;
    final light = pointer?.value ?? Offset.zero;
    final offset = origin();
    effect
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, offset.dx)
      ..setFloat(3, offset.dy)
      ..setFloat(4, viewport.width)
      ..setFloat(5, viewport.height)
      ..setFloat(6, light.dx)
      ..setFloat(7, light.dy)
      ..setFloat(8, radius)
      ..setFloat(9, dark ? 1 : 0)
      ..setFloat(10, role.index.toDouble())
      ..setFloat(11, pointer == null ? 0 : 1 - idle * .6)
      ..setFloat(12, press?.value ?? 0)
      ..setFloat(13, bottomRadius);
    canvas.drawRect(Offset.zero & size, _paint..shader = effect);
  }

  @override
  bool shouldRepaint(_LensPainter oldDelegate) =>
      oldDelegate.shader != shader ||
      oldDelegate.role != role ||
      oldDelegate.radius != radius ||
      oldDelegate.bottomRadius != bottomRadius ||
      oldDelegate.press != press ||
      oldDelegate.dark != dark ||
      oldDelegate.viewport != viewport ||
      oldDelegate.pointer != pointer ||
      oldDelegate.pulse != pulse;
}
