// The workspace is built from clipped octagonal slabs. Each has a projected
// back plane, eight individually lit walls and a bevel around the working face.
// Pointer updates move the shell without rebuilding the editor subtree.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:getman/core/theme/themes/shared/scene_background.dart';
import 'package:getman/core/ui/material.dart';

enum AxiomLayer { rail, sidebar, editor, menu }

class AxiomBlock extends StatefulWidget {
  const new({required this.layer, required this.child, super.key});
  final AxiomLayer layer;
  final Widget child;

  @override
  State<AxiomBlock> createState() => _AxiomBlockState();
}

class _AxiomBlockState extends State<AxiomBlock> {
  // The projection disappears on small screens and under reduced motion.
  // Move the same working surface across that boundary, including its focus.
  final GlobalKey _face = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final layer = widget.layer;
    final scheme = Theme.of(context).colorScheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final pointer = reduced
        ? null
        : context
              .dependOnInheritedWidgetOfExactType<SceneTimeline>()
              ?.signals
              ?.pointer;
    final small = MediaQuery.sizeOf(context).width <= 700;
    final rail = layer == AxiomLayer.rail;
    final depth =
        (small ? .52 : 1.0) *
        switch (layer) {
          AxiomLayer.rail => 9.0,
          AxiomLayer.editor => 14.0,
          AxiomLayer.sidebar => 15.0,
          AxiomLayer.menu => 14.0,
        };
    final cut = rail
        ? 9.0
        : small
        ? 10.0
        : 17.0;
    final content = RepaintBoundary(
      key: _face,
      child: ClipPath(clipper: _Cut(cut), child: widget.child),
    );
    Widget project(Offset look, Widget? face) {
      final direction = layer == AxiomLayer.sidebar ? -1.0 : 1.0;
      final shift = Offset(
        (direction * .68 - look.dx * .82) * depth,
        (.92 - look.dy * .46) * depth,
      );
      final block = CustomPaint(
        painter: _Slab(scheme, cut, shift, layer),
        child: face,
      );
      if (small || pointer == null) return block;
      // A shallow off-axis camera for type, deeper displacement for the
      // extruded walls. Keep layout and the native selection model intact.
      final strength = switch (layer) {
        AxiomLayer.menu => .58,
        AxiomLayer.editor => .18,
        AxiomLayer.rail => .21,
        AxiomLayer.sidebar => .32,
      };
      return Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()
          ..setEntry(3, 2, -.00057)
          ..rotateY(-look.dx * .105 * strength)
          ..rotateX(look.dy * .1 * strength),
        child: block,
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(
        rail ? 2 : depth * .55,
        3,
        depth * .72,
        depth + 1,
      ),
      child: pointer == null
          ? project(Offset.zero, content)
          : ValueListenableBuilder<Offset>(
              // Keep the same child and transform when a tab goes offstage,
              // but detach it from the active workspace's pointer.
              valueListenable: TickerMode.valuesOf(context).enabled
                  ? pointer
                  : const AlwaysStoppedAnimation(Offset(.5, .5)),
              child: content,
              builder: (context, value, face) =>
                  project((value - const Offset(.5, .5)) * 2, face),
            ),
    );
  }
}

List<Offset> _corners(Rect box, double cut) {
  final c = math.min(cut, box.shortestSide * .28);
  return [
    box.topLeft + Offset(c, 0),
    box.topRight - Offset(c, 0),
    box.topRight + Offset(0, c),
    box.bottomRight - Offset(0, c),
    box.bottomRight - Offset(c, 0),
    box.bottomLeft + Offset(c, 0),
    box.bottomLeft - Offset(0, c),
    box.topLeft + Offset(0, c),
  ];
}

class _Cut extends CustomClipper<Path> {
  const new(this.cut);
  final double cut;
  @override
  Path getClip(Size size) =>
      Path()..addPolygon(_corners(Offset.zero & size, cut), true);
  @override
  bool shouldReclip(_Cut oldClipper) => cut != oldClipper.cut;
}

class _Slab extends CustomPainter {
  new(this.scheme, this.cut, this.shift, this.layer);
  final ColorScheme scheme;
  final double cut;
  final Offset shift;
  final AxiomLayer layer;
  final _brush = Paint();
  final _path = Path();

  void _face(Canvas canvas, List<Offset> points, Color color) {
    _path
      ..reset()
      ..addPolygon(points, true);
    _brush
      ..shader = null
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawPath(_path, _brush);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final dark = scheme.brightness == Brightness.dark;
    final box = Offset.zero & size;
    final front = _corners(box, cut);
    final back = _corners(box.shift(shift), cut);
    final bevel = _corners(box.inflate(3), cut + 1.7);
    final edge = dark ? const Color(0xFF4369AF) : const Color(0xFF819BCC);
    final shadow = dark ? const Color(0xFF040619) : const Color(0xFF344A86);
    final lit = dark ? const Color(0xFF89DFFF) : const Color(0xFFFFFFFF);
    _path
      ..reset()
      ..addPolygon(back, true);
    canvas.drawShadow(_path, shadow, dark ? 9 : 5, false);
    _face(canvas, back, shadow);
    for (var i = 0; i < 8; i++) {
      final j = (i + 1) % 8;
      final light = const [.98, .70, .25, .12, .0, .4, .58, .82][i];
      _face(canvas, [
        back[i],
        back[j],
        bevel[j],
        bevel[i],
      ], Color.lerp(shadow, edge, .43 + light * .56)!);
      _face(canvas, [
        bevel[i],
        bevel[j],
        front[j],
        front[i],
      ], Color.lerp(edge, lit, light)!);
    }
    _path
      ..reset()
      ..addPolygon(front, true);
    canvas
      ..save()
      ..clipPath(_path);
    final tint = dark ? const Color(0xFF284576) : const Color(0xFFACD6FF);
    canvas.drawRect(
      box,
      _brush
        ..color = const Color(0xFFFFFFFF)
        ..shader = ui.Gradient.linear(
          box.topLeft,
          box.bottomRight,
          [
            Color.lerp(scheme.surface, tint, .38)!,
            scheme.surface,
            Color.lerp(scheme.surface, tint, .21)!,
          ],
          const [0, .55, 1],
        ),
    );
    if (layer == AxiomLayer.editor || layer == AxiomLayer.sidebar) {
      _relief(canvas, size, tint);
    }
    canvas.restore();
    if (size.width < 130) return;
    // Recessed luminous strips follow the exposed lower wall.
    final a = Offset(size.width * .12, size.height + 2);
    final b = a + Offset(math.min(86, size.width * .25), 0);
    final span = shift * .35;
    _face(canvas, [a, b, b + span, a + span], scheme.primary);
    for (var i = 0; i < 3; i++) {
      final p = Offset(size.width - cut - 14 - i * 9, 1);
      _face(canvas, [
        p,
        p + const Offset(5, 0),
        p + const Offset(1, 5),
        p + const Offset(-4, 5),
      ], i == 0 ? scheme.secondary : edge);
    }
  }

  // Faceted insets below the editing plane. Their relief is kept tonal so
  // long lists can scroll over them at full text contrast.
  void _relief(Canvas canvas, Size size, Color tint) {
    final h = size.height;
    final height = math.min(h * .45, 260);
    final step = size.width / 6;
    final lift = shift.dx * 1.2;
    final blue = scheme.brightness == Brightness.dark
        ? const Color(0xFF416BC0)
        : const Color(0xFF69ACF4);
    final mirror = layer == AxiomLayer.sidebar;
    Offset ridge(int i) => Offset(
      i * step + lift,
      h - height * const [1.0, .75, .51, .63, .18, .42, .39, .89, .73][i + 1],
    );
    if (mirror) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    if (!mirror && size.shortestSide >= 180) {
      // Satellite crystals float above the ridge, in a nearer plane.
      final unit = math.min(step, height * .42);
      final anchor = Offset(
        size.width * .68 - lift,
        h - height * .77 + shift.dy,
      );
      void crystal(Offset center, double radius) {
        Offset vertex(double x, double y) => center + Offset(x, y) * radius;
        final top = vertex(.34, -1.25);
        final left = vertex(-.82, -.14);
        final right = vertex(.79, .06);
        final bottom = vertex(-.21, 1);
        final joint = vertex(.05 + shift.dx * .017, .21);
        _face(canvas, [top, left, joint], blue.withValues(alpha: .48));
        _face(canvas, [top, joint, right], blue.withValues(alpha: .26));
        _face(canvas, [left, joint, bottom], blue.withValues(alpha: .17));
        _face(canvas, [right, bottom, joint], blue.withValues(alpha: .08));
      }

      crystal(anchor, unit * .48);
      crystal(
        anchor + Offset(-unit * .72 - lift * .5, -unit * .38),
        unit * .20,
      );
      crystal(anchor + Offset(unit * .59 + lift * .3, -unit * .77), unit * .13);
    }
    for (var i = -1; i < 7; i++) {
      final a = ridge(i);
      final b = ridge(i + 1);
      final c = Offset(i * step, h);
      final d = Offset((i + 1) * step, h);
      final v = Offset(
        a.dx + step * (i.isEven ? .65 : .21) - lift * .6,
        h - (h - math.max(a.dy, b.dy)) * (i.isEven ? .66 : .43),
      );
      _face(canvas, [a, b, v], tint.withValues(alpha: i.isEven ? .55 : .24));
      _face(canvas, [a, v, c], blue.withValues(alpha: i.isEven ? .10 : .24));
      _face(canvas, [v, b, d], blue.withValues(alpha: i.isEven ? .34 : .16));
      _face(canvas, [c, v, d], tint.withValues(alpha: .45));
    }
  }

  @override
  bool shouldRepaint(_Slab oldDelegate) =>
      scheme != oldDelegate.scheme ||
      cut != oldDelegate.cut ||
      shift != oldDelegate.shift ||
      layer != oldDelegate.layer;
}
