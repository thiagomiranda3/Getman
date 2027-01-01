import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/home/presentation/widgets/tab_content_stack.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/widgets/response/media_preview_tab.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/binary_response_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/media_response_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/media_temp_file_io.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Source extends MediaPreviewSource {
  final writes = <Completer<String>>[];
  int bytesWritten = 0;
  Uint8List? lastBytes;
  final players = <_Player>[];
  final removed = <String>[];

  @override
  Future<String> write(Uint8List bytes, String extension) {
    bytesWritten += bytes.length;
    lastBytes = bytes;
    final write = Completer<String>();
    writes.add(write);
    return write.future;
  }

  @override
  MediaPreviewPlayer createPlayer() {
    final player = _Player();
    players.add(player);
    return MediaPreviewPlayer(platformPlayer: player);
  }

  @override
  VideoController createVideoController(Player player) => _Video(player);

  @override
  Future<void> remove(String path) async {
    removed.add(path);
  }
}

class _Video extends Fake implements VideoController {
  new(this.player);

  @override
  final Player player;

  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);
}

class _Player extends PlatformPlayer {
  new() : super(configuration: const PlayerConfiguration());

  final opened = Completer<void>();
  final stopped = Completer<void>();
  int disposals = 0;
  int plays = 0;
  int pauses = 0;
  Completer<void>? starting;
  Completer<void>? pausing;

  void publish(bool playing) {
    state = state.copyWith(playing: playing);
    if (!playingController.isClosed) playingController.add(playing);
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) => opened.future;

  @override
  Future<void> play() async {
    plays++;
    if (starting != null) await starting!.future;
    publish(true);
  }

  @override
  Future<void> playOrPause() => state.playing ? pause() : play();

  @override
  Future<void> pause() async {
    pauses++;
    if (pausing != null) await pausing!.future;
    publish(false);
  }

  @override
  Future<void> dispose() async {
    disposals++;
    await stopped.future;
    await super.dispose();
  }
}

class _Preview {
  new({this.video = false});

  final bool video;
  final source = _Source();
  Uint8List bytes = Uint8List(1);
  _Player get player => source.players.single;
  static const _tabs = [
    HttpRequestTabEntity(
      tabId: 'a',
      config: HttpRequestConfigEntity(id: 'a'),
    ),
    HttpRequestTabEntity(
      tabId: 'b',
      config: HttpRequestConfigEntity(id: 'b'),
    ),
  ];

  Future<void> pump(
    WidgetTester tester, {
    int activeIndex = 0,
    bool split = false,
    bool raw = false,
    Widget Function(Widget)? wrap,
  }) {
    final body = raw
        ? BinaryResponseView(
            bytes: bytes,
            contentType: 'audio/mpeg',
            url: null,
            placeholderBody: '',
          )
        : MediaResponseView(
            bytes: bytes,
            source: source,
            isVideo: video,
            contentType: video ? 'video/mp4' : 'audio/mpeg',
            url: null,
          );
    return tester.pumpWidget(
      MaterialApp(
        theme: resolveTheme('classic')(Brightness.light, isCompact: false),
        home: Scaffold(
          body: TabContentStack(
            tabs: _tabs,
            activeIndex: activeIndex,
            splitLeftId: split ? 'a' : null,
            splitRightId: split ? 'b' : null,
            childBuilder: (id) => id == 'a'
                ? wrap?.call(body) ?? body
                : const Center(child: Text('Other tab')),
          ),
        ),
      ),
    );
  }

  Future<void> open(
    WidgetTester tester, {
    bool split = false,
    Widget Function(Widget)? wrap,
  }) async {
    await pump(tester, split: split, wrap: wrap);
    source.writes.single.complete(video ? '/fake.mp4' : '/fake.mp3');
    await tester.pump();
    player.state = player.state.copyWith(
      duration: const Duration(seconds: 12),
      position: const Duration(seconds: 3),
    );
    player.opened.complete();
    await tester.pump();
  }

  Future<void> play(WidgetTester tester) async {
    if (video) {
      final view = tester.widget<Video>(find.byType(Video));
      unawaited(view.controller.player.play());
    } else {
      await tester.tap(find.byKey(const ValueKey('audio_play_pause')));
    }
    await tester.pump();
    expect(player.plays, greaterThan(0));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    player.stopped.complete();
    await tester.pump();
    expect(player.disposals, 1);
    expect(tester.takeException(), isNull);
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
  group('playback visibility', () {
    for (final video in [false, true]) {
      testWidgets('unseen replies defer file and player work (video=$video)', (
        tester,
      ) async {
        final preview = _Preview(video: video);
        final source = preview.source;
        // Start with no reply, leave this tab and receive four media replies.
        await preview.pump(tester, wrap: (_) => const SizedBox.shrink());
        await preview.pump(
          tester,
          activeIndex: 1,
          wrap: (_) => const SizedBox.shrink(),
        );
        for (var i = 0; i < 4; i++) {
          preview.bytes = Uint8List(256 * 1024)..[0] = i;
          await preview.pump(tester, activeIndex: 1);
          if (source.writes.length > i) {
            source.writes[i].complete('/unused-$i');
            await tester.pump();
            source.players[i].opened.complete();
            source.players[i].stopped.complete();
            await tester.pump();
          }
        }
        final hidden = (
          source.writes.length,
          source.bytesWritten,
          source.players.length,
        );
        expect(hidden, (0, 0, 0));
        await preview.open(tester);
        expect(source.lastBytes, same(preview.bytes));
        expect(source.bytesWritten, 256 * 1024);
        expect(preview.player.plays, 0);
        await preview.close(tester);
      });
    }

    testWidgets('a pending write finishes hidden without opening a decoder', (
      tester,
    ) async {
      final preview = _Preview();
      await preview.pump(tester);
      final source = preview.source;
      await preview.pump(tester, activeIndex: 1);
      source.writes.single.complete('/hidden.mp3');
      await tester.pump();
      expect(source.players, isEmpty);
      expect(source.removed, ['/hidden.mp3']);
      await preview.pump(tester);
      expect(source.writes, hasLength(2));
      source.writes.last.complete('/returned.mp3');
      await tester.pump();
      preview.player.opened.complete();
      await tester.pump();
      await preview.close(tester);
      expect(source.removed, ['/hidden.mp3', '/returned.mp3']);
    });

    testWidgets(
      'a reply on the frame that hides a tab never starts a new file',
      (tester) async {
        final preview = _Preview();
        await preview.open(tester);
        final old = preview.player;
        preview.bytes = Uint8List(2);
        await preview.pump(tester, activeIndex: 1);
        expect(preview.source.writes, hasLength(1));
        expect(old.disposals, 1);
        old.stopped.complete();
        await tester.pump();
        expect(preview.source.removed, ['/fake.mp3']);
        await preview.pump(tester, activeIndex: 1, raw: true);
        await preview.pump(tester, raw: true);
        expect(preview.source.writes, hasLength(1));
        expect(preview.source.players, hasLength(1));
      },
    );

    testWidgets(
      'several replacements during window hide open only the latest on show',
      (tester) async {
        final lifecycle = tester.binding.handleAppLifecycleStateChanged;
        addTearDown(() => lifecycle(AppLifecycleState.resumed));
        final preview = _Preview();
        lifecycle(AppLifecycleState.inactive);
        lifecycle(AppLifecycleState.hidden);
        await preview.pump(tester);
        preview.bytes = Uint8List(2);
        await preview.pump(tester);
        expect(preview.source.writes, isEmpty);
        lifecycle(AppLifecycleState.inactive);
        lifecycle(AppLifecycleState.resumed);
        await preview.open(tester);
        expect(preview.source.lastBytes, same(preview.bytes));
        await preview.close(tester);
      },
    );

    testWidgets(
      'a split that collapses to phone width pauses only the hidden side',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        final preview = _Preview();
        await preview.open(tester, split: true);
        await preview.play(tester);
        final player = preview.player;
        await preview.pump(tester, activeIndex: 1, split: true);
        tester.view.physicalSize = const Size(400, 600);
        await tester.pump();
        expect(player.pauses, 1);
        expect(player.state.playing, isFalse);
        tester.view.resetPhysicalSize();
        await tester.pump();
        expect(find.byIcon(Icons.play_circle).hitTestable(), findsOneWidget);
        expect(player.plays, 1);
        expect(player.disposals, 0);
        await preview.close(tester);
      },
    );

    testWidgets(
      'a fullscreen video remains visible while the route below is muted',
      (tester) async {
        const channel = MethodChannel('com.alexmercerind/media_kit_video');
        final messenger = tester.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(channel, (_) async => null);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final preview = _Preview(video: true);
        await preview.open(tester);
        await preview.play(tester);
        final player = preview.player;
        final state = tester.state<VideoState>(find.byType(Video));
        await state.enterFullscreen();
        await tester.pump();
        await tester.pump();
        expect(find.byType(Video, skipOffstage: false), findsNWidgets(2));
        expect(player.pauses, 0);
        expect(player.state.playing, isTrue);
        await state.exitFullscreen();
        await tester.pump();
        await tester.pump();
        expect(find.byType(Video, skipOffstage: false), findsOneWidget);
        expect(player.pauses, 0);
        await preview.pump(tester, activeIndex: 1);
        expect(player.pauses, 1);
        await preview.close(tester);
      },
    );

    testWidgets(
      'repeated hides and late stream events share one pending pause',
      (tester) async {
        final preview = _Preview();
        await preview.open(tester);
        await preview.play(tester);
        final player = preview.player..pausing = Completer<void>();
        await preview.pump(tester, activeIndex: 1);
        await preview.pump(tester);
        await preview.pump(tester, activeIndex: 1);
        player
          ..publish(false)
          ..publish(true);
        await tester.pump();
        expect(player.pauses, 1);
        player.pausing!.complete();
        await tester.pump();
        expect(player.state.playing, isFalse);
        await preview.pump(tester);
        player.publish(true);
        await tester.pump();
        expect(player.pauses, 2);
        expect(player.state.playing, isFalse);
        await preview.close(tester);
      },
    );

    testWidgets(
      'a failed pause closes the affected player and offers its bytes',
      (tester) async {
        final preview = _Preview();
        await preview.open(tester);
        await preview.play(tester);
        final player = preview.player..pausing = Completer<void>();
        await preview.pump(tester, activeIndex: 1);
        player.pausing!.completeError(StateError('private-file.mp3'));
        await tester.pump();
        expect(player.disposals, 1);
        await preview.pump(tester);
        final binary = tester.widget<BinaryResponseView>(
          find.byType(BinaryResponseView),
        );
        expect(binary.bytes, same(preview.bytes));
        expect(find.textContaining('private-file.mp3'), findsNothing);
        expect(preview.source.removed, isEmpty);
        await preview.close(tester);
        expect(preview.source.removed, ['/fake.mp3']);
      },
    );

    testWidgets('a deliberate restart waits for the last pause to finish', (
      tester,
    ) async {
      final preview = _Preview();
      await preview.open(tester);
      await preview.play(tester);
      final player = preview.player..pausing = Completer<void>();
      await preview.pump(tester, activeIndex: 1);
      // The player can report the new pause state before its native call
      // resolves. The user sees a Play button on return.
      player.publish(false);
      await preview.pump(tester);
      expect(find.byIcon(Icons.play_circle).hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('audio_play_pause')));
      await tester.pump();
      expect(player.pauses, 1);
      player.pausing!.complete();
      await tester.pump();
      expect(player.state.playing, isTrue);
      expect(player.plays, 2);
      await preview.close(tester);
    });

    testWidgets('a delayed pause failure cannot close a replacement player', (
      tester,
    ) async {
      final preview = _Preview();
      await preview.open(tester);
      await preview.play(tester);
      final old = preview.player..pausing = Completer<void>();
      await preview.pump(tester, activeIndex: 1);
      preview.bytes = Uint8List(2);
      await preview.pump(tester);
      preview.source.writes.last.complete('/next.mp3');
      await tester.pump();
      final current = preview.source.players.last;
      current.opened.complete();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('audio_play_pause')));
      await tester.pump();
      old.pausing!.completeError(StateError('old pause'));
      await tester.pump();
      expect(old.disposals, 1);
      old.stopped.complete();
      await tester.pump();
      expect(preview.source.removed, ['/fake.mp3']);
      expect(current.disposals, 0);
      expect(current.pauses, 0);
      expect(current.state.playing, isTrue);
      expect(find.byType(BinaryResponseView), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      current.stopped.complete();
      await tester.pump();
      expect(preview.source.removed, ['/fake.mp3', '/next.mp3']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a second visit cannot release an earlier queued Play', (
      tester,
    ) async {
      final preview = _Preview();
      await preview.open(tester);
      await preview.play(tester);
      final player = preview.player..pausing = Completer<void>();
      await preview.pump(tester, activeIndex: 1);
      player.publish(false);
      for (var visit = 0; visit < 2; visit++) {
        if (visit == 1) await preview.pump(tester, activeIndex: 1);
        await preview.pump(tester);
        expect(find.byIcon(Icons.play_circle).hitTestable(), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('audio_play_pause')));
        await tester.pump();
      }
      expect(player.plays, 1);
      player.pausing!.complete();
      await tester.pump();
      expect(player.plays, 2);
      expect(player.pauses, 1);
      expect(player.state.playing, isTrue);
      await preview.close(tester);
    });

    for (final fails in [false, true]) {
      testWidgets(
        'RAW contains a late play before safe disposal (fails=$fails)',
        (tester) async {
          final preview = _Preview();
          await preview.open(tester);
          final player = preview.player..starting = Completer<void>();
          await preview.play(tester);
          await preview.pump(tester, raw: true);
          expect(player.disposals, 0);
          if (fails) {
            player.starting!.completeError(StateError('abandoned play'));
          } else {
            player.starting!.complete();
          }
          await tester.pump();
          expect(player.disposals, 1);
          expect(player.pauses, fails ? 0 : 1);
          expect(player.state.playing, isFalse);
          await preview.close(tester);
        },
      );
    }

    for (final target in ['headers', 'console', 'scripts', 'params']) {
      testWidgets(
        'selecting $target pauses during the first transition frame',
        (tester) async {
          final outer = TabController(
            length: 6,
            initialIndex: 5,
            vsync: tester,
          );
          final inner = TabController(length: 5, vsync: tester);
          addTearDown(outer.dispose);
          addTearDown(inner.dispose);
          final preview = _Preview();
          await preview.open(
            tester,
            wrap: (media) => TabBarView(
              controller: outer,
              children: [
                for (var i = 0; i < 5; i++) Text('request $i'),
                MediaPreviewTab(
                  controller: outer,
                  index: 5,
                  child: TabBarView(
                    controller: inner,
                    children: [
                      MediaPreviewTab(
                        controller: inner,
                        index: 0,
                        child: media,
                      ),
                      for (var i = 1; i < 5; i++) Text('response $i'),
                    ],
                  ),
                ),
              ],
            ),
          );
          await preview.play(tester);
          outer.animateTo(5);
          inner.animateTo(0);
          await tester.pump();
          expect(preview.player.pauses, 0);
          switch (target) {
            case 'headers':
              inner.animateTo(1);
            case 'console':
              inner.animateTo(4);
            case 'scripts':
              outer.animateTo(4);
            case 'params':
              outer.animateTo(0);
          }
          await tester.pump();
          expect(preview.player.pauses, 1);
          expect(preview.player.state.playing, isFalse);
          await tester.pumpAndSettle();
          expect(preview.player.pauses, 1);
          await preview.close(tester);
        },
      );
    }

    for (final video in [false, true]) {
      testWidgets(
        'hiding pauses but focusing either split does not (video=$video)',
        (tester) async {
          final preview = _Preview(video: video);
          await preview.open(tester, split: true);
          await preview.play(tester);
          final player = preview.player;
          await preview.pump(tester, activeIndex: 1, split: true);
          expect(player.state.playing, isTrue);
          expect(player.pauses, 0);
          await preview.pump(tester, activeIndex: 1);
          expect(player.pauses, 1);
          expect(player.state.playing, isFalse);
          expect(player.disposals, 0);
          await preview.pump(tester, activeIndex: 1);
          await preview.pump(tester);
          expect(player.pauses, 1);
          expect(player.plays, 1);
          expect(player.state.playing, isFalse);
          expect(player.state.position, const Duration(seconds: 3));
          if (!video) {
            expect(
              find.byIcon(Icons.play_circle).hitTestable(),
              findsOneWidget,
            );
            expect(tester.widget<Slider>(find.byType(Slider)).value, 3000);
          }
          await preview.play(tester);
          expect(player.state.playing, isTrue);
          expect(preview.source.writes, hasLength(1));
          await preview.close(tester);
        },
      );

      for (final returnEarly in [false, true]) {
        testWidgets(
          'late play stays paused (video=$video, back=$returnEarly)',
          (tester) async {
            final preview = _Preview(video: video);
            await preview.open(tester);
            final player = preview.player..starting = Completer<void>();
            await preview.play(tester);
            expect(player.state.playing, isFalse);
            await preview.pump(tester, activeIndex: 1);
            if (returnEarly) await preview.pump(tester);
            player.starting!.complete();
            await tester.pump();
            expect(player.state.playing, isFalse);
            expect(player.pauses, 1);
            await preview.pump(tester);
            expect(player.plays, 1);
            expect(player.state.playing, isFalse);
            await preview.play(tester);
            expect(player.state.playing, isTrue);
            await preview.close(tester);
          },
        );
      }

      testWidgets(
        'losing focus is allowed, hiding the window pauses once (video=$video)',
        (tester) async {
          final preview = _Preview(video: video);
          await preview.open(tester);
          await preview.play(tester);
          final player = preview.player;
          final lifecycle = tester.binding.handleAppLifecycleStateChanged;
          addTearDown(() => lifecycle(AppLifecycleState.resumed));
          lifecycle(AppLifecycleState.inactive);
          await tester.pump();
          expect(player.pauses, 0);
          lifecycle(AppLifecycleState.hidden);
          await tester.pump();
          expect(player.pauses, 1);
          lifecycle(AppLifecycleState.paused);
          await tester.pump();
          expect(player.pauses, 1);
          expect(player.state.playing, isFalse);
          lifecycle(AppLifecycleState.hidden);
          lifecycle(AppLifecycleState.inactive);
          lifecycle(AppLifecycleState.resumed);
          await tester.pump();
          expect(player.plays, 1);
          expect(player.pauses, 1);
          expect(player.state.playing, isFalse);
          await preview.close(tester);
        },
      );

      testWidgets(
        'switching to RAW pauses before a slow disposal (video=$video)',
        (tester) async {
          final preview = _Preview(video: video);
          await preview.open(tester);
          await preview.play(tester);
          await preview.pump(tester, raw: true);
          expect(find.byType(BinaryResponseView), findsOneWidget);
          expect(preview.player.pauses, 1);
          expect(preview.player.state.playing, isFalse);
          expect(preview.player.disposals, 1);
          expect(preview.source.removed, isEmpty);
          await preview.close(tester);
          expect(preview.source.removed, hasLength(1));
        },
      );
    }
  });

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
