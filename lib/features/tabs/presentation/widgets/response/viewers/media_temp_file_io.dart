// Native media previews. Each player holds an exclusive lock on a small
// sidecar, not on the media file that the decoder has to open on Windows.
// A second process may collect an abandoned preview only after obtaining
// a lock on that same sidecar. See media_temp_file.dart for web routing.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

const _sweepInterval = Duration(days: 1);
final _legacy = RegExp(r'^getman_media_[0-9]{13}\..+$');
final _leaseName = RegExp(
  r'^\.(?<media>getman_media_(?<pid>[0-9]+)_[0-9a-f]{32}\..+)\.lock$',
);
final _safeSuffix = RegExp(r'^[a-zA-Z0-9_+.-]+$');
final _active = <String, RandomAccessFile>{};
final _retired = <String>{};
DateTime Function() _now = DateTime.now;
({String root, DateTime at, Future<void> done})? _sweep;

File _sidecar(File file) =>
    File('${file.parent.path}/.${p.basename(file.path)}.lock');

Future<FileSystemEntityType> _typeOf(String path) =>
    // Keep cache checks off the UI thread. Do not follow redirected entries.
    // ignore: avoid_slow_async_io
    FileSystemEntity.type(path, followLinks: false);

/// Reserves a unique preview even for concurrent writes in the same tick.
/// If locking is unavailable, fail before writing any bytes so the caller
/// can fall back to the binary viewer.
Future<String> writeMediaTempFile(Uint8List bytes, String ext) async {
  final tmp = await getTemporaryDirectory();
  final dir = Directory('${tmp.path}/getman_media');
  await dir.create(recursive: true);
  if (await _typeOf(dir.path) != FileSystemEntityType.directory) {
    throw const FileSystemException('Media cache is not a directory.');
  }
  await _sweepIfDue(dir);

  final id = const Uuid().v4().replaceAll('-', '');
  final suffix = _safeSuffix.hasMatch(ext) ? ext : 'bin';
  final file = File('${dir.path}/getman_media_${pid}_$id.$suffix');
  final sidecar = _sidecar(file);
  await sidecar.create(exclusive: true);
  RandomAccessFile? lease;
  var created = false;
  try {
    lease = await sidecar.open(mode: FileMode.append);
    await lease.lock();
    await file.create(exclusive: true);
    created = true;
    await file.writeAsBytes(bytes);
    _active[file.path] = lease;
    return file.path;
  } on Object {
    await _release(file, lease, created: created);
    rethrow;
  }
}

/// A player can only release its own file. A delayed or repeated release
/// cannot remove another player's data or close its lock.
Future<void> deleteMediaTempFile(String path) async {
  final lease = _active.remove(path);
  if (lease != null) await _release(File(path), lease, created: true);
}

Future<bool> _remove(File file) async {
  try {
    await file.delete();
    return true;
  } on PathNotFoundException {
    return true;
  } on FileSystemException {
    return false;
  }
}

Future<void> _release(
  File file,
  RandomAccessFile? lease, {
  required bool created,
}) async {
  final sidecar = _sidecar(file);
  final removed = !created || await _remove(file);
  try {
    await lease?.close();
  } on FileSystemException {
    // An OS lock is also released on process exit.
  }
  if (!removed || !await _remove(sidecar)) {
    // A busy decoder can delay deletion on Windows. Only retry our own
    // known releases, never an arbitrary lock from another isolate.
    _retired.add(sidecar.path);
  }
}

Future<void> _sweepIfDue(Directory dir) {
  final now = _now();
  final last = _sweep;
  if (last != null &&
      last.root == dir.path &&
      !now.isBefore(last.at) &&
      now.difference(last.at) < _sweepInterval) {
    return last.done;
  }
  final done = _collect(dir, now);
  _sweep = (root: dir.path, at: now, done: done);
  return done;
}

Future<void> _collect(Directory dir, DateTime now) async {
  try {
    await for (final entry in dir.list(followLinks: false)) {
      if (entry is! File) continue;
      try {
        final name = p.basename(entry.path);
        final match = _leaseName.firstMatch(name);
        if (match != null) {
          // POSIX locks are process-wide. Even opening and closing a
          // second descriptor here can release a sibling isolate's lock.
          if (match.namedGroup('pid') == '$pid' &&
              !_retired.contains(entry.path)) {
            continue;
          }
          final media = File('${dir.path}/${match.namedGroup('media')}');
          await _collectPreview(media, entry, now);
        } else if (_legacy.hasMatch(name) && await _old(entry, now)) {
          // Previous builds used only a timestamp and no lock. Leave fresh
          // files alone while older instances may still be playing them.
          await _remove(entry);
        }
      } on FileSystemException {
        // Busy, unreadable, or already removed by another collector.
      }
    }
  } on FileSystemException {
    // Best effort. The cache can disappear during enumeration.
  }
}

Future<bool> _old(File file, DateTime now) async =>
    // The cache can contain many orphans after a crash. Never block UI I/O.
    // ignore: avoid_slow_async_io
    now.difference(await file.lastModified()) >= _sweepInterval;

Future<void> _collectPreview(File media, File sidecar, DateTime now) async {
  // The sidecar exists briefly before the writer takes its lock. Skip that
  // window and only clear a lone marker after a full sweep interval.
  final type = await _typeOf(media.path);
  if (type == FileSystemEntityType.notFound) {
    if (!await _old(sidecar, now)) return;
  } else if (type != FileSystemEntityType.file) {
    return;
  }

  // Read mode cannot recreate a missing marker. A shared lock is
  // incompatible with a player's exclusive lock and never waits for it.
  final handle = await sidecar.open();
  try {
    await handle.lock(FileLock.shared);
    if (!await _remove(media)) return;
  } finally {
    await handle.close();
  }
  if (await _remove(sidecar)) _retired.remove(sidecar.path);
}

/// Simulates the first preview of another session without releasing live
/// players. The clock override is only for the daily sweep in tests.
@visibleForTesting
void resetMediaTempPurgeForTesting({DateTime Function()? clock}) {
  _sweep = null;
  _now = clock ?? DateTime.now;
}
