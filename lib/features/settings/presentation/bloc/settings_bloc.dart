// SettingsBloc emits edits immediately. Only one full-record write may run
// at once. Edits during that write share a follow-up with the latest values.
//
// Gotchas: there is NO LoadSettings event -- settings load synchronously at
// boot and are injected as initialSettings (don't add a load event without
// also changing boot). Client-cert / workspace / git-identity fields are
// passed explicitly rather than via a sentinel, so callers send the whole
// current group with one field changed (null clears that one field).

import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';

/// Lower bound for `historyLimit` — 0 or negative would cause the trim loop
/// in `HistoryLocalDataSourceImpl.addToHistory` to drop the just-added entry.
const int _historyLimitMin = 1;

class _SaveCheckpoint extends SettingsEvent {
  const new([this.ready]);
  final Completer<void>? ready;
  @override
  List<Object?> get props => [ready];
}

class SettingsBloc extends Bloc<SettingsEvent, SettingsState> {
  new({required this._saveSettingsUseCase, SettingsEntity? initialSettings})
    : super(
        SettingsState(settings: initialSettings ?? const SettingsEntity()),
      ) {
    on<_SaveCheckpoint>((event, emit) {
      // A checkpoint can be queued behind another edit. Acknowledge the
      // new location only after the last full settings record has landed.
      final pending =
          state.workspaceChangePending &&
          (_failed || _writing != null || _pending);
      if (state.saveFailed != _failed ||
          state.workspaceChangePending != pending) {
        emit(
          state.copyWith(saveFailed: _failed, workspaceChangePending: pending),
        );
      }
      event.ready?.complete();
    });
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
    on<UpdateActiveEnvironmentId>((event, emit) {
      // Even choosing No environment again supersedes a pending Undo.
      _clearedSelection = null;
      _apply(emit, (s) => s.copyWith(activeEnvironmentId: event.id));
    });
    on<ClearDeletedEnvironmentSelection>((event, emit) {
      if (state.settings.activeEnvironmentId != event.id) return;
      _clearedSelection = event;
      _apply(emit, (s) => s.copyWith(activeEnvironmentId: null));
    });
    on<RestoreEnvironmentSelection>((event, emit) {
      if (_clearedSelection != event.deletion) return;
      _clearedSelection = null;
      _apply(emit, (s) => s.copyWith(activeEnvironmentId: event.deletion.id));
    });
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
    on<WorkspaceAccessResolved>((event, emit) {
      // Even a deliberate reconnection to the same path supersedes startup.
      if (_workspaceChosen || state.settings.workspaceBookmark == null) return;
      _workspaceChosen = true;
      final location = event.location;
      if (location == null) {
        emit(state.copyWith(workspaceAccessFailed: true));
      } else if (location.path != state.settings.workspacePath ||
          location.bookmark != state.settings.workspaceBookmark) {
        _setWorkspace(emit, location.path, location.bookmark, startup: true);
      }
    });
    on<UpdateWorkspacePath>((event, emit) {
      _workspaceChosen = true;
      _setWorkspace(emit, event.path, event.bookmark);
    });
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
  bool _workspaceChosen = false;
  ClearDeletedEnvironmentSelection? _clearedSelection;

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

  Future<void>? _writing;
  bool _pending = false;
  bool _failed = false;

  // Keep the path and bookmark in one record. Even an identical pair can
  // restore access when the user selects the folder again.
  void _setWorkspace(
    Emitter<SettingsState> emit,
    String? path,
    String? bookmark, {
    bool startup = false,
  }) {
    _commit(
      emit,
      state.copyWith(
        settings: state.settings.copyWith(
          workspacePath: path,
          workspaceBookmark: bookmark,
        ),
        workspaceAccessFailed: false,
        workspaceChangePending:
            state.workspaceChangePending ||
            (!startup && state.replacesWorkspace(path, bookmark)),
      ),
    );
  }

  void _apply(
    Emitter<SettingsState> emit,
    SettingsEntity Function(SettingsEntity current) update,
  ) {
    _commit(emit, state.copyWith(settings: update(state.settings)));
  }

  void _commit(Emitter<SettingsState> emit, SettingsState next) {
    emit(next);
    _pending = true;
    _writeIfNeeded();
  }

  void _writeIfNeeded({bool retry = false}) {
    if (_writing != null) return;
    if (retry && _failed) _pending = true;
    if (!_pending) return;
    _pending = false;
    _writing = _save().then((ok) {
      _writing = null;
      // A newer record contains every outstanding change. Publish only
      // the final result, even when an earlier save threw synchronously.
      if (_pending) {
        _writeIfNeeded();
      } else {
        _report(!ok);
      }
    });
  }

  Future<bool> _save() async {
    try {
      await _saveSettingsUseCase(state.settings);
      return true;
    } on Object {
      return false;
    }
  }

  void _report(bool failed) {
    if (_failed == failed && (failed || !state.workspaceChangePending)) {
      return;
    }
    _failed = failed;
    if (!isClosed) add(const _SaveCheckpoint());
  }

  // Include edits already dispatched in the current event loop turn.
  Future<void> _checkpoint() async {
    if (isClosed) return;
    final ready = Completer<void>();
    add(_SaveCheckpoint(ready));
    await ready.future;
  }

  /// Retry the current record once. Concurrent callers share the writer.
  // Persistence boundary for hide, exit, backup, recovery and update.
  // ignore: avoid_public_bloc_methods
  Future<void> flushPendingSaves() async {
    await _checkpoint();
    _writeIfNeeded(retry: true);
    do {
      await _writing;
      await _checkpoint();
    } while (_writing != null);
    if (_failed) throw const PersistenceFailure('Settings save failed');
  }

  @override
  Future<void> close() async {
    await super.close();
    _writeIfNeeded(retry: true);
    while (_writing != null) {
      await _writing;
    }
  }
}
