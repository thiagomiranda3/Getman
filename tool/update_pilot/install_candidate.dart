// Install a locally signed release over the pinned public baseline on CI only.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_update_kit/flutter_update_kit.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  final env = Platform.environment;
  if (env['RUNNER_ENVIRONMENT'] != 'github-hosted' ||
      env['GITHUB_EVENT_NAME'] != 'workflow_dispatch' ||
      env['VERSION'] != 'v1.15.0' ||
      (!Platform.isLinux && !Platform.isWindows)) {
    throw StateError('Only run on a disposable hosted desktop runner');
  }
  final workspace = Directory(env['RUNNER_TEMP']!);
  final media = await workspace.createTemp('media-');
  final storage = await workspace.createTemp('storage-');
  final windows = Platform.isWindows;
  final artifact = File(args.single);
  final copy = await artifact.copy(
    p.join(media.path, p.basename(artifact.path)),
  );
  final key = await Ed25519().newKeyPair();
  final release = Release(
    app: 'getman',
    target: windows ? 'windows-x64' : 'linux-x64',
    channel: 'stable',
    version: '1.15.0',
    sequence: 2,
    installer: await Artifact.fromFile(copy, fastCdc: true),
  ).fitForPublication();
  await File(p.join(media.path, 'update.json'))
      .writeAsString(await release.sign(key));
  final kit = UpdateKit(
    app: 'getman',
    channel: 'stable',
    target: release.target,
    current: '1.14.0',
    abi: 'installer-only',
    offlineDirectory: media,
    storage: storage,
    exclusiveStorage: true,
    minimumSequence: 1,
    recheckInstallers: true,
    publicKey: base64Encode((await key.extractPublicKey()).bytes),
  );
  try {
    final offer = (await kit.check())!;
    await kit.download(
      offer,
      reuseFrom: windows ? null : File(env['APPIMAGE']!),
    );
    await kit.launchInstaller(
      expected: offer.release,
      windowsInstaller: WindowsInstaller.inno,
      restart: false,
    );
  } finally {
    await kit.close();
  }
}
