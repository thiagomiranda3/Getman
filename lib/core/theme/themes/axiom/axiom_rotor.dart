// An exploded icosahedron. Each of the twenty triangular tiles has a
// recessed inner face, three walls and a beveled cap. The model and the
// floating rock shelf below it share a perspective camera.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:getman/core/ui/material.dart';

const double _tau = 2 * math.pi;

class _Point {
  const new(this.x, this.y, this.z);
  final double x;
  final double y;
  final double z;
  _Point operator +(_Point b) => _Point(x + b.x, y + b.y, z + b.z);
  _Point operator -(_Point b) => _Point(x - b.x, y - b.y, z - b.z);
  _Point operator *(double k) => _Point(x * k, y * k, z * k);

  Offset get projected {
    final k = 4.4 / (4.4 - z);
    return Offset(x * k, y * k);
  }
}

// Two staggered pentagons and the polar vertices of a regular icosahedron.
const _faces = <(int, int, int)>[
  (10, 0, 1),
  (10, 1, 2),
  (10, 2, 3),
  (10, 3, 4),
  (10, 4, 0),
  (0, 5, 1),
  (1, 6, 2),
  (2, 7, 3),
  (3, 8, 4),
  (4, 9, 0),
  (1, 5, 6),
  (2, 6, 7),
  (3, 7, 8),
  (4, 8, 9),
  (0, 9, 5),
  (11, 6, 5),
  (11, 7, 6),
  (11, 8, 7),
  (11, 9, 8),
  (11, 5, 9),
];

const _ice = [
  Color(0xFF101944),
  Color(0xFF1D3282),
  Color(0xFF1956C6),
  Color(0xFF1786FF),
  Color(0xFF2BDEFF),
  Color(0xFFBAFFFF),
];
const _copper = [
  Color(0xFF62243B),
  Color(0xFFA54231),
  Color(0xFFF07338),
  Color(0xFFFFAB42),
  Color(0xFFFFD579),
  Color(0xFFFFF4CB),
];

class AxiomRotor {
  final _vertices = List<_Point>.filled(12, const _Point(0, 0, 0));
  final List<int> _order = List.generate(20, (i) => i);
  final _centers = List<_Point>.filled(20, const _Point(0, 0, 0));
  final _brush = Paint();
  final _path = Path();
  final _rim = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = .005;
  late Canvas _canvas;

  void _polygon(List<Offset> points, Color color, {Color? rim}) {
    _path
      ..reset()
      ..addPolygon(points, true);
    _canvas.drawPath(
      _path,
      _brush
        ..shader = null
        ..color = color,
    );
    if (rim != null) _canvas.drawPath(_path, _rim..color = rim);
  }

  void paint(Canvas canvas, double phase, Offset look, {required bool dark}) {
    _canvas = canvas;
    final t = phase * _tau;
    final yaw = t * 3 + .45 + look.dx * 1.05;
    final pitch = .22 + .38 * math.sin(t * 3) + look.dy * .69;
    final roll = .19 + .24 * math.cos(t * 2) - look.dx * .28;
    final cp = math.cos(pitch);
    final sp = math.sin(pitch);
    final cr = math.cos(roll);
    final sr = math.sin(roll);
    for (var i = 0; i < 12; i++) {
      final a = yaw + (i % 5 + (i >= 5 ? .5 : 0)) * _tau / 5;
      final x = i >= 10 ? 0.0 : .894427 * math.cos(a);
      final y = i >= 10 ? (i == 10 ? -1.0 : 1.0) : (i < 5 ? -.447214 : .447214);
      final z = i >= 10 ? 0.0 : .894427 * math.sin(a);
      final v = y * cp - z * sp;
      _vertices[i] = _Point(x * cr - v * sr, v * cr + x * sr, z * cp + y * sp);
    }
    for (var i = 0; i < _faces.length; i++) {
      final (a, b, c) = _faces[i];
      _centers[i] = (_vertices[a] + _vertices[b] + _vertices[c]) * (1 / 3);
    }
    _order.sort((a, b) => _centers[a].z.compareTo(_centers[b].z));
    final spread = .13 + .055 * math.sin(t * 6) + .07 * look.distance;
    for (final i in _order) {
      if (_centers[i].z <= 0) _tile(i, spread);
    }
    canvas.drawCircle(
      Offset.zero,
      .99,
      _brush
        ..color = const Color(0xFFFFFFFF)
        ..shader = ui.Gradient.radial(
          Offset.zero,
          .99,
          [
            const Color(0xFFFFFFFF),
            const Color(0xFFBDFFFF),
            if (dark) const Color(0xFF33E9FF) else const Color(0xFF34BBFF),
            const Color(0x003091FF),
          ],
          const [0, .48, .72, 1],
        ),
    );
    for (final i in _order) {
      if (_centers[i].z > 0) _tile(i, spread);
    }
  }

  void _tile(int i, double spread) {
    final mid = _centers[i];
    final (a, b, c) = _faces[i];
    final tile = [_vertices[a], _vertices[b], _vertices[c]];
    final rise = mid * (1 + spread * (i % 4 == 0 ? 1.6 : 1));
    List<Offset> plane(double scale, double level) => [
      for (final v in tile) ((v - mid) * scale + rise * level).projected,
    ];
    final root = plane(.86, .77);
    final edge = plane(.928, .973);
    final cap = plane(.87, 1);
    final tint = i % 6 == 0 ? _copper : _ice;
    final incidence = (-mid.x * .58 - mid.y * .84 + mid.z * .45 + .73) * 3.0;
    final k = incidence.clamp(0.0, 4.999);
    final facing = mid.z > .16;
    final color = Color.lerp(tint[k.floor()], tint[k.ceil()], k % 1)!;
    _polygon(root, const Color(0xFF084281));
    for (var j = 0; j < 3; j++) {
      final n = (j + 1) % 3;
      final side = (edge[n] - edge[j]).direction;
      final light = .5 + .5 * math.cos(side - .38);
      _polygon(
        [root[j], root[n], edge[n], edge[j]],
        Color.lerp(const Color(0xFF030E32), tint[2], light * .71)!,
        rim: const Color(0xAA091836),
      );
      _polygon([
        edge[j],
        edge[n],
        cap[n],
        cap[j],
      ], Color.lerp(tint[1], tint[5], light)!);
    }
    if (!facing) return;
    final peak = (rise * 1.115).projected;
    for (var j = 0; j < 3; j++) {
      final n = (j + 1) % 3;
      final light = math.cos((cap[n] - cap[j]).direction + .41);
      final facet = Color.lerp(
        color,
        light > 0 ? tint[5] : tint[0],
        light.abs() * .43,
      )!;
      _polygon([cap[j], cap[n], peak], facet, rim: facet);
    }
    _path
      ..reset()
      ..addPolygon(cap, true);
    _canvas.drawPath(_path, _rim..color = const Color(0x86D6FFFF));
  }

  // A truncated basalt island with a stepped, luminous rim. Each terrace
  // uses the same projected footprint so the silhouette stays watertight.
  void shelf(Canvas canvas, double phase, Offset look, {required bool dark}) {
    _canvas = canvas;
    final yaw = look.dx * .48 + phase * _tau;
    final slope = .25 + .09 * look.dy;
    const count = 10;
    final curve = List.generate(
      count,
      (i) => Offset(
        math.cos(yaw + _tau * i / count),
        math.sin(yaw + _tau * i / count),
      ),
    );
    List<Offset> level(double r, double y) => [
      for (final v in curve)
        _Point(v.dx * r, y + v.dy * slope * r, v.dy * r).projected,
    ];
    final top = level(1.10, 0);
    final lip = level(1.04, .09);
    final seam = level(.96, .142);
    final ledge = level(.99, .185);
    final bottom = level(.75, .37);
    final tip = Offset(look.dx * .22, .63);
    for (var i = 0; i < count; i++) {
      final j = (i + 1) % count;
      if (curve[i].dy + curve[j].dy < 0) continue;
      final tone = (curve[i].dx + 1) * .5;
      final rock = Color.lerp(
        const Color(0xFF4665B4),
        const Color(0xFF090F30),
        tone,
      )!;
      _polygon([bottom[i], bottom[j], tip], rock, rim: rock);
      _polygon([ledge[i], bottom[i], bottom[j]], const Color(0xFF14204B));
      _polygon([
        ledge[i],
        ledge[j],
        bottom[j],
      ], Color.lerp(rock, _ice[1], .33)!);
      _polygon([seam[i], ledge[i], ledge[j], seam[j]], _copper[3]);
      _polygon([lip[i], seam[i], seam[j], lip[j]], const Color(0xFF0C1744));
      _polygon([
        top[i],
        lip[i],
        lip[j],
        top[j],
      ], Color.lerp(_ice[1], _ice[4], 1 - tone)!);
    }
    _polygon(
      top,
      dark ? const Color(0xFF284580) : const Color(0xFF3661A8),
      rim: _ice[5],
    );
    _polygon(level(.92, -.009), _ice[0], rim: _ice[3]);
    _polygon(level(.68, -.018), _ice[2], rim: _copper[3]);
    _polygon(level(.57, -.02), _ice[4], rim: _ice[5]);
    _polygon(level(.41, -.029), _ice[5]);
  }
}
