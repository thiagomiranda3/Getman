// test/features/tabs/presentation/widgets/response/media_temp_file_io_test.dart
//
// Lifetime and cleanup of native media previews. Every test, including
// the lock holder in a child process, uses a fresh fake path_provider root.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/media_temp_file_io.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../../../../../../integration_test/support/test_profile_paths.dart';

class _FakePathProvider extends PathProviderPlatform {
  new(this.tempPath);

  final String tempPath;

  @override
  Future<String?> getTemporaryPath() async => tempPath;
}

Future<void> _anotherIsolate(String root) async {
  PathProviderPlatform.instance = _FakePathProvider(root);
  final path = await writeMediaTempFile(Uint8List.fromList([8]), 'mp4');
  await deleteMediaTempFile(path);
}

final bool _skipLockProbe =
    Platform.isWindows ||
    !Platform.environment.containsKey('GETMAN_TEST_STDIO');

// The fake cache still receives a real partial file. Only the failing
// operation is intercepted, so cleanup is checked against the filesystem.
class _FaultyFile extends Fake implements File {
  new(this.file, {this.busy = false});
  final File file;
  final bool busy;

  @override
  String get path => file.path;
  @override
  Directory get parent => file.parent;

  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) =>
      file.create(recursive: recursive, exclusive: exclusive);

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) async {
    await file.writeAsBytes([bytes.first]);
    throw const FileSystemException('Interrupted preview');
  }

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async =>
      _UnsupportedLock();

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) {
    if (busy) throw const FileSystemException('Decoder is closing');
    return file.delete(recursive: recursive);
  }
}

class _UnsupportedLock extends Fake implements RandomAccessFile {
  @override
  Future<RandomAccessFile> lock([
    FileLock mode = FileLock.exclusive,
    int start = 0,
    int end = -1,
  ]) async => throw const FileSystemException('No file locks');

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late PathProviderPlatform previousPlatform;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('media_temp_file_test');
    previousPlatform = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    resetMediaTempPurgeForTesting();
  });

  tearDown(() {
    PathProviderPlatform.instance = previousPlatform;
    resetMediaTempPurgeForTesting();
    tempDir.deleteSync(recursive: true);
  });

  Directory mediaDir() => Directory('${tempDir.path}/getman_media');

  test('simultaneous previews keep distinct paths and bytes', () async {
    resetMediaTempPurgeForTesting(clock: () => DateTime.utc(2027));
    final paths = await Future.wait([
      for (var i = 0; i < 64; i++)
        writeMediaTempFile(Uint8List.fromList([i]), 'mp4'),
    ]);
    addTearDown(() => Future.wait(paths.map(deleteMediaTempFile)));
    expect(paths.toSet(), hasLength(paths.length));
    for (final (i, path) in paths.indexed) {
      expect(File(path).readAsBytesSync(), [i]);
    }
    await deleteMediaTempFile(paths.first);
    expect(File(paths.last).readAsBytesSync(), [paths.length - 1]);
  });

  test('starting another session leaves a live preview alone', () async {
    final first = await writeMediaTempFile(Uint8List.fromList([1]), 'mp4');
    addTearDown(() => deleteMediaTempFile(first));
    resetMediaTempPurgeForTesting();
    final second = await writeMediaTempFile(Uint8List.fromList([2]), 'mp3');
    addTearDown(() => deleteMediaTempFile(second));
    expect(File(first).existsSync(), isTrue);
    expect(File(first).readAsBytesSync(), [1]);
    expect(File(second).readAsBytesSync(), [2]);
  });

  test('a foreign path is never accepted as a local player release', () async {
    final other = File('${mediaDir().path}/getman_media_42_${'a' * 32}.opus')
      ..createSync(recursive: true)
      ..writeAsStringSync('live');
    await deleteMediaTempFile(other.path);
    expect(other.readAsStringSync(), 'live');
    final path = await writeMediaTempFile(Uint8List.fromList([3]), 'opus');
    await deleteMediaTempFile(path);
    expect(other.readAsStringSync(), 'live');
  });

  test(
    'a sweep in a sibling isolate cannot release our process lock',
    () async {
      final path = await writeMediaTempFile(Uint8List.fromList([7]), 'mp4');
      addTearDown(() => deleteMediaTempFile(path));
      final root = tempDir.path;
      await Isolate.run(() => _anotherIsolate(root));
      expect(File(path).readAsBytesSync(), [7]);
      final lease = mediaDir().listSync().singleWhere(
        (f) => f.path.endsWith('.lock'),
      );
      // Another open in this process would invalidate the very lock being
      // checked on POSIX, so probe it from outside the test runner.
      final probe = await Process.run('python3', [
        '-c',
        '''
import errno, fcntl, sys
with open(sys.argv[1], 'rb') as lease:
    try:
        fcntl.lockf(lease, fcntl.LOCK_SH | fcntl.LOCK_NB)
    except OSError as e:
        sys.exit(0 if e.errno in (errno.EAGAIN, errno.EACCES) else 2)
    sys.exit(1)
''',
        lease.path,
      ]);
      expect(probe.exitCode, 0, reason: 'the player must still hold its lock');
    },
    skip: _skipLockProbe,
  );

  test('a foreign lock protects playback until the process exits', () async {
    final dir = mediaDir()..createSync();
    final process = await Process.start('python3', [
      '-c',
      r'''
import fcntl, os, sys
name = 'getman_media_%d_%s.webm' % (os.getpid(), 'a' * 32)
with open('.' + name + '.lock', 'xb') as lease:
    fcntl.lockf(lease, fcntl.LOCK_EX)
    with open(name, 'xb') as preview:
        preview.write(b'playing')
    sys.stdout.write(name + '\n')
    sys.stdout.flush()
    sys.stdin.readline()
''',
    ], workingDirectory: dir.path);
    var closed = false;
    addTearDown(() async {
      if (!closed) await process.stdin.close();
      await process.exitCode;
    });
    final name = await process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 10));
    final media = File('${dir.path}/$name');
    final lock = File('${dir.path}/.$name.lock');
    final old = DateTime.now().subtract(const Duration(days: 3));
    media.setLastModifiedSync(old);
    lock.setLastModifiedSync(old);

    final first = await writeMediaTempFile(Uint8List.fromList([7]), 'mp3');
    addTearDown(() => deleteMediaTempFile(first));
    expect(media.readAsStringSync(), 'playing');
    expect(lock.existsSync(), isTrue);
    await process.stdin.close();
    closed = true;
    expect(await process.exitCode, 0);

    resetMediaTempPurgeForTesting();
    final second = await writeMediaTempFile(Uint8List.fromList([8]), 'mp3');
    addTearDown(() => deleteMediaTempFile(second));
    expect(media.existsSync(), isFalse);
    expect(lock.existsSync(), isFalse);
    expect(File(first).readAsBytesSync(), [7]);
  }, skip: _skipLockProbe);

  test('an integration profile cannot purge a different session', () async {
    final live = File('${mediaDir().path}/getman_media_live.mp4')
      ..createSync(recursive: true)
      ..writeAsStringSync('other session');
    final profile = tempDir.createTempSync('isolated');
    useTestProfilePaths(profile);
    final path = await writeMediaTempFile(Uint8List.fromList([1, 2]), 'mp4');
    expect(path, startsWith('${profile.path}/getman_media/'));
    expect(live.readAsStringSync(), 'other session');
    await deleteMediaTempFile(path);
    expect(live.readAsStringSync(), 'other session');
  });

  test(
    'writes into the getman_media subdirectory and returns the path',
    () async {
      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      final path = await writeMediaTempFile(bytes, 'mp4');
      addTearDown(() => deleteMediaTempFile(path));

      final file = File(path);
      expect(file.existsSync(), isTrue);
      expect(file.parent.path, mediaDir().path);
      expect(path, endsWith('.mp4'));
      expect(file.readAsBytesSync(), bytes);
    },
  );

  test('deleteMediaTempFile removes a written file', () async {
    final path = await writeMediaTempFile(Uint8List.fromList([9]), 'mp3');
    expect(File(path).existsSync(), isTrue);

    await deleteMediaTempFile(path);
    expect(File(path).existsSync(), isFalse);
    expect(mediaDir().listSync(), isEmpty);
  });

  test('deleteMediaTempFile is best-effort on a missing path', () async {
    // Must complete silently — callers fire-and-forget it from dispose.
    await deleteMediaTempFile('${tempDir.path}/getman_media/nope.mp4');
  });

  for (final suffix in ['.mp4', '.lock']) {
    test('a $suffix failure leaves neither data nor a marker', () async {
      final normal = Zone.current;
      final write = IOOverrides.runZoned(
        () => writeMediaTempFile(Uint8List.fromList([3, 4]), 'mp4'),
        createFile: (path) {
          final file = normal.run(() => File(path));
          return path.endsWith(suffix) ? _FaultyFile(file) : file;
        },
      );
      await expectLater(
        write,
        throwsA(
          isA<FileSystemException>().having(
            (e) => e.message,
            'message',
            suffix == '.lock' ? 'No file locks' : 'Interrupted preview',
          ),
        ),
      );
      expect(mediaDir().listSync(), isEmpty);
    });
  }

  test('a failed player release can be retried in the same process', () async {
    final first = await writeMediaTempFile(Uint8List.fromList([7]), 'mp4');
    final normal = Zone.current;
    await IOOverrides.runZoned(
      () => deleteMediaTempFile(first),
      createFile: (path) {
        final file = normal.run(() => File(path));
        return path == first ? _FaultyFile(file, busy: true) : file;
      },
    );
    expect(File(first).readAsBytesSync(), [7]);
    resetMediaTempPurgeForTesting();
    final second = await writeMediaTempFile(Uint8List.fromList([1]), 'mp4');
    await deleteMediaTempFile(second);
    expect(mediaDir().listSync(), isEmpty);
  });

  test(
    'startup and daily sweeps handle old formats and abandoned sidecars',
    () async {
      var now = DateTime.utc(2027);
      resetMediaTempPurgeForTesting(clock: () => now);
      final dir = mediaDir()..createSync();
      File seed(String name, {bool old = false}) => File('${dir.path}/$name')
        ..writeAsBytesSync([0xDE, 0xAD])
        ..setLastModifiedSync(
          old ? now.subtract(const Duration(days: 3)) : now,
        );
      final stale = seed('getman_media_1700000000000.mp4', old: true);
      final recent = seed('getman_media_1700000000001.mp3');
      final unrelated = seed('getman_media_unrelated.mp4', old: true);
      final orphan = seed(
        '.getman_media_99999999_${'a' * 32}.custom.lock',
        old: true,
      );
      final pending = seed(
        '.getman_media_99999999_${'b' * 32}.multichannel.lock',
      );

      Future<void> preview() async {
        final path = await writeMediaTempFile(Uint8List.fromList([3]), 'mp4');
        await deleteMediaTempFile(path);
      }

      await preview();
      expect(stale.existsSync(), isFalse);
      expect(orphan.existsSync(), isFalse);
      expect(recent.existsSync(), isTrue);
      expect(pending.existsSync(), isTrue);

      final late = seed('getman_media_1700000000002.webm', old: true);
      now = now.add(const Duration(hours: 23));
      await preview();
      expect(late.existsSync(), isTrue);
      now = now.add(const Duration(hours: 1));
      await preview();
      expect(late.existsSync(), isFalse);
      expect(recent.existsSync(), isFalse);
      expect(pending.existsSync(), isFalse);
      expect(unrelated.existsSync(), isTrue);
    },
  );

  test(
    'a linked cache directory is never used for previews or cleanup',
    () async {
      final other = tempDir.createTempSync('other');
      final foreign = File('${other.path}/getman_media_1700000000000.mp4')
        ..writeAsBytesSync([7])
        ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 3)));
      Link(mediaDir().path).createSync(other.path);
      await expectLater(
        writeMediaTempFile(Uint8List.fromList([4]), 'mp4'),
        throwsA(isA<FileSystemException>()),
      );
      expect(other.listSync(), hasLength(1));
      expect(foreign.readAsBytesSync(), [7]);
    },
    skip: Platform.isWindows,
  );
}
