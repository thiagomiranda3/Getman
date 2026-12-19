// SettingsBloc: one handler per Update* event, each clamping where needed
// then saving + emitting synchronously (persistence failures are logged,
// never block the UI update).
//
// Gotchas: there is NO LoadSettings event -- settings load synchronously at
// boot and are injected as initialSettings (don't add a load event without
// also changing boot). Client-cert / workspace / git-identity fields are
// passed explicitly rather than via a sentinel, so callers send the whole
// current group with one field changed (null clears that one field).

import 'dart:developer';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';

/// Lower bound for `historyLimit` — 0 or negative would cause the trim loop
/// in `HistoryLocalDataSourceImpl.addToHistory` to drop the just-added entry.
const int _historyLimitMin = 1;

class SettingsBloc extends Bloc<SettingsEvent, SettingsState> {
  new({required this._saveSettingsUseCase, SettingsEntity? initialSettings})
    : super(
        SettingsState(settings: initialSettings ?? const SettingsEntity()),
      ) {
    on<UpdateDarkMode>(
      (e, emit) => _apply(emit, (s) => s.copyWith(isDarkMode: e.isDarkMode)),
    );
    on<UpdateCompactMode>(
      (e, emit) =>
          _apply(emit, (s) => s.copyWith(isCompactMode: e.isCompactMode)),
    );
    on<UpdateVerticalLayout>(
      (e, emit) =>
          _apply(emit, (s) => s.copyWith(isVerticalLayout: e.isVerticalLayout)),
    );
    on<UpdateHistoryLimit>(
      (e, emit) => _apply(
        emit,
        (s) => s.copyWith(
          historyLimit: e.historyLimit < _historyLimitMin
              ? _historyLimitMin
              : e.historyLimit,
        ),
      ),
    );
    on<UpdateSaveResponseInHistory>(
      (e, emit) =>
          _apply(emit, (s) => s.copyWith(saveResponseInHistory: e.save)),
    );
    on<UpdateAlwaysPrettifyLargeResponses>(
      (e, emit) => _apply(
        emit,
        (s) => s.copyWith(alwaysPrettifyLargeResponses: e.value),
      ),
    );
    on<UpdateResponseHistoryLimit>(
      (e, emit) => _apply(
        emit,
        (s) => s.copyWith(responseHistoryLimit: _clampHistoryDepth(e.limit)),
      ),
    );
    on<UpdateSaveLargeResponsesInHistory>(
      (e, emit) =>
          _apply(emit, (s) => s.copyWith(saveLargeResponsesInHistory: e.value)),
    );
    on<UpdateTabSplitRatio>(
      (e, emit) => _apply(emit, (s) => s.copyWith(tabSplitRatio: e.ratio)),
    );
    on<UpdateSplitRatio>(
      (e, emit) => _apply(emit, (s) => s.copyWith(splitRatio: e.ratio)),
    );
    on<UpdateSideMenuWidth>(
      (e, emit) => _apply(emit, (s) => s.copyWith(sideMenuWidth: e.width)),
    );
    on<UpdateLanguageCode>(
      (e, emit) =>
          _apply(emit, (s) => s.copyWith(languageCode: e.languageCode)),
    );
    on<UpdateThemeId>(
      (e, emit) => _apply(emit, (s) => s.copyWith(themeId: e.themeId)),
    );
    on<UpdateActiveEnvironmentId>(
      (e, emit) => _apply(emit, (s) => s.copyWith(activeEnvironmentId: e.id)),
    );
    on<UpdateConnectTimeout>(
      (e, emit) => _apply(
        emit,
        (s) => s.copyWith(connectTimeoutMs: _clampTimeout(e.ms)),
      ),
    );
    on<UpdateSendTimeout>(
      (e, emit) =>
          _apply(emit, (s) => s.copyWith(sendTimeoutMs: _clampTimeout(e.ms))),
    );
    on<UpdateReceiveTimeout>(
      (e, emit) => _apply(
        emit,
        (s) => s.copyWith(receiveTimeoutMs: _clampTimeout(e.ms)),
      ),
    );
    on<UpdateFollowRedirects>(
      (e, emit) => _apply(emit, (s) => s.copyWith(followRedirects: e.value)),
    );
    on<UpdateMaxRedirects>(
      (e, emit) => _apply(
        emit,
        (s) => s.copyWith(maxRedirects: _clampRedirects(e.value)),
      ),
    );
    on<UpdateVerifySsl>(
      (e, emit) => _apply(emit, (s) => s.copyWith(verifySsl: e.value)),
    );
    on<UpdateProxyUrl>(
      (e, emit) => _apply(emit, (s) => s.copyWith(proxyUrl: e.url)),
    );
    // Each cert field is passed explicitly so null clears it (no sentinel).
    on<UpdateClientCertificate>(
      (e, emit) => _apply(
        emit,
        (s) => s.copyWith(
          clientCertPath: e.certPath,
          clientKeyPath: e.keyPath,
          clientCertPassphrase: e.passphrase,
        ),
      ),
    );
    on<BindClientCertificate>(
      (event, emit) => _apply(emit, (s) {
        if (s.clientCertificates.any(
          (c) => c.authority == event.identity.authority,
        )) {
          return s;
        }
        final next = s.copyWith(
          clientCertificates: [...s.clientCertificates, event.identity],
        );
        return event.undo
            ? next
            : next.copyWith(
                clientCertPath: null,
                clientKeyPath: null,
                clientCertPassphrase: null,
              );
      }),
    );
    on<UnbindClientCertificate>(
      (event, emit) => _apply(
        emit,
        (s) => s.copyWith(
          clientCertificates: [
            for (final cert in s.clientCertificates)
              if (cert.authority != event.authority) cert,
          ],
        ),
      ),
    );
    // The bookmark is always set in lockstep with the path (both null on
    // disconnect), so pass it explicitly rather than via the copyWith sentinel.
    on<UpdateWorkspacePath>(
      (e, emit) => _apply(
        emit,
        (s) => s.copyWith(workspacePath: e.path, workspaceBookmark: e.bookmark),
      ),
    );
    on<UpdateCheckForUpdatesOnStartup>(
      (e, emit) =>
          _apply(emit, (s) => s.copyWith(checkForUpdatesOnStartup: e.enabled)),
    );
    on<SetSkippedUpdateVersion>(
      (e, emit) =>
          _apply(emit, (s) => s.copyWith(skippedUpdateVersion: e.version)),
    );
    // Both fields are passed explicitly (null clears them) so callers send
    // the whole current pair with one changed, matching
    // UpdateClientCertificate.
    on<UpdateGitIdentity>(
      (e, emit) => _apply(
        emit,
        (s) => s.copyWith(gitUserName: e.name, gitUserEmail: e.email),
      ),
    );
  }
  final SaveSettingsUseCase _saveSettingsUseCase;

  // 0 disables the timeout (Dio treats Duration.zero as no limit); never
  // negative.
  static int _clampTimeout(int ms) => ms < 0 ? 0 : ms;

  // Min 1: dart:io throws "Redirect limit exceeded" on the first 3xx when
  // maxRedirects is 0 while followRedirects is on (it has no "0 = don't follow"
  // semantic — disable redirects via the FOLLOW REDIRECTS toggle instead).
  static int _clampRedirects(int v) => v < 1 ? 1 : v;

  /// Response-history depth: 0 disables the feature, capped at 50 to bound the
  /// per-tab storage footprint.
  static int _clampHistoryDepth(int v) => v.clamp(0, 50);

  Future<void> _apply(
    Emitter<SettingsState> emit,
    SettingsEntity Function(SettingsEntity current) update,
  ) async {
    final next = update(state.settings);
    // Emit optimistically — the UI must reflect the user's toggle even if the
    // write fails. Persistence failures are best-effort; surface them via
    // debugPrint so regressions show in console.
    emit(state.copyWith(settings: next));
    try {
      await _saveSettingsUseCase(next);
    } on PersistenceFailure catch (f) {
      log('Settings save failed: ${f.message}', name: 'SettingsBloc');
    }
  }
}
