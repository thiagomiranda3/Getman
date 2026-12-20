// Real publisher-to-Getman contract with an in-memory GitHub transport.
// No network, persistent keys or executable installer are used.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_update_kit/flutter_update_kit.dart';
import 'package:getman/features/updates/data/datasources/desktop_update_io.dart';
import 'package:getman/features/updates/domain/repositories/signed_update_session.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../tool/update_pilot/desktop_config.dart';
import '../../../tool/update_pilot/sign_desktop.dart';

void main() {
  const installers = {
    'windows-x64': 'getman-2.0.0-windows-x64-setup.exe',
    'linux-x64': 'getman-v2.0.0-linux-x86_64.AppImage',
  };

  test(
    'release build never embeds the signing seed or accepts an empty key',
    () {
      expect(desktopDefines({}, 'linux'), isEmpty);
      expect(desktopDefines({'VERSION': 'v1.0.0-dev'}, 'linux'), isEmpty);
      for (final value in ['', 'false']) {
        expect(
          () => desktopDefines({
            'VERSION': 'v1.0.0',
            'GETMAN_SIGN_DESKTOP_UPDATES': value,
          }, 'linux'),
          throwsFormatException,
        );
      }
      final env = {
        'GETMAN_SIGN_DESKTOP_UPDATES': 'true',
        'GITHUB_RUN_ID': '9',
        'VERSION': 'v1.0.0',
        'GETMAN_UPDATE_SIGNING_SEED': 'private',
      };
      expect(() => desktopDefines(env, 'linux'), throwsFormatException);
      env['GETMAN_UPDATE_PUBLIC_KEY'] = base64Encode(List.filled(32, 1));
      env['GETMAN_UPDATE_WINDOWS_CERTIFICATE'] = 'A' * 40;
      expect(desktopDefines(env, 'linux'), {
        'GETMAN_SIGN_DESKTOP_UPDATES': true,
        'GETMAN_UPDATE_PUBLIC_KEY': env['GETMAN_UPDATE_PUBLIC_KEY'],
        'GETMAN_UPDATE_SEQUENCE': 9,
      });
      expect(
        desktopDefines(env, 'windows')['GETMAN_UPDATE_WINDOWS_CERTIFICATE'],
        'A' * 40,
      );
      env['VERSION'] = 'v1.0.0-beta.2';
      expect(
        desktopDefines(env, 'linux')['GETMAN_UPDATE_BETA'],
        '1.0.0-beta.2',
      );
      expect(
        () => desktopDefines({'VERSION': 'v1.0.0-beta.2'}, 'windows'),
        throwsFormatException,
      );
      env['VERSION'] = 'v1.0.0-dev';
      expect(() => desktopDefines(env, 'windows'), throwsFormatException);
    },
  );

  test('signing rejects mismatches, empty files and existing output', () async {
    final root = await Directory.systemTemp.createTemp('getman-publisher-');
    addTearDown(() => root.delete(recursive: true));
    final key = await Ed25519().newKeyPair();
    final public = base64Encode((await key.extractPublicKey()).bytes);
    Future<void> sign(String expected) => signDesktop(
      directory: root.path,
      tag: 'v2.0.0',
      publicKey: expected,
      sequence: 1,
      notes: 'test',
      key: key,
    );
    for (final name in installers.values) {
      await File('${root.path}/$name').writeAsString('inert');
    }
    final linux = File('${root.path}/${installers['linux-x64']}');
    final windowsManifest = File('${root.path}/stable-windows-x64.json');
    final linuxManifest = File('${root.path}/stable-linux-x64.json');
    await expectLater(sign('wrong key'), throwsFormatException);
    await linux.writeAsString('');
    await expectLater(sign(public), throwsFormatException);
    expect(windowsManifest.existsSync(), isFalse);
    await linux.writeAsString('inert');
    await linuxManifest.writeAsString('keep');
    await expectLater(sign(public), throwsA(isA<FileSystemException>()));
    expect(windowsManifest.existsSync(), isFalse);
    expect(await linuxManifest.readAsString(), 'keep');
  });

  test('only a beta client accepts a signed numbered beta', () async {
    final root = await Directory.systemTemp.createTemp('getman-beta-');
    addTearDown(() => root.delete(recursive: true));
    final key = await Ed25519().newKeyPair();
    final public = base64Encode((await key.extractPublicKey()).bytes);
    const tag = 'v2.0.0-beta.10';
    const manifest = 'beta-windows-x64.json';
    for (final file in installers.values) {
      await File('${root.path}/${file.replaceFirst('2.0.0', '2.0.0-beta.10')}')
          .writeAsString('inert');
    }
    await signDesktop(
      directory: root.path,
      tag: tag,
      publicKey: public,
      sequence: 11,
      notes: 'Preview',
      key: key,
    );
    final wire = await File('${root.path}/$manifest').readAsString();
    for (final channel in ['stable', 'beta']) {
      final session = http.runWithClient(
        () => DesktopUpdate.create(
          target: 'windows-x64',
          current: channel == 'stable' ? '1.0.0' : '2.0.0-beta.9',
          channel: channel,
          storage: Directory('${root.path}/$channel'),
          publicKey: public,
          minimumSequence: 10,
          certificate: '',
        ),
        () => MockClient((request) async {
          if (request.url.host == 'api.github.com') {
            return http.Response(
              jsonEncode([
                {
                  'tag_name': tag,
                  'prerelease': true,
                  'draft': false,
                  'assets': [
                    {'name': manifest, 'state': 'uploaded'},
                  ],
                },
              ]),
              200,
            );
          }
          expect(channel, 'beta');
          expect(request.url.pathSegments.last, manifest);
          return http.Response(wire, 200);
        }),
      );
      addTearDown(session.close);
      if (channel == 'stable') {
        expect(await session.check(manual: true), isNull);
      } else {
        expect((await session.check(manual: true))!.version, '2.0.0-beta.10');
      }
    }
  });

  for (final target in installers.keys) {
    test('$target restores staging and blocks withdrawal', () async {
      final root = await Directory.systemTemp.createTemp('getman-release-');
      addTearDown(() => root.delete(recursive: true));
      final key = await Ed25519().newKeyPair();
      final signer = await key.extractPublicKey();
      final public = base64Encode(signer.bytes);
      final storage = await root.createTemp('private-');
      const version = '2.0.0';
      final name = installers[target]!;
      final manifest = 'stable-$target.json';
      final old = await File('${root.path}/old.AppImage')
          .writeAsString('previous');
      for (final file in installers.values) {
        await File('${root.path}/$file').writeAsString('inert $file');
      }
      await signDesktop(
        directory: root.path,
        tag: 'v$version',
        publicKey: public,
        sequence: 9,
        notes: 'Signed notes',
        key: key,
      );
      final original = await File('${root.path}/$manifest').readAsString();
      final release = await Release.verify(original, signer);
      expect(release.installer!.name, name);
      expect(release.sequence, 9);
      var wire = original;
      var downloads = 0;
      var corrupt = false;
      DesktopUpdate open({int minimum = 1}) => http.runWithClient(
        () => DesktopUpdate.create(
          target: target,
          current: '1.0.0',
          storage: storage,
          publicKey: public,
          certificate: '',
          minimumSequence: minimum,
          appImage: target == 'linux-x64' ? old.path : null,
        ),
        () => MockClient((request) async {
          if (request.url.toString() ==
              'https://api.github.com/repos/thiagomiranda3/Getman/releases') {
            return http.Response(
              jsonEncode([
                {
                  'tag_name': 'v$version',
                  'draft': false,
                  'prerelease': false,
                  'assets': [
                    for (final file in [name, manifest])
                      {'name': file, 'state': 'uploaded'},
                  ],
                },
              ]),
              200,
            );
          }
          const base =
              'https://github.com/thiagomiranda3/Getman/releases/download/v$version/';
          if (request.url.toString() == '$base$manifest') {
            return http.Response(wire, 200);
          }
          expect(request.url.toString(), '$base$name');
          downloads++;
          return http.Response(corrupt ? 'wrong $name' : 'inert $name', 200);
        }),
      );

      final newer = open(minimum: 10);
      await expectLater(newer.check(manual: true), throwsFormatException);
      await newer.close();
      final session = open();
      addTearDown(session.close);
      wire = original.replaceFirst('signature', 'invalid');
      await expectLater(session.check(manual: true), throwsFormatException);
      expect(downloads, 0);
      wire = original;
      final stale = (await session.check(manual: false))!;
      expect(stale.changelog, 'Signed notes');
      expect(stale.assetUrl, isNull);
      final approved = (await session.check(manual: true))!;
      await expectLater(session.stage(stale, (_) {}), throwsStateError);
      expect(downloads, 0);
      corrupt = true;
      await expectLater(session.stage(approved, (_) {}), throwsFormatException);
      await expectLater(session.install(approved), throwsStateError);
      corrupt = false;
      final progress = <UpdateTransfer>[];
      await session.stage((await session.check(manual: true))!, progress.add);
      expect(progress.last.fraction, 1);
      expect(progress.last.verified, isTrue);
      expect(progress.last.transferred, release.installer!.size);
      expect(progress.last.saved, 0);
      final total = downloads;
      await session.close();
      final restored = open();
      addTearDown(restored.close);
      final ready = (await restored.check(manual: true))!;
      await restored.stage(ready, progress.add);
      expect(progress.last.saved, release.installer!.size);
      expect(progress.last.secondsLeft, isNull);
      expect(downloads, total);
      wire = await release
          .withRevocations(versions: {version}, nextSequence: 10)
          .sign(key);
      await expectLater(restored.install(ready), throwsStateError);
      expect(await restored.check(manual: true), isNull);
      wire = original;
      await expectLater(restored.check(manual: true), throwsFormatException);
      expect(downloads, total);
      expect(await old.readAsString(), 'previous');
    });
  }
}
