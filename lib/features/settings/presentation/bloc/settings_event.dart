// SettingsBloc events, one Update* per settings field (or a small related
// group, e.g. UpdateClientCertificate's cert/key/passphrase trio).

import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/client_certificate.dart';

abstract class SettingsEvent extends Equatable {
  const new();

  @override
  List<Object?> get props => [];
}

class UpdateDarkMode extends SettingsEvent {
  const new({required this.isDarkMode});
  final bool isDarkMode;
  @override
  List<Object?> get props => [isDarkMode];
}

class UpdateCompactMode extends SettingsEvent {
  const new({required this.isCompactMode});
  final bool isCompactMode;
  @override
  List<Object?> get props => [isCompactMode];
}

class UpdateVerticalLayout extends SettingsEvent {
  const new({required this.isVerticalLayout});
  final bool isVerticalLayout;
  @override
  List<Object?> get props => [isVerticalLayout];
}

class UpdateHistoryLimit extends SettingsEvent {
  const new(this.historyLimit);
  final int historyLimit;
  @override
  List<Object?> get props => [historyLimit];
}

class UpdateSaveResponseInHistory extends SettingsEvent {
  const new({required this.save});
  final bool save;
  @override
  List<Object?> get props => [save];
}

class UpdateAlwaysPrettifyLargeResponses extends SettingsEvent {
  const new({required this.value});
  final bool value;
  @override
  List<Object?> get props => [value];
}

class UpdateResponseHistoryLimit extends SettingsEvent {
  const new(this.limit);
  final int limit;
  @override
  List<Object?> get props => [limit];
}

class UpdateSaveLargeResponsesInHistory extends SettingsEvent {
  const new({required this.value});
  final bool value;
  @override
  List<Object?> get props => [value];
}

class UpdateSplitRatio extends SettingsEvent {
  const new(this.ratio);
  final double ratio;
  @override
  List<Object?> get props => [ratio];
}

/// Width of the left request editor in split view.
class UpdateTabSplitRatio extends SettingsEvent {
  const new(this.ratio);
  final double ratio;
  @override
  List<Object?> get props => [ratio];
}

class UpdateSideMenuWidth extends SettingsEvent {
  const new(this.width);
  final double width;
  @override
  List<Object?> get props => [width];
}

class UpdateThemeId extends SettingsEvent {
  const new(this.themeId);
  final String themeId;
  @override
  List<Object?> get props => [themeId];
}

class UpdateActiveEnvironmentId extends SettingsEvent {
  const new(this.id);
  final String? id;
  @override
  List<Object?> get props => [id];
}

/// An Undo belongs to one deletion, even if the same id is deleted again.
class ClearDeletedEnvironmentSelection extends SettingsEvent {
  new(this.id);
  final String id;
  final Object token = Object();
  @override
  List<Object?> get props => [id, token];
}

class RestoreEnvironmentSelection extends SettingsEvent {
  const new(this.deletion);
  final ClearDeletedEnvironmentSelection deletion;
  @override
  List<Object?> get props => [deletion];
}

class UpdateConnectTimeout extends SettingsEvent {
  const new(this.ms);
  final int ms;
  @override
  List<Object?> get props => [ms];
}

class UpdateSendTimeout extends SettingsEvent {
  const new(this.ms);
  final int ms;
  @override
  List<Object?> get props => [ms];
}

class UpdateReceiveTimeout extends SettingsEvent {
  const new(this.ms);
  final int ms;
  @override
  List<Object?> get props => [ms];
}

class UpdateFollowRedirects extends SettingsEvent {
  const new({required this.value});
  final bool value;
  @override
  List<Object?> get props => [value];
}

class UpdateMaxRedirects extends SettingsEvent {
  const new(this.value);
  final int value;
  @override
  List<Object?> get props => [value];
}

class UpdateVerifySsl extends SettingsEvent {
  const new({required this.value});
  final bool value;
  @override
  List<Object?> get props => [value];
}

/// Replaces the full client-certificate (mTLS) trio. Each field is applied
/// explicitly (null clears it), so callers send the whole current trio with one
/// field changed, or all-null to disconnect.
class UpdateClientCertificate extends SettingsEvent {
  const new({this.certPath, this.keyPath, this.passphrase});
  final String? certPath;
  final String? keyPath;
  final String? passphrase;
  @override
  List<Object?> get props => [certPath, keyPath, passphrase];
}

/// Commit a certificate draft or undo a removal. A stale undo cannot replace
/// a newer binding for the same destination.
class BindClientCertificate extends SettingsEvent {
  const new(this.identity, {this.undo = false});
  final ClientCertificate identity;
  final bool undo;
  @override
  List<Object?> get props => [identity, undo];
}

class UnbindClientCertificate extends SettingsEvent {
  const new(this.authority);
  final String authority;
  @override
  List<Object?> get props => [authority];
}

class UpdateProxyUrl extends SettingsEvent {
  const new(this.url);
  final String? url;
  @override
  List<Object?> get props => [url];
}

/// The single startup attempt to resume a saved connection. A null result
/// needs user attention but must not disconnect the folder.
class WorkspaceAccessResolved extends SettingsEvent {
  const new(this.location);

  final ({String path, String bookmark})? location;

  @override
  bool get stringify => false;

  @override
  List<Object?> get props => [location];
}

class UpdateWorkspacePath extends SettingsEvent {
  const new(this.path, {this.bookmark});
  final String? path;

  /// macOS security-scoped bookmark (base64) for [path], captured at pick time.
  /// Always set alongside [path]: a non-null path with its bookmark on connect,
  /// both `null` on disconnect.
  final String? bookmark;
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [path, bookmark];
}

class UpdateCheckForUpdatesOnStartup extends SettingsEvent {
  const new({required this.enabled});
  final bool enabled;
  @override
  List<Object?> get props => [enabled];
}

class SetSkippedUpdateVersion extends SettingsEvent {
  const new(this.version);
  final String? version;
  @override
  List<Object?> get props => [version];
}

/// Sets the Getman-owned git commit identity (name + email), passed inline
/// via `git -c user.name=… -c user.email=…` on commit-creating operations —
/// never written to the user's global git config. Either field may be
/// `null` to clear it.
class UpdateGitIdentity extends SettingsEvent {
  const new({this.name, this.email});
  final String? name;
  final String? email;
  @override
  List<Object?> get props => [name, email];
}

class UpdateLanguageCode extends SettingsEvent {
  const new(this.languageCode);
  final String? languageCode;
  @override
  List<Object?> get props => [languageCode];
}
