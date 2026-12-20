// Publisher-only step. Attach signed, differential installer manifests to the
// same release as the existing Getman installer assets. Read the seed on stdin.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_update_kit/flutter_update_kit.dart';

Future<void> main(List<String> args) async {
  final [directory, tag, publicKey, revision, notesPath] = args;
  // Manual builds exercise the publisher without production credentials.
  final rehearsal = publicKey == '--rehearse';
  final key = rehearsal ? await Ed25519().newKeyPair() : await _readKey();
  final expected = rehearsal
      ? base64Encode((await key.extractPublicKey()).bytes)
      : publicKey;
  await signDesktop(
    directory: directory,
    tag: tag,
    publicKey: expected,
    sequence: int.parse(revision),
    notes: await File(notesPath).readAsString(),
    key: key,
  );
}

Future<SimpleKeyPair> _readKey() async {
  // Never include a decoding exception or the rejected input in CI logs.
  try {
    final value = (await stdin.transform(utf8.decoder).join()).trim();
    final bytes = base64Decode(value);
    if (bytes.length != 32 || base64Encode(bytes) != value) {
      throw const FormatException();
    }
    return await Ed25519().newKeyPairFromSeed(bytes);
  } on Object {
    throw const FormatException('Missing or invalid desktop signing seed');
  }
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
  if (!RegExp(r'^v[0-9]+\.[0-9]+\.[0-9]+(-beta\.[1-9][0-9]{0,8})?$')
      .hasMatch(tag)) {
    throw const FormatException('Expected a stable or beta Getman release tag');
  }
  final version = tag.substring(1);
  final channel = version.contains('-beta.') ? 'beta' : 'stable';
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
    if (file.lengthSync() == 0) {
      throw const FormatException('Empty installer');
    }
    final release = Release(
      app: 'getman',
      channel: channel,
      target: entry.key,
      version: version,
      sequence: sequence,
      notes: notes.trim(),
      installer: await Artifact.fromFile(file, fastCdc: true),
    ).fitForPublication();
    final signed = await release.sign(key);
    await Release.verify(signed, public);
    manifests['$directory/$channel-${entry.key}.json'] = signed;
  }
  for (final path in manifests.keys) {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const FileSystemException('Manifest already exists');
    }
  }
  for (final entry in manifests.entries) {
    final output = await File(entry.key).create(exclusive: true);
    await output.writeAsString(entry.value, flush: true);
  }
}
