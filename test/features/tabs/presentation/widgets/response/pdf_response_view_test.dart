import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/binary_response_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/pdf_response_view.dart';
import 'package:pdfx/pdfx.dart';

class _Source extends PdfPreviewSource {
  final opens = <Completer<PdfDocument>>[];
  final requests = <Uint8List>[];
  final supports = <Completer<bool>>[];

  @override
  Future<bool> isSupported() =>
      supports.isEmpty ? Future.syncValue(true) : supports.removeAt(0).future;

  @override
  Future<PdfDocument> open(Uint8List bytes) {
    requests.add(bytes);
    final next = Completer<PdfDocument>();
    opens.add(next);
    return next.future;
  }
}

class _Document extends Fake implements PdfDocument {
  new(this.id, {this.failClose = false, this.pagesCount = 1});

  @override
  final String id;
  final bool failClose;
  final firstPage = Completer<PdfPage>();
  int closes = 0;
  int pageRequests = 0;
  bool? autoCloseRequested;
  final releases = <String>[];

  @override
  String get sourceName => 'fake';

  @override
  final int pagesCount;

  @override
  bool get isClosed => closes != 0;

  @override
  Future<void> close() async {
    closes++;
    releases.add('document');
    if (failClose) throw StateError('Cannot release document');
  }

  @override
  Future<PdfPage> getPage(int pageNumber, {bool autoCloseAndroid = false}) {
    pageRequests++;
    autoCloseRequested = autoCloseAndroid;
    return firstPage.future;
  }
}

class _Page extends Fake implements PdfPage {
  new(this.document, {this.autoCloseAndroid = false});

  @override
  final _Document document;

  @override
  String get id => 'page-1';

  @override
  int get pageNumber => 1;

  @override
  final bool autoCloseAndroid;

  @override
  bool get isClosed => autoCloseAndroid || closes != 0;

  @override
  double get width => 600;

  @override
  double get height => 800;

  int closes = 0;
  final texture = Completer<PdfPageTexture>();
  int textureRequests = 0;

  @override
  Future<PdfPageTexture> createTexture() {
    textureRequests++;
    return texture.future;
  }

  @override
  Future<void> close() async {
    closes++;
    document.releases.add('page');
  }
}

class _Texture extends Fake implements PdfPageTexture {
  new({this.onDispose});

  final Future<void> Function()? onDispose;
  final update = Completer<bool>();
  bool updated = false;
  int disposals = 0;

  @override
  int get id => 7;

  @override
  String get pageId => 'page-1';

  @override
  int get pageNumber => 1;

  @override
  int get textureWidth => 4096;

  @override
  int get textureHeight => 4096;

  @override
  bool get hasUpdatedTexture => update.isCompleted;

  @override
  Future<void> dispose() async {
    disposals++;
    await onDispose?.call();
  }

  @override
  Future<bool> updateRect({
    required String documentId,
    int destinationX = 0,
    int destinationY = 0,
    int? width,
    int? height,
    int sourceX = 0,
    int sourceY = 0,
    int? textureWidth,
    int? textureHeight,
    double? fullWidth,
    double? fullHeight,
    String? backgroundColor,
    bool allowAntiAliasing = true,
  }) {
    updated = true;
    return update.future;
  }
}

Future<void> _showFirstPage(
  WidgetTester tester,
  _Source source,
  Uint8List bytes,
  _Page page,
) async {
  await _pump(tester, bytes, source: source);
  source.opens.last.complete(page.document);
  await tester.pump();
  page.document.firstPage.complete(page);
  await tester.pump();
  // pdfx schedules the visible pages after its first layout.
  await tester.pump(Duration.zero);
  await tester.pump(Duration.zero);
  expect(page.textureRequests, 1);
}

Future<void> _pump(
  WidgetTester tester,
  Uint8List bytes, {
  PdfPreviewSource source = const PdfPreviewSource(),
  bool raw = false,
}) {
  return tester.pumpWidget(
    MaterialApp(
      theme: resolveTheme('classic')(Brightness.light, isCompact: false),
      home: Scaffold(
        body: raw
            ? BinaryResponseView(
                bytes: bytes,
                contentType: 'application/pdf',
                url: null,
                placeholderBody: '',
              )
            : PdfResponseView(bytes: bytes, source: source),
      ),
    ),
  );
}

void main() {
  final pdf = Uint8List.fromList('%PDF-1.4\n%%EOF'.codeUnits);
  final other = Uint8List.fromList('%PDF-1.7\n%%EOF'.codeUnits);

  testWidgets('RAW can replace a page immediately after its first layout', (
    tester,
  ) async {
    final source = _Source();
    final document = _Document('A');
    final page = _Page(document);
    await _pump(tester, pdf, source: source);
    source.opens.single.complete(document);
    await tester.pump();
    document.firstPage.complete(page);
    await tester.pump();
    await _pump(tester, pdf, source: source, raw: true);
    await tester.pump(Duration.zero);
    expect(document.releases, ['page', 'document']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('first page from a previous A cannot replace the next A', (
    tester,
  ) async {
    final source = _Source();
    final previous = _Document('old-A');
    await _pump(tester, pdf, source: source);
    source.opens.single.complete(previous);
    await tester.pump();
    await _pump(tester, other, source: source);
    final active = _Document('new-A');
    final page = _Page(active);
    final released = Completer<void>();
    final texture = _Texture(onDispose: () => released.future)
      ..update.complete(true);
    page.texture.complete(texture);
    await _showFirstPage(tester, source, pdf, page);
    final oldPage = _Page(previous);
    previous.firstPage.complete(oldPage);
    source.opens[1].completeError(StateError('Old open failed'));
    await tester.pump();
    expect(oldPage.textureRequests, 0);
    expect(previous.releases, ['page', 'document']);
    expect(active.releases, isEmpty);
    final view = tester.widget<PdfViewPinch>(find.byType(PdfViewPinch));
    expect((await view.controller.document).id, active.id);
    expect(texture.updated, isTrue);
    await _pump(tester, pdf, source: source, raw: true);
    expect(texture.disposals, 1);
    expect(active.releases, isEmpty);
    await _pump(tester, pdf, source: source);
    expect(source.opens, hasLength(4));
    released.complete();
    await tester.pump();
    expect(active.releases, ['page', 'document']);
    expect(find.text('Cannot render PDF'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty document returns the fallback and releases immediately', (
    tester,
  ) async {
    final source = _Source();
    final document = _Document('empty', pagesCount: 0);
    await _pump(tester, pdf, source: source);
    source.opens.single.complete(document);
    await tester.pump();
    expect(document.pageRequests, 0);
    expect(document.closes, 1);
    expect(find.text('Cannot render PDF'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'only native Windows skips opening a PDF with the unsupported viewer',
    (tester) async {
      final source = _Source();
      await _pump(tester, pdf, source: source);
      if (kIsWeb) {
        expect(source.requests, [pdf]);
        source.opens.single.completeError(StateError('Fake reader error'));
      } else {
        expect(source.requests, isEmpty);
      }
      await tester.pump();
      expect(find.text('Cannot render PDF'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('viewer errors release the PDF without exposing plugin details', (
    tester,
  ) async {
    final source = _Source();
    final document = _Document('A');
    final page = _Page(document);
    page.texture.complete(_Texture()..update.complete(true));
    await _showFirstPage(tester, source, pdf, page);
    final view = tester.widget<PdfViewPinch>(find.byType(PdfViewPinch));
    view.onDocumentError!(StateError('private-file.pdf'));
    await tester.pump();
    expect(document.releases, ['page', 'document']);
    expect(find.text('Cannot render PDF'), findsOneWidget);
    expect(find.textContaining('private-file.pdf'), findsNothing);
    await _pump(tester, other, source: source);
    view.onDocumentError!(StateError('stale'));
    await tester.pump();
    expect(find.text('Cannot render PDF'), findsNothing);
    expect(document.closes, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a replacement closes an accepted PDF once, even on close error',
    (tester) async {
      final source = _Source();
      final document = _Document('A', failClose: true);
      final page = _Page(document);
      final texture = _Texture(
        onDispose: () async {
          document.releases.add('texture');
          throw StateError('Cannot unregister texture');
        },
      )..update.complete(true);
      page.texture.complete(texture);
      await _showFirstPage(tester, source, pdf, page);
      expect(find.byType(PdfViewPinch), findsOneWidget);
      expect(document.autoCloseRequested, isFalse);
      expect(document.pageRequests, 1);
      expect(texture.updated, isTrue);
      await _pump(tester, pdf, source: source);
      expect(source.requests, [pdf]);
      expect(document.closes, 0);
      await _pump(tester, other, source: source);
      expect(texture.disposals, 1);
      expect(page.closes, 1);
      expect(document.closes, 1);
      expect(document.releases, ['texture', 'page', 'document']);
      expect(find.text('Cannot render PDF'), findsNothing);
      expect(source.requests, [pdf, other]);
      await _pump(tester, other, source: source, raw: true);
      expect(document.closes, 1);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final updating in [false, true]) {
    testWidgets('RAW waits for the current texture (updating: $updating)', (
      tester,
    ) async {
      final source = _Source();
      final document = _Document('A');
      final page = _Page(document, autoCloseAndroid: true);
      final texture = _Texture();
      if (updating) page.texture.complete(texture);
      await _showFirstPage(tester, source, pdf, page);
      expect(document.autoCloseRequested, !kIsWeb);
      expect(texture.updated, updating);
      await _pump(tester, pdf, source: source, raw: true);
      expect(texture.disposals, 0);
      expect(document.closes, 0);
      if (updating) {
        texture.update.complete(false);
      } else {
        page.texture.complete(texture);
      }
      await tester.pump();
      expect(texture.updated, updating);
      expect(texture.disposals, 1);
      expect(page.closes, 0, reason: 'Android already closed this page');
      expect(document.closes, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'a failed texture never leaves a blank preview or native handles',
    (tester) async {
      final source = _Source();
      final document = _Document('A');
      final page = _Page(document);
      final texture = _Texture();
      page.texture.complete(texture);
      await _showFirstPage(tester, source, pdf, page);
      texture.update.complete(false);
      await tester.pump();
      await tester.pump();
      expect(find.text('Cannot render PDF'), findsOneWidget);
      expect(texture.disposals, 1);
      expect(page.closes, 1);
      expect(document.closes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a failed first page closes the document and stops loading', (
    tester,
  ) async {
    final source = _Source();
    final document = _Document('A');
    await _pump(tester, pdf, source: source);
    source.opens.single.complete(document);
    await tester.pump();
    expect(document.pageRequests, 1);
    document.firstPage.completeError(StateError('Bad page'));
    await tester.pump();
    await tester.pump();
    expect(document.closes, 1);
    expect(find.text('Cannot render PDF'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await _pump(tester, pdf, source: source, raw: true);
    expect(document.closes, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'RAW waits for a pending page then closes the page and document',
    (tester) async {
      final source = _Source();
      final document = _Document('A');
      await _pump(tester, pdf, source: source);
      source.opens.single.complete(document);
      await tester.pump();
      expect(document.pageRequests, 1);
      await _pump(tester, pdf, source: source, raw: true);
      expect(find.byType(BinaryResponseView), findsOneWidget);
      expect(document.closes, 0);
      final page = _Page(document);
      document.firstPage.complete(page);
      await tester.pump();
      expect(page.closes, 1);
      expect(document.closes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final fails in [false, true]) {
    testWidgets('A → B → A ignores late open (fails: $fails)', (tester) async {
      final source = _Source();
      await _pump(tester, pdf, source: source);
      await _pump(tester, other, source: source);
      await _pump(tester, pdf, source: source);
      expect(source.requests, [pdf, other, pdf]);
      final active = _Document('active');
      source.opens.last.complete(active);
      await tester.pump();
      expect(active.pageRequests, 1);
      final previous = _Document('previous');
      if (fails) {
        source.opens.first.completeError(StateError('Old open failed'));
      } else {
        source.opens.first.complete(previous);
      }
      final middle = _Document('middle', failClose: true);
      source.opens[1].complete(middle);
      await tester.pump();
      expect(middle.closes, 1);
      expect(previous.closes, fails ? 0 : 1);
      expect(previous.pageRequests, 0);
      expect(find.text('Cannot render PDF'), findsNothing);
      expect(active.closes, 0);
      await _pump(tester, pdf, source: source, raw: true);
      active.firstPage.completeError(StateError('Page failed after dismissal'));
      await tester.pump();
      expect(active.closes, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an obsolete support check never opens or blocks the next PDF', (
    tester,
  ) async {
    final source = _Source();
    final first = Completer<bool>();
    final second = Completer<bool>();
    source.supports.addAll([first, second]);
    await _pump(tester, pdf, source: source);
    await _pump(tester, other, source: source);
    await _pump(tester, pdf, source: source);
    second.complete(false);
    first.complete(true);
    await tester.pump();
    expect(source.requests, [pdf]);
    expect(find.text('Cannot render PDF'), findsNothing);
    await _pump(tester, pdf, source: source, raw: true);
    final late = _Document('late');
    source.opens.single.complete(late);
    await tester.pump();
    expect(late.closes, 1);
    expect(late.pageRequests, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'shows fallback without unhandled exceptions on a missing reader',
    (tester) async {
      // The VM can exercise a real pluginless load. Browser widget tests
      // have no registered pdf.js reader or platform-channel reply.
      if (kIsWeb) {
        final source = _Source();
        await _pump(tester, pdf, source: source);
        source.opens.single.completeError(StateError('Missing PDF reader'));
      } else {
        await _pump(tester, pdf);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.byType(PdfResponseView), findsOneWidget);
      expect(find.text('Cannot render PDF'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'renders the "Cannot render PDF" fallback, never an infinite spinner',
    (tester) async {
      final source = _Source();
      await _pump(tester, pdf, source: source);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      source.opens.single.completeError(StateError('Malformed PDF'));
      await tester.pump();
      expect(find.text('Cannot render PDF'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a new bytes instance reloads the document', (tester) async {
    final source = _Source();
    await _pump(tester, pdf, source: source);
    source.opens.single.completeError(StateError('Malformed PDF'));
    await tester.pump();
    expect(find.text('Cannot render PDF'), findsOneWidget);

    // Re-send: fresh bytes instance — didUpdateWidget must clear the error
    // and restart the load (spinner frame) before failing again.
    await _pump(tester, other, source: source);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Cannot render PDF'), findsNothing);

    expect(source.requests, [pdf, other]);
    source.opens.last.completeError(StateError('Second malformed PDF'));
    await tester.pump();
    expect(find.text('Cannot render PDF'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
