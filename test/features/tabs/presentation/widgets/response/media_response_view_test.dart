import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/binary_response_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/media_response_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/media_temp_file_io.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Source extends MediaPreviewSource {
  final writes = <Completer<String>>[];
  final players = <_Player>[];
  final removed = <String>[];

  @override
  Future<String> write(Uint8List bytes, String extension) {
    final write = Completer<String>();
    writes.add(write);
    return write.future;
  }

  @override
  Player createPlayer() {
    final player = _Player();
    players.add(player);
    return Player(platformPlayer: player);
  }

  @override
  Future<void> remove(String path) async {
    removed.add(path);
  }
}

class _Player extends PlatformPlayer {
  new() : super(configuration: const PlayerConfiguration());

  final opened = Completer<void>();
  final stopped = Completer<void>();
  int disposals = 0;

  @override
  Future<void> open(Playable playable, {bool play = true}) => opened.future;

  @override
  Future<void> dispose() async {
    disposals++;
    await stopped.future;
    await super.dispose();
  }
}

class _FakePathProvider extends PathProviderPlatform {
  new(this.tempPath);

  final String tempPath;

  @override
  Future<String?> getTemporaryPath() async => tempPath;
}

Future<void> _pump(
  WidgetTester tester, {
  required Uint8List bytes,
  bool isVideo = false,
  MediaPreviewSource source = const MediaPreviewSource(),
}) {
  return tester.pumpWidget(
    MaterialApp(
      theme: resolveTheme('classic')(Brightness.light, isCompact: false),
      home: Scaffold(
        body: MediaResponseView(
          bytes: bytes,
          source: source,
          isVideo: isVideo,
          contentType: isVideo ? 'video/mp4' : 'audio/mpeg',
          url: isVideo ? 'https://x/a.mp4' : 'https://x/a.mp3',
        ),
      ),
    ),
  );
}

/// Lets the doomed native load fail and the fallback render. The failure
/// (a platform-channel reply from the pluginless test VM) only arrives under
/// real async — hence runAsync — and the trailing bounded pump renders the
/// resulting setState without risking a settle-hang on the loading spinner.
Future<void> _letLoadFail(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 150)),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
}

void main() {
  testWidgets('constructs and shows controls/fallback', (tester) async {
    await _pump(tester, bytes: Uint8List.fromList([0, 1, 2, 3]));
    await _letLoadFail(tester);
    expect(find.byType(MediaResponseView), findsOneWidget);
    expect(
      tester.takeException(),
      isNull,
    ); // failure must be caught, not thrown
  });

  testWidgets('audio degrades to the binary save card in the test VM', (
    tester,
  ) async {
    final bytes = Uint8List.fromList([0, 1, 2, 3]);
    await _pump(tester, bytes: bytes);
    await _letLoadFail(tester);

    final fallback = tester.widget<BinaryResponseView>(
      find.byType(BinaryResponseView),
    );
    expect(fallback.bytes, same(bytes));
    expect(fallback.contentType, 'audio/mpeg');
    expect(tester.takeException(), isNull);
  });

  testWidgets('video variant degrades the same way', (tester) async {
    await _pump(tester, bytes: Uint8List.fromList([0, 1, 2, 3]), isVideo: true);
    await _letLoadFail(tester);

    expect(find.byType(BinaryResponseView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows a spinner while the load is still in flight', (
    tester,
  ) async {
    await _pump(tester, bytes: Uint8List.fromList([0, 1, 2, 3]));
    // The first built frame precedes the async failure landing.
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await _letLoadFail(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new bytes instance restarts the player pipeline', (
    tester,
  ) async {
    final bytesA = Uint8List.fromList([0, 1, 2, 3]);
    await _pump(tester, bytes: bytesA);
    await _letLoadFail(tester);
    expect(find.byType(BinaryResponseView), findsOneWidget);

    // Re-send: same length, fresh instance — didUpdateWidget must reset to
    // the loading state and start over.
    final bytesB = Uint8List.fromList([3, 2, 1, 0]);
    await _pump(tester, bytes: bytesB);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await _letLoadFail(tester);
    final fallback = tester.widget<BinaryResponseView>(
      find.byType(BinaryResponseView),
    );
    expect(fallback.bytes, same(bytesB));
    expect(tester.takeException(), isNull);
  });

  testWidgets('an identical bytes instance does not restart', (tester) async {
    final bytes = Uint8List.fromList([0, 1, 2, 3]);
    await _pump(tester, bytes: bytes);
    await _letLoadFail(tester);
    expect(find.byType(BinaryResponseView), findsOneWidget);

    await _pump(tester, bytes: bytes);
    // No loading reset: still the fallback card, no spinner frame.
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(BinaryResponseView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('native playback ownership', () {
    for (final interrupt in [
      'dismiss',
      'replace',
      'open failed',
      'stale open',
    ]) {
      testWidgets('releases before deleting on $interrupt', (tester) async {
        final source = _Source();
        await _pump(tester, bytes: Uint8List(1), source: source);
        source.writes.single.complete('/synthetic.mp3');
        await tester.pump();
        final player = source.players.single;
        if (interrupt == 'stale open') {
          await tester.pumpWidget(const SizedBox.shrink());
        }
        if (interrupt == 'open failed') {
          player.opened.completeError(Exception('failed open'));
        } else {
          player.opened.complete();
        }
        await tester.pump();
        if (interrupt == 'replace') {
          await _pump(tester, bytes: Uint8List(2), source: source);
        } else if (interrupt == 'dismiss') {
          await tester.pumpWidget(const SizedBox.shrink());
        }
        expect(player.disposals, 1);
        expect(source.removed, isEmpty);
        player.stopped.complete();
        await tester.pump();
        expect(source.removed, ['/synthetic.mp3']);
        await tester.pumpWidget(const SizedBox.shrink());
        if (interrupt == 'replace') {
          source.writes.last.complete('/new.mp3');
          await tester.pump();
          expect(source.removed, ['/synthetic.mp3', '/new.mp3']);
          expect(source.players, hasLength(1));
        }
        expect(player.disposals, 1);
      });
    }

    for (final failed in [false, true]) {
      testWidgets('a late open cannot replace the second A (failed=$failed)', (
        tester,
      ) async {
        final source = _Source();
        final a = Uint8List(1);
        await _pump(tester, bytes: a, source: source);
        source.writes.single.complete('/old.mp3');
        await tester.pump();
        final old = source.players.single;
        await _pump(tester, bytes: Uint8List(2), source: source);
        await _pump(tester, bytes: a, source: source);
        source.writes[1].completeError(Exception('abandoned write'));
        source.writes.last.complete('/current.mp3');
        await tester.pump();
        final current = source.players.last;
        current.opened.complete();
        await tester.pump();
        if (failed) {
          old.opened.completeError(Exception('abandoned open'));
        } else {
          old.opened.complete();
        }
        await tester.pump();
        expect(old.disposals, 1);
        expect(source.removed, isEmpty);
        old.stopped.completeError(Exception('abandoned dispose'));
        await tester.pump();
        expect(find.byKey(const ValueKey('audio_play_pause')), findsOneWidget);
        expect(source.removed, ['/old.mp3']);
        expect(current.disposals, 0);
        await tester.pumpWidget(const SizedBox.shrink());
        current.stopped.complete();
        await tester.pump();
        expect(current.disposals, 1);
        expect(source.removed, ['/old.mp3', '/current.mp3']);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('only the latest A can open when bytes return A → B → A', (
      tester,
    ) async {
      final source = _Source();
      final a = Uint8List(1);
      await _pump(tester, bytes: a, source: source);
      await _pump(tester, bytes: Uint8List(2), source: source);
      await _pump(tester, bytes: a, source: source);
      source.writes.first.complete('/old.mp3');
      source.writes[1].complete('/other.mp3');
      await tester.pump();
      expect(source.players, isEmpty);
      expect(source.removed, ['/old.mp3', '/other.mp3']);
      source.writes.last.complete('/current.mp3');
      await tester.pump();
      final player = source.players.single;
      player.opened.complete();
      await tester.pump();
      expect(find.byKey(const ValueKey('audio_play_pause')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      player.stopped.complete();
      await tester.pump();
      expect(source.removed.last, '/current.mp3');
    });
  });

  group('temp-file hygiene', () {
    // With path_provider faked, writeMediaTempFile succeeds for real and the
    // load fails one step later, at Player() (media_kit is uninitialized in
    // the test VM) — so these tests exercise the catch path's file cleanup
    // with actual files on disk. Successful native playback is also covered
    // in the macOS integration suite.
    late Directory tempDir;
    late PathProviderPlatform previousPlatform;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('media_view_test');
      previousPlatform = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
      resetMediaTempPurgeForTesting();
    });

    tearDown(() {
      PathProviderPlatform.instance = previousPlatform;
      resetMediaTempPurgeForTesting();
      tempDir.deleteSync(recursive: true);
    });

    List<FileSystemEntity> mediaFiles() {
      final dir = Directory('${tempDir.path}/getman_media');
      return dir.existsSync() ? dir.listSync() : const [];
    }

    // The IO callbacks need real event-loop turns and their continuations
    // need fake-time pumps. The fallback renders before the asynchronous
    // file deletion finishes, so observe both before starting a new load.
    Future<void> waitForCleanup(WidgetTester tester) async {
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump();
        if (find.byType(BinaryResponseView).evaluate().isNotEmpty &&
            mediaFiles().isEmpty) {
          return;
        }
      }
      fail('Media did not fall back and clean up its temporary files');
    }

    testWidgets('a failed load deletes the temp file it wrote', (tester) async {
      await _pump(tester, bytes: Uint8List.fromList([0, 1, 2, 3]));
      await waitForCleanup(tester);

      expect(find.byType(BinaryResponseView), findsOneWidget);
      expect(
        mediaFiles(),
        isEmpty,
        reason:
            'the catch path must delete the file written before Player() '
            'threw',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('re-sends do not accumulate temp files', (tester) async {
      await _pump(tester, bytes: Uint8List.fromList([0, 1, 2, 3]));
      await waitForCleanup(tester);

      await _pump(tester, bytes: Uint8List.fromList([3, 2, 1, 0]));
      await waitForCleanup(tester);

      expect(find.byType(BinaryResponseView), findsOneWidget);
      expect(mediaFiles(), isEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
