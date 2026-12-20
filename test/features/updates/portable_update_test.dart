// Real supervisor, disposable signatures and inert shell runners on POSIX.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_update_kit/portable.dart';
import 'package:getman/features/updates/data/datasources/portable_profile_io.dart';
import 'package:path/path.dart' as p;

import '../../../tool/update_pilot/seal_portable.dart';

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('portable-getman-');
  });
  tearDown(() => root.delete(recursive: true));

  test('only launcher profiles in the installed data tree are accepted', () {
    final dir = Directory(p.join(root.path, 'versions', '1.0.0'))
      ..createSync(recursive: true);
    final exe = File(p.join(dir.path, 'getman'));
    String resolve(String name, {bool ticket = true}) =>
        resolvePortableProfile(exe, {
          if (ticket) 'UPDATE_TRIAL': '0' * 32,
          'UPDATE_PROFILE': p.join(root.path, 'data', name),
        });
    for (final name in ['original', 'trial-abc']) {
      final profile = Directory(p.join(root.path, 'data', name))
        ..createSync(recursive: true);
      expect(resolve(name), profile.path);
    }
    expect(() => resolve('original', ticket: false), throwsFormatException);
    expect(() => resolve('trial-missing'), throwsFormatException);
    expect(() => resolve('other'), throwsFormatException);
    expect(() => resolve('../data/original'), throwsFormatException);
    if (!Platform.isWindows) {
      Link(p.join(root.path, 'data', 'trial-link')).createSync(root.path);
      expect(() => resolve('trial-link'), throwsFormatException);
    }
  });

  test('a failed portable upgrade restores the last healthy draft', () async {
    final key = await Ed25519().newKeyPair();
    final public = await key.extractPublicKey();
    Future<Map<String, dynamic>> build(
      Directory home,
      String version,
      String action,
    ) async {
      await Directory('${home.path}/data/original').create(recursive: true);
      await File('${home.path}/GetmanLauncher').create();
      final slot = await Directory('${home.path}/versions/$version')
          .create(recursive: true);
      final binary = await File('${slot.path}/getman').writeAsString(
        '#!/bin/sh\nset -eu\ncd "\$UPDATE_PROFILE"\n$action\n'
        'echo "UPDATE_READY \$UPDATE_TRIAL"\n',
      );
      expect((await Process.run('chmod', ['755', binary.path])).exitCode, 0);
      await sealPortable(
        root: home,
        version: version,
        publicKey: base64Encode(public.bytes),
        key: key,
      );
      return jsonDecode(await File('${home.path}/portable.json').readAsString())
          as Map<String, dynamic>;
    }

    final first = await build(root, '1.0.0', 'echo original > draft');
    final app = PortableInstallation(
      root: root,
      app: first['app'] as String,
      entry: first['entry'] as String,
      key: public,
      version: first['version'] as String,
      signature: first['signature'] as String,
      platformCheck: (_) async => true,
      freeBytes: (_) async => 1 << 30,
    );
    expect((await app.run()).version, '1.0.0');
    Future<void> stage(String version, String action) async {
      final other = await Directory.systemTemp.createTemp('incoming-');
      addTearDown(() => other.delete(recursive: true));
      final info = await build(other, version, action);
      final dir = Directory('${other.path}/versions/$version');
      final sig = info['signature'] as String;
      await expectLater(
        app.stage(dir, version, first['signature'] as String),
        throwsFormatException,
      );
      await app.stage(dir, version, sig);
    }

    await stage(
      '2.0.0',
      'grep -Eq "^(original|edited)\$" draft\necho edited > draft',
    );
    expect((await app.run()).version, '2.0.0');
    await stage('3.0.0', 'echo broken > draft\nexit 1');
    final result = await app.run();
    expect(result.rolledBack, isTrue);
    expect(result.version, '2.0.0');
    expect((await app.run()).version, '2.0.0');
    expect(
      await File('${root.path}/data/original/draft').readAsString(),
      'original\n',
    );
  }, skip: Platform.isWindows);
}
