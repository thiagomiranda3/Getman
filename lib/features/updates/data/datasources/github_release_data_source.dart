// Fetches the GitHub "latest release" for the auto-updater; see class doc
// below. Picks the platform-specific asset by filename suffix.

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:getman/features/updates/data/datasources/github_public_release.dart';
import 'package:getman/features/updates/domain/entities/release_info.dart';

/// Hits the GitHub "latest release" REST endpoint with a dedicated [Dio] (no
/// app interceptors/proxy/cookies — a user's network config must not be able to
/// break the updater). Throws on HTTP/parse failure; the repository wraps this.
class GithubReleaseDataSource {
  new({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              // Explicit timeouts are load-bearing: this Dio deliberately
              // bypasses the app's proxy/interceptor config (see class doc),
              // and Dio's default is NO timeout — so on a network that
              // silently drops direct egress (proxy-only corp networks) the
              // GET would hang forever, leaving CHECK FOR UPDATES stuck in
              // `checking` with no feedback.
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
            ),
          );

  final Dio _dio;

  /// The underlying client — exposed so tests can assert the default
  /// timeout configuration without hitting the network.
  @visibleForTesting
  Dio get dio => _dio;

  static const _latestReleaseUrl =
      'https://api.github.com/repos/thiagomiranda3/Getman/releases/latest';

  Future<ReleaseInfo> fetchLatestRelease(UpdatePlatform platform) async {
    try {
      return await _fetchFromApi(platform);
    } on Exception {
      // Includes anonymous API quota exhaustion, timeouts and invalid JSON.
      return await GithubPublicRelease(_dio).fetch(platform);
    }
  }

  Future<ReleaseInfo> _fetchFromApi(UpdatePlatform platform) async {
    final res = await _dio.get<dynamic>(_latestReleaseUrl);
    final data = res.data;
    if (data is! Map<String, dynamic> ||
        data['tag_name'] is! String ||
        data['assets'] is! List ||
        data['draft'] == true ||
        data['prerelease'] == true) {
      throw const FormatException('Invalid GitHub release');
    }
    final version = releaseVersion(data['tag_name'] as String);
    final assets = (data['assets'] as List).whereType<Map<String, dynamic>>();
    String? assetUrl;
    for (final asset in assets) {
      final name = asset['name'];
      if (name is String &&
          name.endsWith(platform.assetSuffix) &&
          asset['browser_download_url'] is String) {
        assetUrl = asset['browser_download_url'] as String;
        break;
      }
    }

    return ReleaseInfo(
      version: version,
      changelog: data['body'] is String ? data['body'] as String : null,
      assetUrl: assetUrl,
    );
  }
}
