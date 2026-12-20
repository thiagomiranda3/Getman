// Publisher-only step. Attach signed, differential installer manifests to the
// same release as the existing Getman installer assets. Read the seed on stdin.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_update_kit/flutter_update_kit.dart';

Future<void> main(List<String> args) async {
  final [directory, tag, publicKey] = args;
  if (!RegExp(r'^v[0-9]+\.[0-9]+\.[0-9]+$').hasMatch(tag)) {
    throw const FormatException('Expected a stable Getman release tag');
  }
  final version = tag.substring(1);
  final secret = await stdin.transform(utf8.decoder).join();
  final key = await Ed25519().newKeyPairFromSeed(base64Decode(secret.trim()));
  final public = await key.extractPublicKey();
  if (base64Encode(public.bytes) != publicKey) {
    throw const FormatException('Unexpected release signer');
  }
  final manifests = <String, String>{};
  for (final entry in {
    'windows-x64': 'getman-$version-windows-x64-setup.exe',
    'linux-x64': 'getman-$tag-linux-x86_64.AppImage',
  }.entries) {
    final file = File('$directory/${entry.value}');
    if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FormatException('Missing regular installer');
    }
    final release = Release(
      app: 'getman',
      channel: 'stable',
      target: entry.key,
      version: version,
      installer: await Artifact.fromFile(file, differential: true),
    );
    final signed = await release.sign(key);
    await Release.verify(signed, public);
    manifests['$directory/stable-${entry.key}.json'] = signed;
  }
  for (final entry in manifests.entries) {
    await File(entry.key).writeAsString(entry.value, flush: true);
  }
}
