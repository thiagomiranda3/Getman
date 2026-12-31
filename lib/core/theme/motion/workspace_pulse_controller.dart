// WorkspacePulseController: app-wide idle/presence rhythm signal for
// ambient backgrounds. idleFactor ramps 0 (active) -> 1 (fully idle) via a
// 1s timer that only runs while something is listening (started in
// addListener, cancelled when fully idle or the last listener leaves).
// touch() resets idle on user interaction.
import 'dart:async';

import 'package:flutter/foundation.dart';

/// App-wide idle/presence rhythm signal for ambient backgrounds.
///
/// Tracks how long the workspace has been quiet ([idleFactor]: 0 = active,
/// 1 = fully idle) so ambient painters can dim/slow during inactivity.
/// A low-frequency timer drives the idle ramp; it only runs while something
/// is listening (started in [addListener], cancelled when the last listener
/// leaves), so it never wakes the app when no animated ambient is mounted
/// (e.g. reduceEffects or a calm theme).
class WorkspacePulseController extends ChangeNotifier {
  new({this._tickInterval = const Duration(seconds: 1)});

  final Duration _tickInterval;
  Timer? _timer;

  // 0..1 idle ramp; rises one step per tick, resets on touch.
  int _idleTicks = 0;
  static const _fullIdle = 30;

  double get idleFactor => _idleTicks / _fullIdle;

  /// Whether any listener is currently subscribed. Exposed for tests that need
  /// to verify ambient painters subscribe (and unsubscribe) to the controller.
  @visibleForTesting
  bool get debugHasListeners => hasListeners;

  /// User interacted (pointer/click) — clear idle.
  void touch() {
    if (_idleTicks == 0) return;
    _idleTicks = 0;
    _syncTimer();
    notifyListeners();
  }

  /// One idle step. Driven by the internal timer; exposed for tests.
  @visibleForTesting
  void tick() {
    if (_idleTicks >= _fullIdle) return;
    _idleTicks++;
    _syncTimer();
    notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _syncTimer();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    _syncTimer();
  }

  void _syncTimer() {
    if (!hasListeners || _idleTicks == _fullIdle) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(_tickInterval, (_) => tick());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
