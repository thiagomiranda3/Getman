// Resolve Getman's latest stable tag without the GitHub REST API. Never
// download an installer during discovery or use a redirected host as its URL.

import 'package:dio/dio.dart';
import 'package:getman/features/updates/domain/entities/release_info.dart';

const _repository = 'thiagomiranda3/Getman';
const _releases = 'https://github.com/$_repository/releases';

String releaseVersion(String tag) {
  final match = RegExp(r'^v?(\d+\.\d+\.\d+)$').firstMatch(tag);
  if (match == null) throw const FormatException('Invalid release tag');
  return match[1]!;
}

extension ReleaseAsset on UpdatePlatform {
  String get assetSuffix => switch (this) {
    UpdatePlatform.macosArm64 => '-macos-arm64.dmg',
    UpdatePlatform.macosX64 => '-macos-x86_64.dmg',
    UpdatePlatform.windows => '-windows-x64-setup.exe',
    UpdatePlatform.linux => '-linux-x86_64.AppImage',
  };
}

class GithubPublicRelease {
  const new(this._dio);

  final Dio _dio;

  Future<ReleaseInfo> fetch(UpdatePlatform platform) async {
    final latest = await _head('$_releases/latest');
    final location = latest.headers.value('location');
    const prefix = '$_releases/tag/';
    if (location == null || !location.startsWith('${prefix}v')) {
      throw const FormatException('Unexpected GitHub release redirect');
    }
    final version = releaseVersion(location.substring(prefix.length));
    // The Inno Setup workflow strips the v from the Windows filename.
    final label = platform == UpdatePlatform.windows ? version : 'v$version';
    final asset =
        '$_releases/download/v$version/getman-$label${platform.assetSuffix}';
    await _head(asset);
    return ReleaseInfo(
      version: version,
      assetUrl: asset,
      changelog: await _notes(version),
    );
  }

  Future<Response<void>> _head(String url) => _dio.head<void>(
    url,
    options: Options(
      followRedirects: false,
      validateStatus: (status) =>
          status == 302 || status == 301 || status == 200,
    ),
  );

  // Missing notes must not suppress an otherwise valid update.
  Future<String?> _notes(String version) async {
    try {
      final response = await _dio.get<String>(
        'https://raw.githubusercontent.com/$_repository/v$version/CHANGELOG.md',
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: false,
        ),
      );
      final lines = response.data?.split('\n') ?? const <String>[];
      final start = lines.indexWhere(
        (line) => line.startsWith('## [$version]'),
      );
      if (start < 0) return null;
      return lines
          .skip(start + 1)
          .takeWhile((line) => !line.startsWith('## ['))
          .join('\n')
          .trim();
    } on DioException {
      return null;
    }
  }
}
