// Publisher-only step. Attach signed, differential installer manifests to the
// same release as the existing Getman installer assets. Read the seed on stdin.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_update_kit/flutter_update_kit.dart';

Future<void> main(List<String> args) async {
  final [directory, tag, publicKey, revision, notesPath] = args;
  final secret = await stdin.transform(utf8.decoder).join();
  final key = await Ed25519().newKeyPairFromSeed(base64Decode(secret.trim()));
  await signDesktop(
    directory: directory,
    tag: tag,
    publicKey: publicKey,
    sequence: int.parse(revision),
    notes: await File(notesPath).readAsString(),
    key: key,
  );
}

Future<void> signDesktop({
  required String directory,
  required String tag,
  required String publicKey,
  required int sequence,
  required String notes,
  required SimpleKeyPair key,
}) async {
  if (sequence < 1) {
    throw const FormatException('Expected a positive release sequence');
  }
  if (!RegExp(r'^v[0-9]+\.[0-9]+\.[0-9]+$').hasMatch(tag)) {
    throw const FormatException('Expected a stable Getman release tag');
  }
  final version = tag.substring(1);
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
      sequence: sequence,
      notes: notes.trim(),
      installer: await Artifact.fromFile(file, fastCdc: true),
    ).fitForPublication();
    final signed = await release.sign(key);
    await Release.verify(signed, public);
    manifests['$directory/stable-${entry.key}.json'] = signed;
  }
  for (final entry in manifests.entries) {
    await File(entry.key).writeAsString(entry.value, flush: true);
  }
}
