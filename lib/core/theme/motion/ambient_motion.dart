// One paint-only clock for the current wallpaper. Pause it while the user
// edits, selects or scrolls. Keep input passive and never copy editor values.
// Integer frame indices avoid skipped frames at the minute boundary.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase, Ticker;
import 'package:flutter/services.dart';
import 'package:getman/core/theme/motion/ambient_signals.dart';
import 'package:getman/core/theme/motion/motion_state.dart';
import 'package:getman/core/theme/motion/workspace_pulse_controller.dart';
import 'package:getman/core/ui/material.dart';
import 'package:provider/provider.dart';
import 'package:re_editor/re_editor.dart' show CodeEditor;

const _center = Offset(.5, .5);

/// The painter listens to this object. Projected surfaces can subscribe just
/// to the smoothed pointer, and stationary materials just to idle changes.
class AmbientFrame extends ChangeNotifier implements ValueListenable<int> {
  new _();

  final _pointer = ValueNotifier<Offset>(_center);
  final _idle = ValueNotifier<double>(0);
  ValueListenable<double> get idle => _idle;
  AmbientSignals? _signals;
  AmbientSignals get signals => _signals!;
  double _contact = 0;
  double get contact => _contact;
  Offset? _touch;

  /// A finger can briefly light the material under it without moving the
  /// workspace's mouse parallax or leaving a persistent virtual cursor.
  Offset get light => _touch ?? _pointer.value;
  int _index = 0;
  @override
  int get value => _index;
  int _count = 1;
  double get progress => _index / _count;

  void _releaseContact() {
    _touch = null;
    if (_contact == 0) return;
    _contact = 0;
    notifyListeners();
  }

  // Several input events can arrive between frames. Emit at most once per
  // vsync and converge on the last position independent of display rate.
  bool _sample(int index, int delta, Offset target, double pressure) {
    final dt = math.max(delta, 8000);
    final before = _pointer.value;
    final point =
        target == before || (target - before).distanceSquared < .000001
        ? target
        : Offset.lerp(before, target, 1 - math.exp(-dt / 65000))!;
    final idle = signals.pulse.idleFactor;
    final level = _idle.value - idle < .001
        ? idle
        : idle + (_idle.value - idle) * math.exp(-dt / 180000);
    final press = (pressure - _contact).abs() < .005
        ? pressure
        : pressure + (_contact - pressure) * math.exp(-dt / 80000);
    if (press == 0) _touch = null;
    if (_index != index ||
        point != before ||
        level != _idle.value ||
        press != _contact) {
      final redraw = _index != index || _count == 1;
      _index = index;
      _pointer.value = point;
      _idle.value = level;
      _contact = press;
      // Parallax can move projected surfaces at vsync. Keep expensive
      // wallpaper repaints on their original 20/30 Hz budget.
      if (redraw) notifyListeners();
    }
    return point == target && level == idle && press == pressure;
  }

  @override
  void dispose() {
    _pointer.dispose();
    _idle.dispose();
    super.dispose();
  }
}

/// The static path keeps the exact same child position with no clock, input
/// handlers or idle subscription. A zero period enables reactive light only.
class AmbientMotion extends StatefulWidget {
  const new({
    required this.animate,
    required this.builder,
    required this.child,
    this.period = const Duration(minutes: 1),
    this.fps = 20,
    this.paceIdleFrames = false,
    super.key,
  });
  final bool animate;
  final Duration period;
  final int fps;

  /// Wait for the next painted frame while the pointer and lighting are still.
  final bool paceIdleFrames;
  final Widget Function(AmbientFrame? frame, Widget child) builder;
  final Widget child;

  @override
  State<AmbientMotion> createState() => _AmbientMotionState();
}

class _AmbientMotionState extends MotionState<AmbientMotion> {
  AmbientFrame? _frame;
  WorkspacePulseController? _fallback;
  WorkspacePulseController? _subscribed;
  Ticker? _clock;
  Timer? _wake;
  double _refreshUs = 0;
  int _elapsed = 0;
  int _refreshOrigin = 0;
  int _last = 0;
  bool _easeIn = false;
  bool _observing = false;
  Offset _target = _center;
  Listenable? _editor;
  final _pointers = <int>{};
  int? _contactPointer;
  Duration? _lastPress;
  Timer? _resume;
  bool _quiet = false;

  @override
  bool get animate => widget.animate;
  bool get _reactive => widget.period == Duration.zero;

  @override
  void configureMotion() {
    if (motionEnabled) {
      final hz = widget.paceIdleFrames
          ? View.maybeOf(context)?.display.refreshRate ?? 0
          : 0;
      _refreshUs = hz > 0 ? Duration.microsecondsPerSecond / hz : 0;
      final pulse =
          context.read<WorkspacePulseController?>() ??
          (_fallback ??= WorkspacePulseController());
      final dark = Theme.of(context).brightness == Brightness.dark;
      final frame = _frame ??= AmbientFrame._();
      if (frame._signals?.pulse != pulse || frame.signals.isDark != dark) {
        frame._signals = AmbientSignals(
          isDark: dark,
          pointer: frame._pointer,
          pulse: pulse,
        );
        frame._idle.value = pulse.idleFactor;
      }
      frame._count = math.max(
        1,
        widget.period.inMicroseconds *
            widget.fps ~/
            Duration.microsecondsPerSecond,
      );
    }
  }

  @override
  void syncMotion() {
    if (motionActive != _observing) {
      _observing = motionActive;
      if (_observing) {
        HardwareKeyboard.instance.addHandler(_key);
        FocusManager.instance.addListener(_focusChanged);
        _focusChanged();
      } else {
        _detach();
      }
    }
    if (motionActive && !_quiet) _run();
  }

  void _run() {
    final frame = _frame!;
    final pulse = frame.signals.pulse;
    if (_subscribed != pulse) {
      _subscribed?.removeListener(_start);
      _subscribed = pulse == _fallback ? null : pulse;
      _subscribed?.addListener(_start);
    }
    if (!_reactive ||
        frame.idle.value != pulse.idleFactor ||
        frame.contact > 0 ||
        frame.signals.pointer.value != _target) {
      _start();
    }
  }

  void _start() {
    if (_quiet || !_observing) return;
    final clock = _clock ??= createTicker(_tick);
    // Keep the wait marker until the next tick, even when input ended it.
    _wake?.cancel();
    clock.muted = false;
    if (clock.isActive) return;
    _last = 0;
    _refreshOrigin = 0;
    clock.start();
  }

  void _stop() {
    _subscribed?.removeListener(_start);
    _subscribed = null;
    _wake?.cancel();
    _wake = null;
    _clock?.stop();
    _contactPointer = null;
    _frame?._releaseContact();
    _easeIn = true;
  }

  // Integrate a linear speed ramp from 25% to full speed. A long absence
  // never advances the simulation, even if the application itself kept ticking.
  int _time(int us) {
    if (!_easeIn) return us;
    const ramp = 400000;
    return us < ramp ? us ~/ 4 + 3 * us * us ~/ (8 * ramp) : us - 3 * ramp ~/ 8;
  }

  // A new gesture gets one refresh of smoothing, excluding skipped idle
  // time. Round the two boundaries separately, as 120 Hz refreshes alternate
  // between 8333 and 8334 µs. Rounding the interval shifts the first pixels.
  int _sampleDelta(int now, int delta) {
    if (_wake == null || _refreshUs == 0) return delta;
    final n = (now / _refreshUs).round();
    final last = (n * _refreshUs).floor() - ((n - 1) * _refreshUs).floor();
    return math.min(delta, last);
  }

  int _idleSkip(int now, int remaining) {
    final skip = (remaining - 2) ~/ _refreshUs;
    // 30 Hz lands between integer microseconds. An aligned 90 Hz
    // display reaches 33,333 µs one refresh before a step at 33,334.
    // Predict both boundaries only on that known refresh grid. Stay
    // conservative after a resume or an irregular frame.
    final next = skip + 1;
    if (next * _refreshUs >= remaining + 1) return skip;
    final current = (now / _refreshUs).round();
    if ((current * _refreshUs).floor() != now) return skip;
    final predicted = ((current + next) * _refreshUs).floor();
    return predicted < now + remaining ? next : skip;
  }

  void _tick(Duration elapsed) {
    // Integer microseconds avoid a repeated 50 ms frame at the loop seam.
    final now = elapsed.inMicroseconds;
    final delta = now - _last;
    // A stall spanning multiple wallpaper steps breaks the display phase.
    // Anchor future refreshes to this tick without resetting the animation.
    if (delta * widget.fps >= 2 * Duration.microsecondsPerSecond) {
      _refreshOrigin = now;
    }
    final displayTime = now - _refreshOrigin;
    if (!_reactive) {
      _elapsed =
          (_elapsed + _time(now) - _time(_last)) % widget.period.inMicroseconds;
    }
    _last = now;
    final index = _elapsed * widget.fps ~/ Duration.microsecondsPerSecond;
    final sampleUs = _sampleDelta(displayTime, delta);
    _wake?.cancel();
    _wake = null;
    final settled = _frame!._sample(
      index,
      sampleUs,
      _target,
      _contactPointer == null ? 0 : .55,
    );
    if (!settled) return;
    if (_reactive) {
      _clock!.stop();
    } else if (_refreshUs > 0) {
      // A resumed clock need not line up with vsync. At 60 Hz, for example,
      // a sample due in 35 ms can only appear on the third refresh. Wake
      // just after the second, not early enough to draw it again. Allow
      // for rounding to integer microseconds at both frame boundaries.
      final next =
          ((index + 1) * Duration.microsecondsPerSecond + widget.fps - 1) ~/
          widget.fps;
      final skip = _idleSkip(displayTime, next - _elapsed);
      if (skip < 1) return;
      final wait = ((skip + .25) * _refreshUs).floor();
      _clock!.muted = true;
      _wake = Timer(Duration(microseconds: wait), _start);
    }
  }

  void _rest() {
    if (!_observing) return;
    if (!_quiet) {
      _quiet = true;
      _stop();
      _frame!.signals.pulse.touch();
    }
    _resume?.cancel();
    if (_pointers.isNotEmpty) return;
    _resume = Timer(const Duration(seconds: 2), () {
      _quiet = false;
      _run();
    });
  }

  bool _key(KeyEvent event) {
    if (event is! KeyUpEvent) _rest();
    return false;
  }

  void _editorChanged() {
    // Variable highlighting also notifies when colors are resolved during
    // build. Only real input should pause the scene or notify its provider.
    if (WidgetsBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      _rest();
    }
  }

  void _focusChanged() {
    if (!_observing) return;
    // Theme changes can reparent the still-focused editor under a new
    // wallpaper. Its old context is deactivated until this build finishes.
    final binding = WidgetsBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) => _focusChanged());
      return;
    }
    final focus = FocusManager.instance.primaryFocus?.context;
    // Both text input protocols expose a Listenable. Observe the change only,
    // without reading any request, response or composing text.
    final Listenable? editor = focus != null && focus.mounted
        ? focus
                  .findAncestorStateOfType<EditableTextState>()
                  ?.widget
                  .controller ??
              focus.findAncestorWidgetOfExactType<CodeEditor>()?.controller
        : null;
    if (identical(editor, _editor)) return;
    _editor?.removeListener(_editorChanged);
    _editor = editor;
    _editor?.addListener(_editorChanged);
  }

  bool _drivesPointer(PointerEvent event) =>
      event.kind == PointerDeviceKind.mouse ||
      event.kind == PointerDeviceKind.stylus;

  Offset _position(PointerEvent event) {
    final size = context.size;
    if (size == null || size.isEmpty) return _center;
    return Offset(
      (event.localPosition.dx / size.width).clamp(0, 1),
      (event.localPosition.dy / size.height).clamp(0, 1),
    );
  }

  void _hover(PointerEvent event) {
    if (!motionActive || !_drivesPointer(event)) return;
    _target = _position(event);
    _frame!.signals.pulse.touch();
    _start();
  }

  void _down(PointerDownEvent event) {
    if (!motionActive) return;
    _pointers.add(event.pointer);
    _frame!.signals.pulse.touch();
    final previous = _lastPress;
    _lastPress = event.timeStamp;
    if (_quiet ||
        (previous != null &&
            event.timeStamp - previous < const Duration(milliseconds: 600))) {
      _rest();
    } else if (_reactive) {
      _contactPointer = event.pointer;
      if (_drivesPointer(event)) {
        _target = _position(event);
      } else {
        _frame!._touch = _position(event);
      }
      _start();
    }
  }

  void _release(PointerEvent event) {
    if (!_pointers.remove(event.pointer)) return;
    if (_contactPointer == event.pointer) _contactPointer = null;
    if (_quiet) {
      _rest();
    } else if (_reactive) {
      _start();
    }
  }

  void _detach() {
    _observing = false;
    HardwareKeyboard.instance.removeHandler(_key);
    FocusManager.instance.removeListener(_focusChanged);
    _editor?.removeListener(_editorChanged);
    _editor = null;
    _pointers.clear();
    _lastPress = null;
    _target = _center;
    _resume?.cancel();
    _quiet = false;
    _stop();
  }

  @override
  void dispose() {
    if (_observing) _detach();
    _clock?.dispose();
    _frame?.dispose();
    _fallback?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: motionEnabled ? _down : null,
    onPointerMove: motionEnabled
        ? (event) {
            if (_pointers.contains(event.pointer)) _rest();
          }
        : null,
    onPointerUp: motionEnabled ? _release : null,
    onPointerCancel: motionEnabled ? _release : null,
    onPointerSignal: motionEnabled
        ? (event) {
            if (motionActive && event is PointerScrollEvent) _rest();
          }
        : null,
    onPointerPanZoomStart: motionEnabled
        ? (event) {
            if (!motionActive) return;
            _pointers.add(event.pointer);
            _rest();
          }
        : null,
    onPointerPanZoomEnd: motionEnabled ? _release : null,
    child: MouseRegion(
      onHover: motionEnabled ? _hover : null,
      onExit: motionEnabled
          ? (_) {
              _target = _center;
              _start();
            }
          : null,
      child: widget.builder(motionEnabled ? _frame : null, widget.child),
    ),
  );
}
