// Exercise real Flutter image decoding with local, generated PNG bytes.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/image_response_view.dart';

Future<Uint8List> _png() async {
  final image = await createTestImage(width: 32, height: 24, cache: false);
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}

Widget _host(Map<String, Uint8List> previews, {String? hidden}) => MaterialApp(
  theme: resolveThemeData('classic', Brightness.light, isCompact: false),
  home: Scaffold(
    body: Row(
      children: [
        for (final entry in previews.entries)
          Expanded(
            key: ValueKey(entry.key),
            child: Offstage(
              offstage: entry.key == hidden,
              child: TickerMode(
                enabled: entry.key != hidden,
                child: ImageResponseView(bytes: entry.value),
              ),
            ),
          ),
      ],
    ),
  ),
);

MemoryImage _provider(WidgetTester tester) =>
    tester.widget<Image>(find.byType(Image).first).image as MemoryImage;

ImageCacheStatus _status(MemoryImage key) => imageCache.statusForKey(key);

// Codec futures cross the fake clock boundary. Wait for the actual frame
// (or the error label), then check subsequent transitions in a single pump.
Future<void> _decode(WidgetTester tester, {bool error = false}) async {
  bool ready() => error
      ? find.text('Cannot decode image').evaluate().isNotEmpty
      : tester
            .widgetList<RawImage>(find.byType(RawImage))
            .any((w) => w.image != null);
  for (var i = 0; i < 500 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  expect(ready(), isTrue);
}

void main() {
  late Uint8List png;
  setUpAll(() async {
    png = await _png();
  });

  testWidgets('repeated images leave no cache references to old buffers', (
    tester,
  ) async {
    final keys = <MemoryImage>[];
    for (var pass = 0; pass < 8; pass++) {
      // A small view may pin a much larger response buffer. Count retained
      // backing bytes via the cache keys, separately from decoded pixels.
      final data = Uint8List(1024 * 1024)..setAll(0, png);
      final bytes = Uint8List.sublistView(data, 0, png.length);
      await tester.pumpWidget(_host({'A': bytes}));
      final key = _provider(tester);
      await _decode(tester);
      expect(_status(key).keepAlive, isTrue);
      keys.add(key);
      await tester.pumpWidget(_host({}));
    }
    final retained = keys.where((key) => !_status(key).untracked);
    expect(
      retained.fold<int>(0, (sum, key) => sum + key.bytes.buffer.lengthInBytes),
      0,
    );
  });

  testWidgets('a replacement and closing the preview retire the old bytes', (
    tester,
  ) async {
    await tester.pumpWidget(_host({'A': png}));
    final first = _provider(tester);
    await _decode(tester);
    expect(_status(first).live, isTrue);
    final replacement = Uint8List.fromList(png);
    await tester.pumpWidget(_host({'A': replacement}));
    final second = _provider(tester);
    expect(second.bytes, same(replacement));
    expect(_status(first).untracked, isTrue);
    await _decode(tester);
    await tester.pumpWidget(_host({}));
    expect(_status(second).untracked, isTrue);
  });

  testWidgets(
    'shared and paused previews survive ordinary rebuilds and owner changes',
    (tester) async {
      await tester.pumpWidget(_host({'A': png, 'B': png}));
      final key = _provider(tester);
      await _decode(tester);
      final images = tester
          .widgetList<RawImage>(find.byType(RawImage))
          .map((w) => w.image!)
          .toList();
      expect(images.last.isCloneOf(images.first), isTrue);
      await tester.pumpWidget(_host({'B': png}));
      final current = tester.widget<RawImage>(find.byType(RawImage)).image;
      expect(current, same(images.last));
      expect(_status(key).live, isTrue);
      await tester.pumpWidget(_host({'B': png}, hidden: 'B'));
      expect(_status(key).keepAlive, isTrue);
      await tester.pumpWidget(_host({'B': png}));
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      await tester.pumpWidget(_host({}));
      expect(_status(key).untracked, isTrue);
    },
  );

  testWidgets(
    'releasing the preview leaves unrelated image cache entries intact',
    (tester) async {
      final ordinary = MemoryImage(png);
      addTearDown(() => imageCache.evict(ordinary));
      await precacheTestImage(ordinary);
      expect(_status(ordinary).keepAlive, isTrue);
      await tester.pumpWidget(_host({'A': png}));
      final response = _provider(tester);
      await _decode(tester);
      await tester.pumpWidget(_host({}));
      expect(_status(ordinary).keepAlive, isTrue);
      expect(_status(response).untracked, isTrue);
    },
  );

  testWidgets('pending decodes cannot outlive or evict a reopened preview', (
    tester,
  ) async {
    await tester.pumpWidget(_host({'A': png}));
    final key = _provider(tester);
    expect(_status(key).pending, isTrue);
    await tester.pumpWidget(_host({}));
    expect(_status(key).untracked, isTrue);
    await tester.pumpWidget(_host({'A': png}));
    await _decode(tester);
    expect(_status(_provider(tester)).live, isTrue);
    await tester.pumpWidget(_host({}));
    await tester.pump();
    expect(_status(key).untracked, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a decode error does not follow a replacement or pin its bytes', (
    tester,
  ) async {
    final bad = Uint8List.fromList([1, 2, 3]);
    await tester.pumpWidget(_host({'A': bad}));
    final failed = _provider(tester);
    await _decode(tester, error: true);
    expect(find.text('Cannot decode image').hitTestable(), findsOneWidget);
    await tester.pumpWidget(_host({'A': png}));
    expect(find.text('Cannot decode image'), findsNothing);
    expect(_status(failed).untracked, isTrue);
    await _decode(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a view reopened during the same frame shares a pending decode', (
    tester,
  ) async {
    await tester.pumpWidget(_host({'left': png}));
    final key = _provider(tester);
    expect(_status(key).pending, isTrue);
    final stream = key.resolve(ImageConfiguration.empty).completer;
    expect(stream, isNotNull);
    await tester.pumpWidget(_host({'right': png}));
    expect(
      _provider(tester).resolve(ImageConfiguration.empty).completer,
      same(stream),
    );
    await _decode(tester);
    expect(_status(key).live, isTrue);
    await tester.pumpWidget(_host({}));
    expect(_status(key).untracked, isTrue);
  });

  testWidgets(
    'a paused second view keeps its frame until its own replacement',
    (tester) async {
      await tester.pumpWidget(_host({'A': png, 'B': png}));
      final key = _provider(tester);
      await _decode(tester);
      await tester.pumpWidget(_host({'A': png, 'B': png}, hidden: 'B'));
      await tester.pumpWidget(_host({'B': png}, hidden: 'B'));
      expect(_status(key).keepAlive, isTrue);
      final next = Uint8List.fromList(png);
      await tester.pumpWidget(_host({'B': next}, hidden: 'B'));
      expect(_status(key).untracked, isTrue);
      await tester.pumpWidget(_host({'B': next}));
      expect(_provider(tester).bytes, same(next));
      await _decode(tester);
      expect(find.byType(InteractiveViewer).hitTestable(), findsOneWidget);
    },
  );

  testWidgets('a late failure cannot cover a new image or remain cached', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host({
        'A': Uint8List.fromList([0, 1, 2, 3]),
      }),
    );
    final bad = _provider(tester);
    expect(_status(bad).pending, isTrue);
    await tester.pumpWidget(_host({'A': png}));
    await _decode(tester);
    expect(_status(bad).untracked, isTrue);
    expect(find.text('Cannot decode image'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
