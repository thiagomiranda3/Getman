// Digital rain behind the workspace. The stream clock advances at most
// 20 painted frames per second without rebuilding the navigator. The static
// path keeps the same child position and needs no ticker or pulse listener.
import 'dart:math' as math;

import 'package:getman/core/theme/motion/ambient_signals.dart';
import 'package:getman/core/theme/motion/workspace_pulse_controller.dart';
import 'package:getman/core/theme/themes/matrix/matrix_palette.dart';
import 'package:getman/core/ui/material.dart';
import 'package:provider/provider.dart';

class MatrixRain extends StatefulWidget {
  const new({required this.animate, required this.child, super.key});

  final bool animate;
  final Widget child;

  @override
  State<MatrixRain> createState() => _MatrixRainState();
}

class _MatrixRainState extends State<MatrixRain>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _frame = ValueNotifier<int>(0);
  final _pointer = ValueNotifier<Offset>(const Offset(.5, .5));
  AnimationController? _clock;
  WorkspacePulseController? _fallback;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(MatrixRain oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate != oldWidget.animate) _sync();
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
    )..addListener(() => _frame.value = (_clock!.value * _frames).floor());
    didChangeAppLifecycleState(
      WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.animate) {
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final pulse = widget.animate
        ? context.read<WorkspacePulseController?>()
        : null;
    final signals = widget.animate
        ? AmbientSignals(
            pointer: _pointer,
            pulse: pulse ?? (_fallback ??= WorkspacePulseController()),
            isDark: dark,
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
              pulse?.touch();
            },
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _RainPainter(
                  colors: MatrixPalette(dark: dark),
                  frame: _frame,
                  signals: signals,
                  pulse: pulse,
                ),
              ),
            ),
          ),
          widget.child,
        ],
      ),
    );
  }
}

const int _frames = 60 * 20;

class _RainPainter extends CustomPainter {
  new({
    required this.colors,
    required this.frame,
    required this.signals,
    required WorkspacePulseController? pulse,
  }) : super(
         repaint: signals == null ? null : Listenable.merge([frame, pulse]),
       );

  final MatrixPalette colors;
  final ValueNotifier<int> frame;
  final AmbientSignals? signals;
  final _base = Paint();
  // Pre-tinted strokes keep the hot loop free of text layout and allocations.
  late final List<Paint> _strokes = List.generate(
    32,
    (i) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.square
      ..strokeWidth = 1.15
      ..color = colors.green.withValues(alpha: i / 32),
  );
  late final _tip = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.35
    ..color = (colors.dark ? colors.ink : colors.green).withValues(alpha: .76);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.drawRect(Offset.zero & size, _base..color = colors.background);
    final pointer = signals?.pointer.value;
    final intensity = 1 - .4 * (signals?.pulse.idleFactor ?? 0);
    final time = frame.value / _frames;
    final count = math.min(144, (size.width / 19).ceil());
    final spacing = size.width / count;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    for (var i = 0; i < count; i++) {
      // Vary depth and phase. Whole cycles keep the loop seamless.
      final seed = (i * i * 149 + i * 71 + 313) % 997;
      final far = seed.isEven;
      final scale = far ? 1.0 : 1.35;
      final pitch = 13 * scale;
      final length = 14 + seed % 15;
      final rows = (size.height / pitch).ceil() + length;
      final phase = (time * (4 + (seed ~/ 7) % 6) + seed / 997) % 1;
      final head = (phase * rows).floor();
      final drift = ((pointer?.dx ?? .5) - .5) * (far ? 3 : 9);
      final x = (i + .5) * spacing + drift - 4 * scale;
      final power = intensity * (far ? .44 : .88) * (colors.dark ? 1 : .78);
      canvas
        ..save()
        ..translate(x, head * pitch)
        ..scale(scale);
      for (var j = 0; j < length && j <= head; j++) {
        final row = head - j;
        if (row * pitch < size.height) {
          // A few glyphs scramble as the stream passes, while most stay
          // anchored to the grid so the leading edge carries the motion.
          final shift = (row + seed) % 4 == 0 ? j ~/ 5 : 0;
          final index =
              (seed + row * 17 + row * row * 3 + shift) % _glyphs.length;
          final fade = 1 - j / length;
          // Fade under the toolbar and section labels at the top.
          final attenuation = (.32 + (row * pitch - 170) / 130).clamp(.32, 1.0);
          final level = (31 * power * fade * attenuation).round();
          final stroke = j == 0 && !far && intensity * attenuation > .75
              ? _tip
              : _strokes[level];
          canvas.drawPath(_glyphs[index], stroke);
        }
        canvas.translate(0, -13);
      }
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RainPainter oldDelegate) =>
      oldDelegate.colors.dark != colors.dark ||
      oldDelegate.signals != signals ||
      oldDelegate.frame != frame;
}

// Hand-drawn digits, kana-like strokes and operators on an 8×10 grid.
// Each pair is an xy point, spaces lift the pen. Paths are shared across
// streams and brightness changes, including on systems without CJK fonts.
final _glyphs = <Path>[
  for (final glyph in const [
    '1070781810 1771',
    '124049 1979',
    '118145 415729',
    '10808717 1474',
    '318045 1484 4549',
    '0171 3383 0878',
    '1272 40462718',
    '20705089 0645',
    '307143 405629 1373',
    '108044 1888',
    '218136 427528',
    '1104 81854818',
    '0484 4048',
    '1181 813718 2568',
    '1080 7484141878',
    '4172 0324 177481',
    '0181 4477 7018',
    '1030405989 1383',
    '217145 276784 3949',
    '4072 1063 1474 4149',
    '1181 413718 2474',
    '0133 80853818',
    '1282 2078 7018',
    '2070 4028 1464',
    '1373 606829 4084',
    '1181 4148 0878',
    '0171 3277 5318',
    '5018 1575 7169',
    '30708085151979',
    '11816818 1474',
    '102169 6080 0484',
  ])
    _glyph(glyph),
];

Path _glyph(String data) {
  final path = Path();
  for (final stroke in data.split(' ')) {
    for (var i = 0; i < stroke.length; i += 2) {
      final x = (stroke.codeUnitAt(i) - 48).toDouble();
      final y = (stroke.codeUnitAt(i + 1) - 48).toDouble();
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
  }
  return path;
}
