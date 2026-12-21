// Build public test defines or seal a disposable installation on hosted CI.
// The test key never leaves this process. No build is published.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_update_kit/supervisor.dart';
import 'package:path/path.dart' as p;

import 'desktop_config.dart' show desktopDefines;
import 'seal_portable.dart' show sealPortable;

Future<void> main(List<String> args) async {
  final key = await Ed25519().newKeyPair();
  final public = base64Encode((await key.extractPublicKey()).bytes);
  if (args.single == 'config') {
    final defines = desktopDefines({
      'GETMAN_SIGN_DESKTOP_UPDATES': 'true',
      'GETMAN_UPDATE_PUBLIC_KEY': public,
      'GITHUB_RUN_ID': '1',
      'VERSION': 'v1.14.0',
    }, Platform.operatingSystem);
    await File('desktop-defines.json').writeAsString(jsonEncode(defines));
    return;
  }
  if (args.single != 'seal') throw ArgumentError('Expected config or seal');
  final root = Directory('build/portable').absolute;
  await sealPortable(
    root: root,
    version: '1.14.0',
    publicKey: public,
    key: key,
    certificate: Platform.environment['GETMAN_UPDATE_WINDOWS_CERTIFICATE'],
  );
  final config = jsonDecode(
    await File(p.join(root.path, 'portable.json')).readAsString(),
  ) as Map<String, dynamic>;
  final signature = await signBundle(
    Directory('build/candidate/versions/1.15.0').absolute,
    config['app'] as String,
    '1.15.0',
    config['entry'] as String,
    key,
  );
  await File('build/candidate.sig').writeAsString(signature);
}
