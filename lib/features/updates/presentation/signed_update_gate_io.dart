// One owner for checks, app-specific consent and the signed installer.
// A failed stage, save or handoff leaves the editor and its blocs usable.
import 'dart:async';
import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_update_kit/flutter_update_kit.dart'
    show UpdateSpaceException, UpdateStorageBusy;
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/home/presentation/widgets/exit_flush_guard.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/updates/domain/entities/release_info.dart';
import 'package:getman/features/updates/domain/repositories/signed_update_session.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:getman/features/updates/presentation/update_decision.dart';
import 'package:getman/features/updates/presentation/update_phase.dart';
import 'package:getman/features/updates/presentation/widgets/update_dialog.dart';
import 'package:getman/features/updates/presentation/widgets/update_download_dialog.dart';
import 'package:getman/l10n/l10n.dart';

class SignedUpdateGate extends StatefulWidget {
  const new({
    required this.current,
    required this.open,
    this.flush = ExitFlushGuard.beforeUpdate,
    this.quit,
    super.key,
  });

  final String current;
  final Future<SignedUpdateSession> Function(String) open;
  final Future<void> Function(BuildContext) flush;
  final VoidCallback? quit;

  @override
  State<SignedUpdateGate> createState() => _SignedUpdateGateState();
}

class _SignedUpdateGateState extends State<SignedUpdateGate> {
  late final UpdateController _controller;
  SignedUpdateSession? _session;
  Timer? _retry;
  bool _checking = false;
  bool _prompting = false;
  bool _installing = false;

  @override
  void initState() {
    super.initState();
    _controller = context.read<UpdateController>()
      ..installsInApp = true
      ..triggerCheck = _trigger;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _trigger();
    });
  }

  void _trigger() {
    if (!mounted) return;
    if (_prompting || _installing) {
      _controller.finishCheck();
      return;
    }
    if (_checking) return;
    if (!_controller.manualInFlight &&
        !context.read<SettingsBloc>().state.settings.checkForUpdatesOnStartup) {
      return;
    }
    _retry?.cancel();
    unawaited(_check());
  }

  Future<void> _check() async {
    _checking = true;
    _controller.updateFromGate(phase: UpdatePhase.checking);
    try {
      final session = _session ?? await widget.open(widget.current);
      if (!mounted) {
        await session.close();
        return;
      }
      _session = session;
      final offer = await session.check(manual: _controller.manualInFlight);
      if (!mounted) return;
      final manual = _controller.finishCheck();
      _controller
        ..cachedRelease = offer
        ..latestVersion = offer?.version
        ..changelog = offer?.changelog
        ..updateFromGate(
          phase: offer == null ? UpdatePhase.upToDate : UpdatePhase.available,
        );
      if (offer == null) {
        manual?.report(
          context.l10n.upToDate,
          fallback: (text) => showAppSnackBar(context, text, routine: true),
        );
        return;
      }
      final settings = context.read<SettingsBloc>();
      final preferences = settings.state.settings;
      if (!shouldPromptForUpdate(
        autoCheck: preferences.checkForUpdatesOnStartup,
        latest: offer.version,
        current: widget.current,
        skipped: offer.mandatory ? null : preferences.skippedUpdateVersion,
        manual: manual != null,
      )) {
        return;
      }
      if (!offer.mandatory && manual?.isCurrent != true) {
        _controller.announceUpdate(offer.version);
        return;
      }
      _prompting = true;
      _controller.startUpdate = () => _install(session, offer);
      try {
        await UpdateDialog.show(
          context,
          latestVersion: offer.version,
          currentVersion: widget.current,
          changelog: offer.changelog,
          controller: _controller,
          settingsBloc: settings,
          signed: true,
          mandatory: offer.mandatory,
        );
      } finally {
        _prompting = false;
        if (mounted) _controller.startUpdate = null;
      }
    } on Object catch (error) {
      if (!mounted) return;
      final manual = _controller.finishCheck();
      _controller
        ..cachedRelease = null
        ..updateFromGate(phase: UpdatePhase.error);
      if (manual != null) {
        manual.report(
          _message(context.l10n, error, checking: true),
          fallback: (text) => showAppSnackBar(context, text),
        );
      } else {
        _retry ??= Timer(const Duration(minutes: 5), _trigger);
      }
    } finally {
      _checking = false;
    }
  }

  // Never show raw exceptions, signed URLs, local paths or key material.
  String _message(
    AppLocalizations text,
    Object error, {
    required bool checking,
  }) => switch (error) {
    UpdateSpaceException() => text.updateNoSpace,
    UpdateStorageBusy() => text.updateBusy,
    FileSystemException() => text.updateFiles,
    FormatException() => text.updateNotVerified,
    TimeoutException() when !checking => text.downloadTimeout,
    SocketException() ||
    HttpException() ||
    TimeoutException() => text.updateOffline,
    _ => checking ? text.checkFailed : text.signedUpdateFailed,
  };

  Future<void> _install(SignedUpdateSession session, ReleaseInfo offer) async {
    if (!mounted ||
        !_prompting ||
        _installing ||
        !identical(_controller.cachedRelease, offer)) {
      return;
    }
    _installing = true;
    _controller.updateFromGate(phase: UpdatePhase.downloading);
    final progress = ValueNotifier<UpdateTransfer?>(null);
    var tracking = true;
    final navigator = Navigator.of(context, rootNavigator: true);
    final dialog = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => UpdateDownloadDialog(progress: progress),
    );
    navigator.push(dialog);
    final messages = context.l10n;
    try {
      await session
          .stage(offer, (value) {
            if (mounted && tracking) progress.value = value;
          })
          .timeout(
            const Duration(minutes: 10),
            onTimeout: () {
              session.cancel();
              throw TimeoutException('Update transfer expired');
            },
          );
      if (!mounted) return;
      _controller.updateFromGate(phase: UpdatePhase.readyToInstall);
      try {
        await widget.flush(context);
      } on Object {
        if (!mounted) return;
        _controller.updateFromGate(phase: UpdatePhase.error);
        showAppSnackBar(context, ExitFlushGuard.updateFailureMessage(context));
        return;
      }
      if (!mounted) return;
      await session.install(offer);
      final quit = widget.quit;
      if (quit == null) exit(0);
      quit();
    } on Object catch (error) {
      if (!mounted) return;
      _controller.updateFromGate(phase: UpdatePhase.error);
      showAppSnackBar(context, _message(messages, error, checking: false));
    } finally {
      tracking = false;
      _installing = false;
      if (dialog.isActive) navigator.removeRoute(dialog);
      progress.dispose();
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    if (_controller.triggerCheck == _trigger) {
      _controller
        ..triggerCheck = null
        ..finishCheck()
        ..startUpdate = null;
    }
    _session?.cancel();
    unawaited(_session?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
