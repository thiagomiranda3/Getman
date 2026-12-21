// Signed GitHub desktop releases. Only the installed build selects trust,
// installer type and storage. No unsigned transport fallback on any error.
import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter_update_kit/flutter_update_kit.dart';
import 'package:flutter_update_kit/preflight.dart';
import 'package:getman/features/updates/domain/entities/release_info.dart';
import 'package:getman/features/updates/domain/repositories/signed_update_session.dart';
import 'package:path_provider/path_provider.dart';

final class DesktopUpdate implements SignedUpdateSession {
  new _(this._kit, this._previous);

  factory create({
    required String target,
    required String current,
    required Directory storage,
    required String publicKey,
    required int minimumSequence,
    required String certificate,
    String? appImage,
    String channel = 'stable',
  }) {
    if (!{'windows-x64', 'linux-x64'}.contains(target) ||
        minimumSequence < 1 ||
        !{'stable', 'beta'}.contains(channel) ||
        (channel == 'beta' && !_betaVersion.hasMatch(current)) ||
        (certificate.isNotEmpty &&
            (target != 'windows-x64' ||
                !RegExp(r'^[a-fA-F0-9]{40}$').hasMatch(certificate)))) {
      throw ArgumentError('Invalid desktop update configuration');
    }
    final image = appImage == null ? null : File(appImage);
    if (image != null &&
        (!image.isAbsolute ||
            !image.path.endsWith('.AppImage') ||
            target != 'linux-x64' ||
            FileSystemEntity.typeSync(image.path, followLinks: false) !=
                FileSystemEntityType.file)) {
      throw const FormatException('Invalid AppImage location');
    }
    return DesktopUpdate._(
      UpdateKit(
        app: 'getman',
        channel: channel,
        target: target,
        current: current,
        abi: 'installer-only',
        storage: storage,
        publicKey: publicKey,
        minimumSequence: minimumSequence,
        github: GitHubReleases(
          owner: 'thiagomiranda3',
          repository: 'Getman',
          manifest: '$channel-$target.json',
        ),
        exclusiveStorage: true,
        recheckInstallers: true,
        freeBytes: availableBytes,
        reserveBytes: 64 * 1024 * 1024,
        reusePreviousInstaller: true,
        cacheBytes: 128 * 1024 * 1024,
        installerTrust: certificate.isEmpty
            ? null
            : (file) => windowsDistributionTrust(file, certificate),
      ),
      image,
    );
  }

  final UpdateKit _kit;
  final File? _previous;
  Update? _offer;
  ReleaseInfo? _review;
  bool _ready = false;

  static const beta = String.fromEnvironment('GETMAN_UPDATE_BETA');
  static final _betaVersion = RegExp(
    r'^[0-9]+\.[0-9]+\.[0-9]+-beta\.[1-9][0-9]{0,8}$',
  );
  static const _key = String.fromEnvironment('GETMAN_UPDATE_PUBLIC_KEY');
  static const _pin = String.fromEnvironment(
    'GETMAN_UPDATE_WINDOWS_CERTIFICATE',
  );
  static const _minimum = int.fromEnvironment(
    'GETMAN_UPDATE_SEQUENCE',
    defaultValue: 1,
  );

  static bool get enabled =>
      (Platform.isLinux || Platform.isWindows) &&
      (const bool.fromEnvironment('GETMAN_SIGN_DESKTOP_UPDATES') ||
          _key.isNotEmpty ||
          beta.isNotEmpty ||
          _pin.isNotEmpty);

  static Future<DesktopUpdate> open(String current) async {
    final target = switch (Abi.current()) {
      Abi.windowsX64 => 'windows-x64',
      Abi.linuxX64 => 'linux-x64',
      _ => throw UnsupportedError('Only Getman x64 builds have a signed feed'),
    };
    final dir = await getApplicationSupportDirectory();
    final channel = beta.isEmpty ? 'stable' : 'beta';
    final storage = await Directory('${dir.path}/updates/$channel/$target')
        .create(recursive: true);
    return DesktopUpdate.create(
      target: target,
      channel: channel,
      current: current,
      storage: storage,
      publicKey: _key,
      minimumSequence: _minimum,
      certificate: _pin,
      appImage: Platform.isLinux ? Platform.environment['APPIMAGE'] : null,
    );
  }

  @override
  Future<ReleaseInfo?> check({required bool manual}) async {
    _review = null;
    _offer = null;
    _ready = false;
    final offer = await _kit.check(manual: manual);
    if (offer == null) return null;
    final release = offer.release;
    final version = release.version;
    final expectedName = _kit.target == 'linux-x64'
        ? 'getman-v$version-linux-x86_64.AppImage'
        : 'getman-$version-windows-x64-setup.exe';
    if (offer.kind != UpdateKind.installer ||
        release.installer?.name != expectedName ||
        !(_kit.channel == 'beta'
                ? _betaVersion
                : RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+$'))
            .hasMatch(version) ||
        (_kit.target == 'linux-x64' && _previous == null)) {
      throw const FormatException('Unsupported Getman installer');
    }
    _offer = offer;
    return _review = ReleaseInfo(
      version: version,
      changelog: release.notes,
      assetUrl: null,
      mandatory: release.requiredAt(DateTime.now()),
    );
  }

  Update _approved(ReleaseInfo expected) {
    if (!identical(expected, _review) || _offer == null) {
      throw StateError('Review the current release first');
    }
    return _offer!;
  }

  @override
  Future<void> stage(
    ReleaseInfo expected,
    void Function(UpdateTransfer) progress,
  ) async {
    final offer = _approved(expected);
    final subscription = _kit.events.listen((event) {
      if (event.phase == Phase.downloading && event.total > 0) {
        progress((
          assembled: event.received,
          total: event.total,
          transferred: event.transferred,
          bytesPerSecond: event.bytesPerSecond,
          verified: false,
        ));
      }
    });
    try {
      if (!offer.installerReady) {
        await _kit.download(offer, reuseFrom: _previous);
      }
      _approved(expected);
      _ready = true;
      final ready = offer.installerReady ? null : _kit.lastEvent;
      final size = offer.release.installer!.size;
      progress((
        assembled: size,
        total: size,
        transferred: ready?.transferred ?? 0,
        bytesPerSecond: ready?.bytesPerSecond ?? 0,
        verified: true,
      ));
    } finally {
      await subscription.cancel();
    }
  }

  @override
  Future<void> install(ReleaseInfo expected) async {
    final offer = _approved(expected);
    if (!_ready) throw StateError('No verified download');
    _ready = false;
    _review = null;
    await _kit.launchInstaller(expected: offer.release);
  }

  @override
  void cancel() {
    _review = null;
    _kit.cancel();
  }

  @override
  Future<void> close() => _kit.close();
}
