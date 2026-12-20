// Exercise the complete API-to-public-page check without network access.
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/features/updates/data/datasources/github_release_data_source.dart';
import 'package:getman/features/updates/domain/entities/release_info.dart';

const _base = 'https://github.com/thiagomiranda3/Getman/releases';
const _latest = '$_base/latest';
const _notes =
    'https://raw.githubusercontent.com/thiagomiranda3/Getman/v1.13.1/CHANGELOG.md';

void main() {
  late GithubReleaseDataSource source;
  late List<RequestOptions> requests;
  const tag = '$_base/tag/v1.13.1';
  var redirect = tag;
  var missing = '';
  var malformed = false;

  setUp(() {
    redirect = tag;
    missing = '';
    malformed = false;
    requests = [];
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          requests.add(request);
          final url = request.path;
          if (url == missing ||
              (request.uri.host == 'api.github.com' && !malformed)) {
            handler.reject(
              DioException.badResponse(
                statusCode: url == missing ? 404 : 403,
                requestOptions: request,
                response: Response<void>(requestOptions: request),
              ),
            );
            return;
          }
          if (request.uri.host == 'api.github.com') {
            handler.resolve(
              Response<String>(requestOptions: request, data: 'bad json'),
            );
            return;
          }
          if (url == _notes) {
            handler.resolve(
              Response<String>(
                requestOptions: request,
                data:
                    '# Changelog\n## [1.13.1] - 2026-12-17\n\n'
                    '### Fixed\n\nChecks.\n\n## [1.13.0]\nOlder.',
              ),
            );
            return;
          }
          handler.resolve(
            Response<void>(
              requestOptions: request,
              statusCode: 302,
              headers: Headers.fromMap({
                'location': [
                  if (url == _latest)
                    redirect
                  else
                    'https://release-assets.githubusercontent.com/example',
                ],
              }),
            ),
          );
        },
      ),
    );
    source = GithubReleaseDataSource(dio: dio);
  });

  const files = {
    UpdatePlatform.macosArm64: 'getman-v1.13.1-macos-arm64.dmg',
    UpdatePlatform.macosX64: 'getman-v1.13.1-macos-x86_64.dmg',
    UpdatePlatform.windows: 'getman-1.13.1-windows-x64-setup.exe',
    UpdatePlatform.linux: 'getman-v1.13.1-linux-x86_64.AppImage',
  };
  for (final entry in files.entries) {
    test(
      '403 falls back to the tagged notes and ${entry.key.name} asset',
      () async {
        final release = await source.fetchLatestRelease(entry.key);
        final asset = '$_base/download/v1.13.1/${entry.value}';
        expect(release.version, '1.13.1');
        expect(release.assetUrl, asset);
        expect(release.changelog, '### Fixed\n\nChecks.');
        expect(requests.skip(1).map((r) => r.path), [_latest, asset, _notes]);
        expect(requests.map((r) => r.method), ['GET', 'HEAD', 'HEAD', 'GET']);
        expect(requests.skip(1).every((r) => !r.followRedirects), isTrue);
      },
    );
  }

  test(
    'malformed API and missing notes still allow a verified update',
    () async {
      malformed = true;
      missing = _notes;
      final info = await source.fetchLatestRelease(UpdatePlatform.macosArm64);
      expect(info.changelog, isNull);
      expect(info.version, '1.13.1');
    },
  );

  for (final bad in [
    'https://other.example/tag/v1.13.1',
    '$tag-rc.1',
    '$tag/other',
    '$tag?token=x',
  ]) {
    test('rejects unexpected release redirect $bad', () async {
      redirect = bad;
      await expectLater(
        source.fetchLatestRelease(UpdatePlatform.macosArm64),
        throwsFormatException,
      );
      expect(requests.length, 2);
    });
  }

  test('does not offer an absent installer', () async {
    missing = '$_base/download/v1.13.1/${files[UpdatePlatform.windows]}';
    await expectLater(
      source.fetchLatestRelease(UpdatePlatform.windows),
      throwsA(isA<DioException>()),
    );
    expect(requests.last.path, missing);
  });
}
