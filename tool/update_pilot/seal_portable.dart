// Final publisher step after native signing. Never distribute the signing seed.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_update_kit/preflight.dart';
import 'package:flutter_update_kit/supervisor.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  if (!Platform.isLinux && !Platform.isWindows) {
    throw UnsupportedError('Seal on the target platform');
  }
  final [path, version, publicKey] = args;
  final secret = await stdin.transform(utf8.decoder).join();
  final key = await Ed25519().newKeyPairFromSeed(base64Decode(secret.trim()));
  await sealPortable(
    root: Directory(path),
    version: version,
    publicKey: publicKey,
    key: key,
    certificate: Platform.environment['GETMAN_UPDATE_WINDOWS_CERTIFICATE'],
  );
}

Future<void> sealPortable({
  required Directory root,
  required String version,
  required String publicKey,
  required SimpleKeyPair key,
  String? certificate,
}) async {
  if (!RegExp(r'^(0|[1-9][0-9]{0,8})(\.(0|[1-9][0-9]{0,8})){2}$')
          .hasMatch(version) ||
      base64Encode((await key.extractPublicKey()).bytes) != publicKey) {
    throw const FormatException('Invalid version or unexpected signer');
  }
  final windows = Platform.isWindows;
  final app = 'getman-portable-${windows ? 'windows' : 'linux'}-x64';
  final entry = windows ? 'getman.exe' : 'getman';
  final directory = Directory(p.join(root.path, 'versions', version));
  final original = Directory(p.join(root.path, 'data', 'original'));
  if (!await original.list().isEmpty ||
      File(p.join(root.path, 'slots.json')).existsSync() ||
      File(p.join(root.path, 'journal.json')).existsSync()) {
    throw StateError('Seal a fresh distribution only');
  }
  final launcher = windows ? 'GetmanLauncher.exe' : 'GetmanLauncher';
  for (final file in [
    File(p.join(root.path, launcher)),
    File(p.join(directory.path, entry)),
  ]) {
    if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        windows &&
            (certificate == null ||
                !await windowsDistributionTrust(file, certificate))) {
      throw StateError('Missing or untrusted executable');
    }
  }
  final config = {
    'app': app,
    'version': version,
    'entry': entry,
    'signature': await signBundle(directory, app, version, entry, key),
    'publicKey': publicKey,
    if (windows) 'certificate': certificate,
    'reserveBytes': 64 * 1024 * 1024,
  };
  final output = File(p.join(root.path, 'portable.json'));
  await output.create(exclusive: true);
  await output.writeAsString(jsonEncode(config), flush: true);
}
