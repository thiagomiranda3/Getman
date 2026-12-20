// Domain entity for the single app-wide settings record: history/response
// limits, appearance, network/mTLS config, workspace, updates, and git
// identity. copyWith uses an `_unchanged` sentinel so nullable fields can
// be explicitly cleared (e.g. activeEnvironmentId back to null).

import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/client_certificate.dart';
import 'package:getman/core/network/network_config.dart';
import 'package:getman/core/theme/theme_ids.dart';

const Object _unchanged = Object();

class SettingsEntity extends Equatable {
  const new({
    this.historyLimit = 100,
    this.saveResponseInHistory = false,
    this.alwaysPrettifyLargeResponses = false,
    this.isDarkMode = false,
    this.isCompactMode = false,
    this.isVerticalLayout = false,
    this.splitRatio = 0.5,
    this.tabSplitRatio = 0.5,
    this.sideMenuWidth = 300.0,
    this.themeId = kClassicThemeId,
    this.activeEnvironmentId,
    this.connectTimeoutMs = 30000,
    this.sendTimeoutMs = 30000,
    this.receiveTimeoutMs = 60000,
    this.followRedirects = true,
    this.maxRedirects = 5,
    this.verifySsl = true,
    this.proxyUrl,
    this.clientCertificates = const [],
    this.clientCertPath,
    this.clientKeyPath,
    this.clientCertPassphrase,
    this.workspacePath,
    this.workspaceBookmark,
    this.responseHistoryLimit = 5,
    this.saveLargeResponsesInHistory = true,
    this.checkForUpdatesOnStartup = true,
    this.skippedUpdateVersion,
    this.gitUserName,
    this.gitUserEmail,
    this.languageCode,
  });
  final int historyLimit;
  final bool saveResponseInHistory;

  /// How many recent responses to keep per tab for time-travel. `0` disables
  /// the feature (no history accumulated, timeline hidden). Clamped on input.
  final int responseHistoryLimit;

  /// When `true` (default), large response bodies are kept in time-travel
  /// history (subject to the 1 MiB on-disk cap). When `false`, history entries
  /// over the large-viewer threshold are stored metadata-only.
  final bool saveLargeResponsesInHistory;

  /// When `true`, response bodies over the large-viewer threshold are
  /// prettified and syntax-highlighted automatically instead of falling back
  /// to the plain-text "large response" viewer. The user opts into the extra
  /// render cost deliberately (default `false`).
  final bool alwaysPrettifyLargeResponses;
  final bool isDarkMode;
  final bool isCompactMode;
  final bool isVerticalLayout;
  final double splitRatio;
  final double tabSplitRatio;
  final double sideMenuWidth;
  final String themeId;
  final String? activeEnvironmentId;

  // Network configuration (applied to the Dio client at send time).
  final int connectTimeoutMs;
  final int sendTimeoutMs;
  final int receiveTimeoutMs;
  final bool followRedirects;

  /// Max redirects to follow when [followRedirects] is on (Dio default: 5).
  final int maxRedirects;
  final bool verifySsl;
  final String? proxyUrl;

  /// Client certificate for mutual TLS (desktop/mobile only; the web build
  /// ignores them). PEM cert + PEM key file paths + optional passphrase. The
  /// passphrase is stored in plaintext in the local settings box, like the
  /// proxy — acceptable for a local-only app.
  final List<ClientCertificate> clientCertificates;
  final String? clientCertPath;
  final String? clientKeyPath;
  final String? clientCertPassphrase;

  /// Optional on-disk workspace folder for git-friendly collections (desktop
  /// only; `null` means Hive-only, today's behavior).
  final String? workspacePath;

  /// macOS App Sandbox security-scoped bookmark (base64) for [workspacePath].
  /// The folder grant from the open-panel does not survive relaunch, so this
  /// bookmark is what re-authorizes writes on the next launch. `null` on other
  /// platforms / when no workspace is connected.
  final String? workspaceBookmark;

  /// When `true` (default), Getman checks GitHub Releases once on startup and
  /// prompts if a newer version exists. Off = no automatic check (manual only).
  final bool checkForUpdatesOnStartup;

  /// The version string the user chose "Skip this version" for; the startup
  /// check won't prompt again for exactly this version.
  /// `null` = nothing skipped.
  final String? skippedUpdateVersion;

  /// Commit author identity Getman uses for git ops it performs (name +
  /// email passed inline via `git -c user.name=… -c user.email=…` on
  /// commit-creating operations — never written to the user's global git
  /// config). `null` = not yet configured; Getman prompts just-in-time when a
  /// commit fails because neither Getman nor the OS git has an identity.
  final String? gitUserName;
  final String? gitUserEmail;

  /// Language override. Null follows the system locale.
  final String? languageCode;

  SettingsEntity copyWith({
    int? historyLimit,
    bool? saveResponseInHistory,
    bool? alwaysPrettifyLargeResponses,
    bool? isDarkMode,
    bool? isCompactMode,
    bool? isVerticalLayout,
    double? splitRatio,
    double? tabSplitRatio,
    double? sideMenuWidth,
    String? themeId,
    Object? activeEnvironmentId = _unchanged,
    int? connectTimeoutMs,
    int? sendTimeoutMs,
    int? receiveTimeoutMs,
    bool? followRedirects,
    int? maxRedirects,
    bool? verifySsl,
    Object? proxyUrl = _unchanged,
    List<ClientCertificate>? clientCertificates,
    Object? clientCertPath = _unchanged,
    Object? clientKeyPath = _unchanged,
    Object? clientCertPassphrase = _unchanged,
    Object? workspacePath = _unchanged,
    Object? workspaceBookmark = _unchanged,
    int? responseHistoryLimit,
    bool? saveLargeResponsesInHistory,
    bool? checkForUpdatesOnStartup,
    Object? skippedUpdateVersion = _unchanged,
    Object? gitUserName = _unchanged,
    Object? gitUserEmail = _unchanged,
    Object? languageCode = _unchanged,
  }) {
    return SettingsEntity(
      historyLimit: historyLimit ?? this.historyLimit,
      saveResponseInHistory:
          saveResponseInHistory ?? this.saveResponseInHistory,
      alwaysPrettifyLargeResponses:
          alwaysPrettifyLargeResponses ?? this.alwaysPrettifyLargeResponses,
      isDarkMode: isDarkMode ?? this.isDarkMode,
      isCompactMode: isCompactMode ?? this.isCompactMode,
      isVerticalLayout: isVerticalLayout ?? this.isVerticalLayout,
      splitRatio: splitRatio ?? this.splitRatio,
      tabSplitRatio: tabSplitRatio ?? this.tabSplitRatio,
      sideMenuWidth: sideMenuWidth ?? this.sideMenuWidth,
      themeId: themeId ?? this.themeId,
      activeEnvironmentId: identical(activeEnvironmentId, _unchanged)
          ? this.activeEnvironmentId
          : activeEnvironmentId as String?,
      connectTimeoutMs: connectTimeoutMs ?? this.connectTimeoutMs,
      sendTimeoutMs: sendTimeoutMs ?? this.sendTimeoutMs,
      receiveTimeoutMs: receiveTimeoutMs ?? this.receiveTimeoutMs,
      followRedirects: followRedirects ?? this.followRedirects,
      maxRedirects: maxRedirects ?? this.maxRedirects,
      verifySsl: verifySsl ?? this.verifySsl,
      proxyUrl: identical(proxyUrl, _unchanged)
          ? this.proxyUrl
          : proxyUrl as String?,
      clientCertificates: clientCertificates ?? this.clientCertificates,
      clientCertPath: identical(clientCertPath, _unchanged)
          ? this.clientCertPath
          : clientCertPath as String?,
      clientKeyPath: identical(clientKeyPath, _unchanged)
          ? this.clientKeyPath
          : clientKeyPath as String?,
      clientCertPassphrase: identical(clientCertPassphrase, _unchanged)
          ? this.clientCertPassphrase
          : clientCertPassphrase as String?,
      workspacePath: identical(workspacePath, _unchanged)
          ? this.workspacePath
          : workspacePath as String?,
      workspaceBookmark: identical(workspaceBookmark, _unchanged)
          ? this.workspaceBookmark
          : workspaceBookmark as String?,
      responseHistoryLimit: responseHistoryLimit ?? this.responseHistoryLimit,
      saveLargeResponsesInHistory:
          saveLargeResponsesInHistory ?? this.saveLargeResponsesInHistory,
      checkForUpdatesOnStartup:
          checkForUpdatesOnStartup ?? this.checkForUpdatesOnStartup,
      skippedUpdateVersion: identical(skippedUpdateVersion, _unchanged)
          ? this.skippedUpdateVersion
          : skippedUpdateVersion as String?,
      gitUserName: identical(gitUserName, _unchanged)
          ? this.gitUserName
          : gitUserName as String?,
      gitUserEmail: identical(gitUserEmail, _unchanged)
          ? this.gitUserEmail
          : gitUserEmail as String?,
      languageCode: identical(languageCode, _unchanged)
          ? this.languageCode
          : languageCode as String?,
    );
  }

  /// Maps the network-related settings to the transport-layer [NetworkConfig].
  NetworkConfig toNetworkConfig() => NetworkConfig(
    connectTimeoutMs: connectTimeoutMs,
    sendTimeoutMs: sendTimeoutMs,
    receiveTimeoutMs: receiveTimeoutMs,
    followRedirects: followRedirects,
    maxRedirects: maxRedirects,
    verifySsl: verifySsl,
    proxyUrl: proxyUrl,
    clientCertificates: clientCertificates,
    clientCertPath: clientCertPath,
    clientKeyPath: clientKeyPath,
    clientCertPassphrase: clientCertPassphrase,
  );

  @override
  List<Object?> get props => [
    historyLimit,
    saveResponseInHistory,
    alwaysPrettifyLargeResponses,
    isDarkMode,
    isCompactMode,
    isVerticalLayout,
    splitRatio,
    tabSplitRatio,
    sideMenuWidth,
    themeId,
    activeEnvironmentId,
    connectTimeoutMs,
    sendTimeoutMs,
    receiveTimeoutMs,
    followRedirects,
    maxRedirects,
    verifySsl,
    proxyUrl,
    clientCertPath,
    clientKeyPath,
    clientCertPassphrase,
    clientCertificates,
    workspacePath,
    workspaceBookmark,
    responseHistoryLimit,
    saveLargeResponsesInHistory,
    checkForUpdatesOnStartup,
    skippedUpdateVersion,
    gitUserName,
    gitUserEmail,
    languageCode,
  ];
}
