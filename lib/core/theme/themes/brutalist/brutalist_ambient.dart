// Brutalist scaffold-background ambient: a slowly drifting risograph/halftone
// dot grid with a faint misaligned "registration ghost" copy, painted by a
// single RepaintBoundary'd CustomPainter. `brutalistScaffoldBackgroundAnimated`
// (full effects) plumbs AmbientSignals (pointer + WorkspacePulseController
// session pulse) for cursor-force parting + idle-dimming;
// `brutalistStaticScaffoldBackground` (reduceEffects) renders one static
// frame with no controller/pointer/signals. Wired into brutalist_theme.dart's
// AppDecoration.scaffoldBackground.
//
// The shared workspace clock drives the 48 s drift. The dot grid is
// bounded (40×28) but coverage-preserving: past the base 26px pitch the cell
// scales UP (brutalistHalftoneGridFor) so the grid always spans the window —
// a hard pixel cap left a drifting seam on windows over 1040×728px.

import 'dart:math' as math;

import 'package:getman/core/theme/motion/ambient_motion.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_palette.dart';
import 'package:getman/core/ui/material.dart';

/// @visibleForTesting C2 sentinel — last idle value read by the painter's
/// paint() on the most recent frame. 0.0 when no pulse is plumbed.
@visibleForTesting
double debugBrutalistLastIdleFactor = 0;

Widget brutalistScaffoldBackgroundAnimated(
  BuildContext context, {
  required Widget child,
}) => _BrutalistAmbient(animate: true, child: child);

Widget brutalistStaticScaffoldBackground(
  BuildContext context, {
  required Widget child,
}) => _BrutalistAmbient(animate: false, child: child);

class _BrutalistAmbient extends StatelessWidget {
  const new({required this.child, required this.animate});
  final Widget child;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AmbientMotion(
      paceIdleFrames: true,
      animate: animate,
      period: const Duration(seconds: 48),
      fps: 30,
      builder: (frame, content) => Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _HalftonePainter(isDark: isDark, frame: frame),
              ),
            ),
          ),
          content,
        ],
      ),
      child: child,
    );
  }
}

/// Paints the Brutalist risograph halftone wallpaper: a base fill plus a grid
/// of monochrome ink dots whose radius swells/shrinks on a slow drift, with a
/// faint accent "registration ghost" copy offset a pixel or two — the
/// misaligned two-colour riso print look.
///
/// Performance: one reused [Paint] (mutate `.color`), a `Path` reused per frame
/// for dots, no `Paint()`/`Path()`/`Random()` allocation inside `paint()`, and
/// the dot loop is bounded by [_kMaxCols] × [_kMaxRows].
class _HalftonePainter extends CustomPainter {
  new({required this.isDark, required this.frame}) : super(repaint: frame);

  final bool isDark;
  final AmbientFrame? frame;

  // Reused across dots/frames — only `.color` mutates per draw.
  final Paint _paint = Paint();

  // Built once and reused: a single accumulating Path for the ink dots and one
  // for the ghost copy, so a frame is two drawPath calls (cheap, no per-dot
  // overdraw of state).
  final Path _inkPath = Path();
  final Path _ghostPath = Path();

  static const int _kMaxCols = 40;
  static const int _kMaxRows = 28;
  static const double _kCell = 26; // px between dot centres
  static const double _kMaxRadius = 4.2;

  @override
  void paint(Canvas canvas, Size size) {
    final v = frame?.progress ?? 0.0; // 0..1 over the loop
    final rect = Offset.zero & size;

    // C2 session rhythm: read idle factor defensively (null-safe).
    // idleFactor (0..1) → lighter, calmer halftone grid when idle.
    final idleFactor = frame?.idle.value ?? 0.0;
    // Write sentinel for tests.
    debugBrutalistLastIdleFactor = idleFactor;

    // Base paper fill.
    final base = isDark
        ? BrutalistPalette.backgroundDark
        : BrutalistPalette.backgroundLight;
    canvas.drawRect(
      rect,
      _paint
        ..shader = null
        ..blendMode = BlendMode.srcOver
        ..color = base,
    );

    // Coverage-preserving grid: the cell pitch scales up beyond the base
    // _kCell once the bounded dot budget would run out, so the halftone
    // always spans the whole window (see brutalistHalftoneGridFor). The dot
    // radius and ghost offset scale with the cell so ink density is
    // unchanged — just a coarser halftone screen on big windows.
    final grid = brutalistHalftoneGridFor(size);
    final cell = grid.cell;
    final dotScale = cell / _kCell;
    final maxRadius = _kMaxRadius * dotScale;

    // Two slow phases (a slight x/y drift) so the grid breathes rather than
    // marching. _wave is C0-continuous in -1..1 (no dart:math in the hot path
    // beyond the cheap sin used for the radius swell below).
    final driftX = _wave(v) * cell * 0.5;
    final driftY = _wave(v + 0.27) * cell * 0.5;
    // Registration ghost offset: a couple of px of misalignment that itself
    // wobbles — the riso "two plates don't line up" tell. Scales with the
    // cell so the visible ghost crescent keeps its proportion to the dot.
    final ghostDx = (1.5 + _wave(v + 0.5) * 1.2) * dotScale;
    final ghostDy = (1.5 + _wave(v + 0.13) * 1.2) * dotScale;

    final cols = grid.cols;
    final rows = grid.rows;

    _inkPath.reset();
    _ghostPath.reset();

    // C1 cursor force: pointer 0..1 → pixel coords. Dots near the cursor are
    // pushed radially outward, creating a "parting" effect. Applied per-dot
    // before adding to the path (no allocation — just adjust cx/cy locals).
    final ptr = frame?.signals.pointer.value;
    final ptrPx = ptr != null
        ? Offset(ptr.dx * size.width, ptr.dy * size.height)
        : null;

    for (var c = 0; c < cols; c++) {
      for (var r = 0; r < rows; r++) {
        var cx = c * cell + driftX;
        var cy = r * cell + driftY;

        // Cursor force: push the dot away from the pointer position.
        if (ptrPx != null) {
          final dx = cx - ptrPx.dx;
          final dy = cy - ptrPx.dy;
          final dist = math.sqrt(dx * dx + dy * dy);
          const forceRadius = 80.0;
          if (dist < forceRadius && dist > 0) {
            final push = (1 - dist / forceRadius) * 28.0;
            cx += dx / dist * push;
            cy += dy / dist * push;
          }
        }

        // Radius swells on a diagonal wave so dots pulse in soft bands.
        final phase = (c + r) * 0.45 + v * math.pi * 2;
        final swell = 0.5 + 0.5 * math.sin(phase);
        final radius = (maxRadius * (0.35 + 0.65 * swell)).clamp(
          0.0,
          maxRadius,
        );
        if (radius <= 0) continue;
        _inkPath.addOval(
          Rect.fromCircle(center: Offset(cx, cy), radius: radius),
        );
        _ghostPath.addOval(
          Rect.fromCircle(
            center: Offset(cx + ghostDx, cy + ghostDy),
            radius: radius,
          ),
        );
      }
    }

    // C2: compute alpha multiplier (cheap arithmetic, no alloc).
    // Idle thins the ink (down to -35%).
    final alphaMult = 1.0 - 0.35 * idleFactor;

    // Accent registration ghost first (under the ink), faint.
    canvas.drawPath(
      _ghostPath,
      _paint
        ..shader = null
        ..blendMode = BlendMode.srcOver
        ..color = BrutalistPalette.primary.withValues(
          alpha: ((isDark ? 0.10 : 0.14) * alphaMult).clamp(0.0, 1.0),
        ),
    );

    // Monochrome ink dots on top.
    final ink = isDark ? BrutalistPalette.textDark : BrutalistPalette.textLight;
    canvas.drawPath(
      _inkPath,
      _paint
        ..color = ink.withValues(
          alpha: ((isDark ? 0.06 : 0.05) * alphaMult).clamp(0.0, 1.0),
        ),
    );
  }

  @override
  bool shouldRepaint(covariant _HalftonePainter old) =>
      old.isDark != isDark || old.frame != frame;
}

/// @visibleForTesting seam-coverage geometry — the halftone grid for a
/// viewport: the dot pitch `cell` plus the bounded `cols`×`rows` dot counts
/// painted by `_HalftonePainter`.
///
/// Dots cost O(cols × rows) per frame (unlike AURIS's O(cols + rows)
/// gridlines), so instead of raising the dot budget for big windows the CELL
/// scales up once the base 26px pitch would exhaust the 40×28 cap: the same
/// bounded dot count always spans the whole window (coverage-preserving at
/// constant per-frame cost — a riso print at poster size keeps its ink
/// coverage with a coarser halftone screen). Previously the loop just stopped
/// at 1040×728px, leaving a hard, drifting seam on any modern window.
///
/// The pitch divides by cap−2 so the paint loop's +2 column/row over-scan
/// (which keeps the drifting grid covering the window edges) survives the
/// cap: `(cols - 1) * cell >= size.width` always holds (same for rows).
@visibleForTesting
({double cell, int cols, int rows}) brutalistHalftoneGridFor(Size size) {
  final cell = math.max(
    _HalftonePainter._kCell,
    math.max(
      size.width / (_HalftonePainter._kMaxCols - 2),
      size.height / (_HalftonePainter._kMaxRows - 2),
    ),
  );
  return (
    cell: cell,
    cols: math.min(_HalftonePainter._kMaxCols, (size.width / cell).ceil() + 2),
    rows: math.min(_HalftonePainter._kMaxRows, (size.height / cell).ceil() + 2),
  );
}

// C0-continuous oscillation in -1..1 (cheap, no trig for the drift).
double _wave(double t) {
  final x = (t % 1.0) * 2 - 1; // sawtooth in [-1, 1)
  return 1 - (2 * x * x); // parabola, range -1..1
}
