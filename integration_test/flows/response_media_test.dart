import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/ui/material.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:patrol_finders/patrol_finders.dart';
import 'package:pdfx/pdfx.dart';

import '../fixtures/native_media.dart';
import '../support/actions.dart';
import '../support/app_harness.dart';
import '../support/mock_server.dart';

/// Rich response visualizers (DL1): a response whose content-type is CSV /
/// HTML / an image routes to its dedicated PREVIEW viewer instead of the text
/// body. Body bytes are captured **live** (not persisted), so a real send is
/// required. Exercises the content-type → viewer routing + the PREVIEW/RAW
/// toggle end to end.
///
/// On macOS also verify native textures and the playback clock. A plugin
/// stub or a fallback to the binary viewer must not pass these checks.

// A 1x1 transparent PNG — small + valid, so Image.memory decodes and renders.
final Uint8List _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR42mNk'
  '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// A [MockResponder] that returns [body] with an explicit [contentType], so the
/// app classifies the response as media and captures its bytes.
MockResponder _bytesResponder(String contentType, List<int> body) {
  return (HttpRequest request) {
    request.response
      ..statusCode = HttpStatus.ok
      ..headers.set(HttpHeaders.contentTypeHeader, contentType)
      ..add(body);
  };
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  patrolWidgetTest('a CSV response renders the table viewer + RAW toggle', (
    $,
  ) async {
    final server = await MockServer.start(
      responder: _bytesResponder(
        'text/csv',
        utf8.encode('name,age\nAda,36\nBob,40'),
      ),
    );
    addTearDown(server.close);

    await bootGetman($);
    await sendTo($, server.url('/data.csv'));

    // The CSV table viewer mounts instead of the text body.
    await $(const ValueKey('media_preview_csv')).waitUntilVisible();

    // The PREVIEW/RAW toggle switches to the binary card without crashing.
    await $(const ValueKey('media_toggle_RAW'))
        .tap(settlePolicy: SettlePolicy.noSettle);
    await pumpFrames($);
    await $(const ValueKey('media_toggle_PREVIEW'))
        .tap(settlePolicy: SettlePolicy.noSettle);
    await pumpFrames($);
    await $(const ValueKey('media_preview_csv')).waitUntilVisible();
  });

  patrolWidgetTest('an HTML response renders the HTML viewer', ($) async {
    final server = await MockServer.start(
      responder: _bytesResponder(
        'text/html',
        utf8.encode('<html><body><h1>Hello</h1></body></html>'),
      ),
    );
    addTearDown(server.close);

    await bootGetman($);
    await sendTo($, server.url('/page.html'));
    await $(const ValueKey('media_preview_html')).waitUntilVisible();
  });

  patrolWidgetTest('an image response renders the image viewer', ($) async {
    final server = await MockServer.start(
      responder: _bytesResponder('image/png', _pngBytes),
    );
    addTearDown(server.close);

    await bootGetman($);
    await sendTo($, server.url('/pixel.png'));
    await $(const ValueKey('media_preview_image')).waitUntilVisible();
  });

  if (!Platform.isMacOS) return;

  patrolWidgetTest('PDF preview renders a native page texture', ($) async {
    await _preview(
      $,
      'application/pdf',
      'page.pdf',
      base64Decode(blueSquarePdf),
    );
    final page = find.descendant(
      of: find.byType(PdfViewPinch),
      matching: find.byType(Texture),
    );
    await $(page).waitUntilExists();
    expect($.tester.widget<Texture>(page.first).textureId, isNonNegative);
  });

  patrolWidgetTest('silent WAV advances the playback slider', ($) async {
    await _preview($, 'audio/wav', 'silent.wav', silentWav());
    final play = find.byKey(const ValueKey('audio_play_pause'));
    await $(play).waitUntilVisible();
    await $(play).tap(settlePolicy: SettlePolicy.noSettle);
    final progress = find.byWidgetPredicate(
      (widget) =>
          widget is Slider &&
          widget.max == 2000 &&
          widget.value > 0 &&
          widget.value < widget.max,
    );
    await $(progress).waitUntilExists();
    await $(play).tap(settlePolicy: SettlePolicy.noSettle);
  });

  patrolWidgetTest('MP4 playback delivers a frame to Flutter', ($) async {
    final bytes = base64Decode(silentMp4);
    final profile = await _preview($, 'video/mp4', 'silent.mp4', bytes);
    final video = find.byType(Video);
    await $(video).waitUntilVisible();
    final controller = $.tester.widget<Video>(video).controller;
    await $.tester.pump();
    await controller.player.play();
    await controller.waitUntilFirstFrameRendered.timeout(
      const Duration(seconds: 10),
    );
    await $.tester.pump();
    expect(controller.id.value, isNotNull);
    expect(controller.rect.value?.size, const Size(64, 48));
    await controller.player.pause();
    final previews = Directory('${profile.path}/getman_media')
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => file.path.endsWith('.mp4'));
    expect(previews.single.readAsBytesSync(), bytes);

    // Leave the video mounted while AppKit changes the render target size.
    // Cross the narrow breakpoint and then return to exactly the prior size.
    final binding = IntegrationTestWidgetsFlutterBinding.instance;
    final policy = binding.framePolicy;
    for (final size in const [
      Size(860, 900),
      Size(660, 900),
      Size(460, 860),
      Size(660, 900),
      kE2eWindowSize,
    ]) {
      await resizeWindow($, size);
      expect(binding.framePolicy, policy);
    }
    await $(video).waitUntilVisible();
    await $(const ValueKey('media_toggle_RAW'))
        .tap(settlePolicy: SettlePolicy.noSettle);
    final cache = Directory('${profile.path}/getman_media');
    for (var i = 0; i < 120 && cache.listSync().isNotEmpty; i++) {
      await $.tester.pump(const Duration(milliseconds: 16));
    }
    expect(video, findsNothing);
    expect(cache.listSync(), isEmpty);
  });
}

Future<Directory> _preview(
  PatrolTester $,
  String type,
  String name,
  Uint8List bytes,
) async {
  final server = await MockServer.start(
    responder: _bytesResponder(type, bytes),
  );
  addTearDown(server.close);
  final profile = await bootGetman($);
  await sendTo($, server.url('/$name'));
  return profile;
}
