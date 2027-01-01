// Native-only auto-update gate: the SOLE importer of package:updat and
// package_info_plus; one of the io-gated (*_io.dart) importers of dart:io and
// path_provider (the web-safety gate — see update_gate.dart's conditional
// export to update_gate_stub.dart on web).
// Stable releases configured by tool/update_pilot/macos_release.py use
// Sparkle for both startup and manual checks. It owns installation.
// Compatibility macOS builds open the browser, save the workspace and quit
// after the OS accepts the asset URL (a file downloaded by
// this sandboxed, unsigned app carries a strict com.apple.quarantine flag
// that Gatekeeper reports as "damaged", and the sandbox forbids clearing it);
// Signed Windows/Linux builds exclusively use SignedUpdateGate.
// Compatibility builds use updat to download to the Downloads folder, then
// launch the installer and quit (finishInAppUpdate). See class doc below.

import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_update_kit/macos.dart';
import 'package:flutter_update_kit/supervisor.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/home/presentation/widgets/exit_flush_guard.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/updates/data/datasources/desktop_update_io.dart';
import 'package:getman/features/updates/domain/entities/release_info.dart';
import 'package:getman/features/updates/presentation/signed_update_gate_io.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:getman/features/updates/presentation/update_decision.dart';
import 'package:getman/features/updates/presentation/update_phase.dart';
import 'package:getman/features/updates/presentation/widgets/update_dialog.dart';
import 'package:getman/features/updates/presentation/widgets/update_download_dialog.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:updat/updat.dart';
import 'package:url_launcher/url_launcher.dart';

/// Match the running app, including an Intel build running under Rosetta.
UpdatePlatform macosUpdatePlatform(Abi abi) => switch (abi) {
  Abi.macosArm64 || Abi.macosArm64e => UpdatePlatform.macosArm64,
  Abi.macosX64 => UpdatePlatform.macosX64,
  _ => throw UnsupportedError('Unsupported macOS ABI: $abi'),
};

/// Invisible widget mounted in `MainScreen`. Hosts one `UpdatWidget` for the
/// GitHub version *check* (and, on Windows/Linux, the in-app download),
/// bridges its callbacks into [UpdateController], and shows the themed
/// [UpdateDialog] / snackbars per the prompt decision.
///
/// Stable macOS releases use the authenticated native Sparkle installer.
/// Compatibility macOS builds hand the download to the user's browser (see
/// `_openDownloadInBrowser`), then the workspace is saved before quitting. The
/// browser exposes no download-progress signal. Windows/Linux:
/// updat downloads the installer (blocking [UpdateDownloadDialog], guarded by
/// a download-stall watchdog), then [finishInAppUpdate] saves the workspace,
/// launches the installer and quits.
class UpdateGate extends StatefulWidget {
  const new({
    super.key,
    this.flush = ExitFlushGuard.beforeUpdate,
    this.debugInstallsInApp,
    this.debugInstallerLauncher,
    this.debugQuit,
    this.debugDownloadTimeout,
    this.debugUseSparkle,
  });

  final Future<void> Function(BuildContext) flush;

  /// Test seams — widget tests run on a macOS host, so the Windows/Linux
  /// in-app flow is unreachable without overrides. All null in production.
  @visibleForTesting
  final bool? debugInstallsInApp;

  @visibleForTesting
  final bool? debugUseSparkle;

  @visibleForTesting
  final Future<void> Function(File installer)? debugInstallerLauncher;

  @visibleForTesting
  final void Function()? debugQuit;

  /// Overrides the download-stall watchdog's duration (production default:
  /// 10 minutes) so a fire path can be exercised deterministically in tests.
  @visibleForTesting
  final Duration? debugDownloadTimeout;

  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> {
  String? _currentVersion;
  Timer? _startupRetry;
  bool _checking = false;
  UpdateController? _nativeController;
  VoidCallback? _updatCheck;

  void _triggerCompatibility() {
    // A manual check can share the pending automatic result.
    if (mounted && !_checking) _updatCheck?.call();
  }

  bool get _useSparkle =>
      widget.debugUseSparkle ??
      Platform.isMacOS && const bool.fromEnvironment('GETMAN_SPARKLE');

  void _manualSparkleCheck() {
    // Several presses during startup share one interactive handoff. The
    // controller tracks the latest caller independently of startup policy.
    if (!mounted || _checking) return;
    _checking = true;
    unawaited(_checkSparkle(background: false));
  }

  Future<void> _checkSparkle({required bool background}) async {
    var failed = false;
    try {
      await MacUpdates.start();
      if (!mounted) return;
      // Sparkle takes over the UI once check() is called. Do not start an
      // interactive check on behalf of Settings after the user has left.
      if (!background && _nativeController?.manualStillCurrent != true) return;
      await MacUpdates.check(background: background);
    } on Object catch (error) {
      debugPrint('Sparkle check failed: $error');
      failed = true;
    } finally {
      if (!background && mounted) {
        _checking = false;
        final check = _nativeController?.finishCheck();
        if (failed) {
          check?.report(
            context.l10n.checkFailed,
            fallback: (text) => showAppSnackBar(context, text),
          );
        }
      }
    }
  }

  /// The installer download target, remembered by [_downloadLocationFor] so
  /// the finish/error paths can launch it or name it in messages.
  File? _installerFile;

  /// True from the user's "download and close" confirmation until the
  /// download resolves. Routes `_onStatus`'s readyToInstall/error into the
  /// in-app flow (a failed version *check* also emits `error` — this flag
  /// tells the two apart).
  bool _inAppDownloadInFlight = false;

  /// Prevents repeated browser handoffs while opening the URL or quitting.
  bool _browserDownloadInFlight = false;

  /// Whether the blocking [UpdateDownloadDialog] is on screen, so the error
  /// path pops exactly it and nothing else.
  bool _downloadDialogOpen = false;

  /// updat's real in-process downloader, captured from the chip builder.
  void Function()? _updatStartUpdate;

  /// Guards against updat's downloader (a single `http.get` with no timeout)
  /// stalling mid-transfer and leaving the non-dismissible
  /// [UpdateDownloadDialog] up forever. Started in [_startInAppDownload];
  /// cancelled synchronously by [_onStatus] on any terminal resolution
  /// (error/readyToInstall) and in [dispose]. On fire it defers its timeout
  /// verdict by one frame — updat reports completion only from its `build()`,
  /// so a download that finished while frames were paused (minimized window)
  /// must get a chance to land before being declared a stall (A6).
  Timer? _downloadWatchdog;

  bool get _installsInApp =>
      widget.debugInstallsInApp ?? (Platform.isWindows || Platform.isLinux);

  static const _appName = 'getman';

  /// Where to send the browser when no matching asset URL is known.
  static const _releasesUrl =
      'https://github.com/thiagomiranda3/Getman/releases/latest';

  bool get _supported =>
      Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  UpdatePlatform get _platform => Platform.isMacOS
      ? macosUpdatePlatform(Abi.current())
      : Platform.isWindows
      ? UpdatePlatform.windows
      : UpdatePlatform.linux;

  @override
  void initState() {
    super.initState();
    if (const bool.fromEnvironment('GETMAN_PORTABLE')) {
      unawaited(_confirmPortableStartup());
      return;
    }
    if (_supported) {
      final controller = context.read<UpdateController>()
        ..installsInApp = _installsInApp;
      if (_useSparkle) {
        _nativeController = controller;
        controller.triggerCheck = _manualSparkleCheck;
        if (context
            .read<SettingsBloc>()
            .state
            .settings
            .checkForUpdatesOnStartup) {
          unawaited(_checkSparkle(background: true));
        }
      }
      unawaited(_loadVersion());
    }
  }

  Future<void> _confirmPortableStartup() async {
    final tabs = context.read<TabsBloc>();
    final tree = context.read<CollectionsBloc>();
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    if (tree.state.isLoading) {
      await tree.stream.firstWhere((state) => !state.isLoading);
    }
    if (!mounted) return;
    if (tabs.state.isLoading || tabs.state.activeTab == null) {
      await tabs.stream.firstWhere(
        (state) => !state.isLoading && state.activeTab != null,
      );
    }
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    if (mounted) await reportHealthy();
  }

  @override
  void dispose() {
    final controller = _nativeController;
    if (controller != null &&
        (controller.triggerCheck == _manualSparkleCheck ||
            controller.triggerCheck == _triggerCompatibility)) {
      controller
        ..triggerCheck = null
        ..finishCheck()
        ..dismiss = null
        ..startUpdate = null;
    }
    _startupRetry?.cancel();
    _downloadWatchdog?.cancel();
    super.dispose();
  }

  Future<void> _loadVersion() async {
    final info = await PackageInfo.fromPlatform();
    if (!mounted) return;
    // Native version APIs can drop the prerelease suffix.
    final version = DesktopUpdate.enabled && DesktopUpdate.beta.isNotEmpty
        ? DesktopUpdate.beta
        : info.version;
    setState(() => _currentVersion = version);
    context.read<UpdateController>().setCurrentVersion(version);
  }

  @override
  Widget build(BuildContext context) {
    if (!_supported || _currentVersion == null || _useSparkle) {
      return const SizedBox.shrink();
    }
    if (DesktopUpdate.enabled) {
      return SignedUpdateGate(
        current: _currentVersion!,
        open: DesktopUpdate.open,
      );
    }
    final controller = context.read<UpdateController>();

    return UpdatWidget(
      currentVersion: _currentVersion!,
      appName: _appName,
      openOnDownload: false,
      getLatestVersion: () => _getLatestVersion(controller),
      getChangelog: (latestVer, appVer) async =>
          controller.cachedRelease?.changelog ?? '',
      // Used by updat's in-app downloader on Windows/Linux. On macOS the
      // browser hand-off means it's never invoked.
      getBinaryUrl: (_) async => controller.cachedRelease?.assetUrl ?? '',
      getDownloadFileLocation: _downloadLocationFor,
      callback: (status) => _onStatus(context, controller, status),
      updateChipBuilder:
          ({
            required context,
            required latestVersion,
            required appVersion,
            required status,
            required checkForUpdate,
            required openDialog,
            required startUpdate,
            required launchInstaller,
            required dismissUpdate,
          }) {
            // Capture the callbacks synchronously — plain field assignments,
            // no listener notification. `startUpdate` branches per platform:
            // Windows/Linux drive updat's own downloader in-app; macOS keeps
            // the browser hand-off. It is assigned last and with a block
            // body: a trailing `=> expr` in a cascade would bind the next
            // `..` to the closure's return value.
            _updatStartUpdate = startUpdate;
            _nativeController = controller;
            _updatCheck = checkForUpdate;
            controller
              ..triggerCheck = _triggerCompatibility
              ..dismiss = dismissUpdate
              ..startUpdate = () {
                return _installsInApp
                    ? _startInAppDownload()
                    : _openDownloadInBrowser(controller);
              };

            // Defer the notifying updateFromGate call out of build, mirroring
            // _onStatus, to avoid "markNeedsBuild called during build" when
            // updat rebuilds the chip while the UpdateDialog's AnimatedBuilder
            // is already listening.
            final mappedPhase = _mapPhase(status);
            final capturedLatest = latestVersion;
            final capturedChangelog = controller.cachedRelease?.changelog;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              controller.updateFromGate(
                phase: mappedPhase,
                latestVersion: capturedLatest,
                changelog: capturedChangelog,
              );
            });

            return const SizedBox.shrink();
          },
    );
  }

  /// Gates the network: skip the call entirely when auto-check is off and this
  /// isn't a manual check (a deliberate no-op — `updat` never calls `.then` in
  /// this case, so it's fine that this returns null rather than throwing).
  /// Returns the version string `updat` compares.
  ///
  /// A real check whose fetch fails (`fetchLatestRelease` returns null) MUST
  /// throw rather than return null: `updat`'s `updateValues` only acts inside
  /// `.then((latestVersion) { if (latestVersion != null...) ... })` — a null
  /// result is silently swallowed and `status` never becomes `error`. Throwing
  /// routes it through `updat`'s `.catchError`, which does set
  /// `status = UpdatStatus.error`, so `_onStatus` can surface the failure.
  Future<String?> _getLatestVersion(UpdateController controller) async {
    final settingsBloc = context.read<SettingsBloc>();
    final settings = settingsBloc.state.settings;
    if (!controller.manualInFlight && !settings.checkForUpdatesOnStartup) {
      return null;
    }
    _startupRetry?.cancel();
    _checking = true;
    try {
      // updat emits callbacks only for status changes seen by build. Allow
      // "checking" to render before a fast repeat check gets the same answer.
      if (controller.manualInFlight) {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return null;
      }
      final release = await controller.fetchLatestRelease(
        _platform,
        isCurrent: () => mounted,
      );
      if (!mounted) return null;
      if (release == null) {
        if (!controller.manualInFlight) {
          // Keep the spent timer as a one-retry limit for this session.
          // The normal check path re-reads preferences before any request.
          _startupRetry ??= Timer(const Duration(minutes: 5), () {
            if (mounted) controller.triggerCheck?.call();
          });
        }
        throw StateError(context.l10n.fetchReleaseFailed);
      }
      return release.version;
    } finally {
      _checking = false;
    }
  }

  /// Opens the release download in the user's default browser instead of
  /// fetching it in-process.
  ///
  /// A file written by this *sandboxed* app over the network is stamped with a
  /// strict `com.apple.quarantine` flag (agent = us) that macOS escalates into
  /// a "damaged and can't be opened" Gatekeeper block on our un-notarized app —
  /// even though the bytes are byte-identical to the GitHub asset. The sandbox
  /// forbids us from clearing that attribute ourselves (verified: `removexattr`
  /// fails with EPERM). A browser download instead carries a benign quarantine
  /// that opens normally, so we route the user there.
  Future<void> _openDownloadInBrowser(UpdateController controller) async {
    if (_browserDownloadInFlight || !mounted) return;
    _browserDownloadInFlight = true;
    final assetUrl = controller.cachedRelease?.assetUrl;
    final url = assetUrl ?? _releasesUrl;
    final uri = Uri.tryParse(url);
    var ok = false;
    if (uri != null) {
      try {
        ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } on Exception {
        ok = false;
      }
    }
    if (!mounted) return;
    if (ok && assetUrl != null) {
      // launchUrl confirms the OS handoff, not the browser's network transfer.
      // Keep the app alive when merely opening the fallback release page.
      try {
        await widget.flush(context);
      } on Object {
        if (!mounted) return;
        _browserDownloadInFlight = false;
        showAppSnackBar(context, ExitFlushGuard.updateFailureMessage(context));
        return;
      }
      if (mounted) (widget.debugQuit ?? _exitApp)();
      return;
    }
    _browserDownloadInFlight = false;
    showAppSnackBar(
      context,
      ok
          ? context.l10n.openingRelease
          : context.l10n.browserFailed(_releasesUrl),
    );
  }

  /// Computes (and remembers) where the installer download lands: the user's
  /// Downloads folder, falling back to the system temp dir when the platform
  /// reports none (some headless Linux setups; plugin-less tests — a widget
  /// test has no macOS/Windows/Linux platform channel wired up at all, so the
  /// call never replies rather than resolving null, hence the timeout below).
  /// Must never throw — updat calls it OUTSIDE its own try/catch, so an
  /// exception here would strand the status at `downloading` with the dialog
  /// up forever; the same goes for a hang, hence the bounded wait.
  Future<File> _downloadLocationFor(String? latestVersion) async {
    final url = context.read<UpdateController>().cachedRelease?.assetUrl ?? '';
    Directory? downloads;
    try {
      downloads = await getDownloadsDirectory().timeout(
        const Duration(seconds: 3),
      );
    } on Object {
      downloads = null;
    }
    final dir = downloads ?? Directory.systemTemp;
    final ext = url.contains('.') ? url.split('.').last : 'bin';
    final file = File(
      '${dir.path}${Platform.pathSeparator}$_appName-$latestVersion.$ext',
    );
    _installerFile = file;
    return file;
  }

  /// Confirmed in-app flow: block the UI with [UpdateDownloadDialog] and hand
  /// off to updat's downloader. Resolution arrives via [_onStatus]
  /// (readyToInstall → [_finishInAppUpdate]; error → pop + snackbar). A
  /// watchdog timer guards against the download stalling forever (see
  /// [_downloadWatchdog]).
  Future<void> _startInAppDownload() async {
    // Capture always precedes prompts today, so `_updatStartUpdate` should
    // never be null here — this guard just prevents a permanent blocking
    // modal if that ever stops being true.
    if (_updatStartUpdate == null) return;
    _inAppDownloadInFlight = true;
    _downloadDialogOpen = true;
    unawaited(
      UpdateDownloadDialog.show(context)
          .whenComplete(() => _downloadDialogOpen = false),
    );
    _downloadWatchdog = Timer(
      widget.debugDownloadTimeout ?? const Duration(minutes: 10),
      () {
        if (!_inAppDownloadInFlight || !mounted) return;
        // Don't declare the timeout straight from this wall-clock Timer:
        // updat reports readyToInstall/error only from its build(), so a
        // download that completed while frames were paused (window minimized
        // — GTK stops pumping frames; plausible on Windows too) is still
        // parked in a dirty element. Request a frame and re-check afterwards:
        // that frame's build delivers the parked status to `_onStatus`, which
        // clears `_inAppDownloadInFlight` synchronously (before any post-frame
        // callback runs), so a completed download is never misread as a
        // stall. If frames stay paused, the verdict simply waits until the
        // window is restored — a snackbar would be unseen until then anyway.
        WidgetsBinding.instance.ensureVisualUpdate();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_inAppDownloadInFlight || !mounted) return;
          _inAppDownloadInFlight = false;
          _popDownloadDialogIfOpen();
          showAppSnackBar(context, context.l10n.downloadTimeout);
          // If updat's downloader resolves after this fires, `_onStatus`'s
          // readyToInstall/error branches see `_inAppDownloadInFlight ==
          // false` and no-op, so a late completion is a harmless no-op rather
          // than reopening the dialog or launching a stale installer.
        });
      },
    );
    _updatStartUpdate?.call();
  }

  void _popDownloadDialogIfOpen() {
    if (!_downloadDialogOpen) return;
    _downloadDialogOpen = false;
    Navigator.of(context, rootNavigator: true).pop();
  }

  /// The download dialog blocks edits until the handoff succeeds or fails.
  Future<void> _finishInAppUpdate() async {
    final installer = _installerFile;
    if (installer == null) return;
    final launcher = widget.debugInstallerLauncher ?? launchDownloadedInstaller;
    final result = await finishInAppUpdate(
      launchInstaller: () => launcher(installer),
      flushWorkspace: () => widget.flush(context),
      isCurrent: () => mounted,
      quit: widget.debugQuit ?? _exitApp,
    );
    if (!mounted || result == UpdateFinishResult.quitting) return;
    _popDownloadDialogIfOpen();
    showAppSnackBar(
      context,
      result == UpdateFinishResult.saveFailed
          ? ExitFlushGuard.updateFailureMessage(context)
          : context.l10n.installerFailed(installer.path),
    );
  }

  static Never _exitApp() => exit(0);

  void _onStatus(
    BuildContext context,
    UpdateController controller,
    UpdatStatus status,
  ) {
    final mapped = _mapPhase(status);
    // Terminal in-app download bookkeeping runs NOW, not post-frame: this
    // callback (invoked from updat's build) is the only completion signal,
    // and the fired watchdog's deferred verdict re-checks
    // `_inAppDownloadInFlight` in this same frame's post-frame batch —
    // deferring the flip too would let it misread a completed download as a
    // stall and abandon the installer (A6). Plain field writes and
    // Timer.cancel are build-safe; everything that notifies or touches
    // context/Navigator stays post-frame below.
    final inAppTerminal =
        _inAppDownloadInFlight &&
        (mapped == UpdatePhase.readyToInstall || mapped == UpdatePhase.error);
    if (inAppTerminal) {
      _downloadWatchdog?.cancel();
      _inAppDownloadInFlight = false;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      controller.updateFromGate(phase: mapped);

      switch (mapped) {
        case UpdatePhase.available:
          _maybePrompt(context, controller);
        case UpdatePhase.upToDate:
          controller.finishCheck()?.report(
            context.l10n.upToDate,
            fallback: (text) => showAppSnackBar(context, text, routine: true),
          );
        case UpdatePhase.error:
          if (inAppTerminal) {
            // The in-app download failed (not a version check): unblock the
            // UI and keep the app running.
            _popDownloadDialogIfOpen();
            showAppSnackBar(context, context.l10n.downloadFailed);
          } else if (controller.manualInFlight) {
            // A failed *check* only matters to surface when the user
            // explicitly pressed "Check for updates"; background checks stay
            // quiet.
            controller.finishCheck()?.report(
              context.l10n.checkFailed,
              fallback: (text) => showAppSnackBar(context, text),
            );
          }
        case UpdatePhase.readyToInstall:
          if (inAppTerminal) {
            unawaited(_finishInAppUpdate());
          }
        // downloading is surfaced by the blocking dialog _startInAppDownload
        // already pushed; the rest need no side effects.
        case UpdatePhase.idle:
        case UpdatePhase.checking:
        case UpdatePhase.downloading:
        case UpdatePhase.dismissed:
          break;
      }
    });
  }

  void _maybePrompt(BuildContext context, UpdateController controller) {
    final settings = context.read<SettingsBloc>().state.settings;
    // Source the version from the synchronously-cached release (set during the
    // fetch, before any updat status callback) rather than `latestVersion`,
    // which is only populated by a separate post-frame callback and may not be
    // set yet when this prompt decision runs.
    final latest =
        controller.cachedRelease?.version ?? controller.latestVersion;
    final manual = controller.finishCheck();
    final prompt = shouldPromptForUpdate(
      autoCheck: settings.checkForUpdatesOnStartup,
      latest: latest,
      current: _currentVersion!,
      skipped: settings.skippedUpdateVersion,
      manual: manual != null,
    );
    if (!prompt || latest == null) return;
    if (manual?.isCurrent != true) {
      controller.announceUpdate(latest);
      return;
    }
    unawaited(
      UpdateDialog.show(
        context,
        latestVersion: latest,
        currentVersion: _currentVersion!,
        changelog: controller.cachedRelease?.changelog,
        controller: controller,
        settingsBloc: context.read<SettingsBloc>(),
      ),
    );
  }

  UpdatePhase _mapPhase(UpdatStatus s) => switch (s) {
    UpdatStatus.idle => UpdatePhase.idle,
    UpdatStatus.checking => UpdatePhase.checking,
    UpdatStatus.available => UpdatePhase.available,
    UpdatStatus.availableWithChangelog => UpdatePhase.available,
    UpdatStatus.upToDate => UpdatePhase.upToDate,
    UpdatStatus.error => UpdatePhase.error,
    UpdatStatus.downloading => UpdatePhase.downloading,
    UpdatStatus.readyToInstall => UpdatePhase.readyToInstall,
    UpdatStatus.dismissed => UpdatePhase.dismissed,
  };
}

/// Keep the editor alive on failure or when this session has gone away.
enum UpdateFinishResult { quitting, saveFailed, launchFailed, disposed }

/// Saving does not close the blocs. Even if the installer cannot launch,
/// edits and further save attempts remain available.
@visibleForTesting
Future<UpdateFinishResult> finishInAppUpdate({
  required Future<void> Function() launchInstaller,
  required Future<void> Function() flushWorkspace,
  required void Function() quit,
  bool Function()? isCurrent,
}) async {
  try {
    await flushWorkspace();
  } on Object {
    return UpdateFinishResult.saveFailed;
  }
  if (isCurrent?.call() == false) return UpdateFinishResult.disposed;
  try {
    await launchInstaller();
  } on Object {
    return UpdateFinishResult.launchFailed;
  }
  if (isCurrent?.call() == false) return UpdateFinishResult.disposed;
  quit();
  return UpdateFinishResult.quitting;
}

/// Launches the downloaded installer. Windows: start the Inno Setup `.exe`
/// detached. Linux: `chmod +x` first, then start the AppImage detached — a
/// fresh download has no execute bit, so a plain file-open would not run it.
/// Throws on failure so [finishInAppUpdate] can keep the app alive.
@visibleForTesting
Future<void> launchDownloadedInstaller(File installer) async {
  if (Platform.isLinux) {
    final chmod = await Process.run('chmod', ['+x', installer.path]);
    if (chmod.exitCode != 0) {
      throw ProcessException(
        'chmod',
        ['+x', installer.path],
        chmod.stderr.toString(),
        chmod.exitCode,
      );
    }
  }
  await Process.start(
    installer.path,
    const <String>[],
    mode: ProcessStartMode.detached,
  );
}
