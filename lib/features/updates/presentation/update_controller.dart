// Web-safe command bus shared by the io-only update gate, the update dialog,
// and the Settings "Check for updates" button; see class doc below.

import 'package:flutter/foundation.dart';
import 'package:getman/features/updates/domain/entities/release_info.dart';
import 'package:getman/features/updates/domain/repositories/update_repository.dart';
import 'package:getman/features/updates/presentation/update_phase.dart';

/// A manual request can share a running startup check. Leaving its origin
/// only withdraws the invitation to interrupt, not the request or its policy.
class ManualUpdateCheck {
  new({this._isCurrent, this._onMessage});

  bool Function()? _isCurrent;
  ValueChanged<String>? _onMessage;

  bool get isCurrent => _isCurrent?.call() ?? true;

  void leave() {
    // A slow publisher must not keep a disposed Settings subtree alive.
    _isCurrent = () => false;
    _onMessage = null;
  }

  void report(String message, {required ValueChanged<String> fallback}) {
    if (isCurrent) (_onMessage ?? fallback)(message);
  }
}

/// Shared command bus between the (io-only) update gate, the themed update
/// dialog, and the Settings "Check for updates" button. Holds the cached
/// release + display version and the gate's action callbacks. Web-safe (no
/// `updat`/`dart:io` import); exposed to the widget tree via `ChangeNotifierProvider`.
class UpdateController extends ChangeNotifier {
  new(this._repository);

  final UpdateRepository _repository;

  String? currentVersion;
  String? latestVersion;
  String? changelog;
  UpdatePhase phase = UpdatePhase.idle;
  ManualUpdateCheck? _manual;
  bool get manualInFlight => _manual != null;

  /// The native updater owns the dialog once the handoff starts.
  bool get manualStillCurrent => _manual?.isCurrent ?? false;
  ReleaseInfo? cachedRelease;

  // A passive startup notice grants no permission to download or install.
  // The Settings button always checks again, including signed eligibility.
  String? _backgroundVersion;
  String? get backgroundVersion => _backgroundVersion;

  void announceUpdate(String version) {
    if (_backgroundVersion == version) return;
    _backgroundVersion = version;
    notifyListeners();
  }

  /// True when this platform installs updates in-app (Windows/Linux: download
  /// to the Downloads folder, then auto-launch + quit) rather than handing
  /// the download to the browser (macOS, web). Set once by the io gate at
  /// startup — a plain field, no [notifyListeners] needed.
  bool installsInApp = false;

  // Set by the gate each build (captured from `updat`'s builder callbacks).
  VoidCallback? triggerCheck;
  Future<void> Function()? startUpdate;
  VoidCallback? dismiss;

  Future<ReleaseInfo?> fetchLatestRelease(
    UpdatePlatform platform, {
    bool Function()? isCurrent,
  }) async {
    final release = await _repository.fetchLatestRelease(platform);
    // The controller can outlive the gate that requested this release.
    if (isCurrent?.call() ?? true) cachedRelease = release;
    return release;
  }

  /// An explicit check bypasses startup preferences and version skips.
  /// Only the latest caller can receive a shared check's result.
  void checkNow({ManualUpdateCheck? from}) {
    _manual = from ?? ManualUpdateCheck();
    if (_backgroundVersion != null) {
      _backgroundVersion = null;
      notifyListeners();
    }
    triggerCheck?.call();
  }

  ManualUpdateCheck? finishCheck() {
    final check = _manual;
    _manual = null;
    return check;
  }

  void setCurrentVersion(String version) {
    if (currentVersion == version) return;
    currentVersion = version;
    notifyListeners();
  }

  void updateFromGate({
    UpdatePhase? phase,
    String? latestVersion,
    String? changelog,
  }) {
    var changed = false;
    if (phase != null && phase != this.phase) {
      this.phase = phase;
      changed = true;
    }
    // Null params mean "unchanged" (e.g. the gate's phase-only `_onStatus`
    // call). Without this guard, a phase-only update wipes the version +
    // changelog the chip builder set — which left `_maybePrompt` reading a null
    // version and silently suppressing the update dialog.
    if (latestVersion != null && latestVersion != this.latestVersion) {
      this.latestVersion = latestVersion;
      changed = true;
    }
    if (changelog != null && changelog != this.changelog) {
      this.changelog = changelog;
      changed = true;
    }
    if (changed) notifyListeners();
  }
}
