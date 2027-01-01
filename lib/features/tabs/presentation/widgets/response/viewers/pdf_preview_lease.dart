// Owns the pdfx handles used by one PdfViewPinch. Its controller disposes
// neither documents nor pages, and assumes it is still attached after
// getPage / createTexture. Keep those callbacks scoped to this one view.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:getman/core/ui/material.dart';
import 'package:pdfx/pdfx.dart';

/// Owns the document as well as the pinch controller for a single preview.
class PdfPreviewController extends PdfControllerPinch {
  new(PdfDocument document, VoidCallback onFailure)
    : this._(_PreviewDocument(document, onFailure));

  new _(this._lease) : super(document: Future.syncValue(_lease));

  final _PreviewDocument _lease;

  void onDocumentError(Object _) => _lease._onFailure?.call();

  // pdfx schedules addListener and notifyListeners after its first layout,
  // checking mounted only afterwards. RAW can already have removed it.
  @override
  void addListener(VoidCallback listener) {
    if (!_lease.isClosed) super.addListener(listener);
  }

  @override
  void notifyListeners() {
    if (!_lease.isClosed) super.notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_lease.close());
    super.dispose();
  }
}

// Only the pinch controller receives this document. close waits for native
// operations independently of the viewer callbacks.
class _PreviewDocument extends PdfDocument {
  new(this._document, this._onFailure)
    : super(
        id: _document.id,
        sourceName: _document.sourceName,
        pagesCount: _document.pagesCount,
      );

  final PdfDocument _document;
  VoidCallback? _onFailure;
  final _pages = <int, _PreviewPage>{};
  final _textures = <_PreviewTexture>{};
  int _pending = 0;
  final _idle = Completer<void>();
  Future<void>? _closing;

  // pdfx 2.11.1's continuations dereference a detached state on success
  // AND error. Cancel delivery to that listener when the view goes away.
  // The completer is deliberately local, so no cancelled listener is kept
  // alive. Release waits for the native work, never for that listener.
  Future<T> _deliver<T>(Future<T> Function() operation) {
    final result = Completer<T>.sync();
    if (!isClosed) {
      _pending++;
      unawaited(_run(operation, result));
    }
    return result.future;
  }

  Future<void> _run<T>(
    Future<T> Function() operation,
    Completer<T> result,
  ) async {
    try {
      final value = await operation();
      if (!isClosed) result.complete(value);
    } on Object {
      _onFailure?.call();
    } finally {
      _pending--;
      if (isClosed && _pending == 0) _idle.complete();
    }
  }

  @override
  Future<PdfPage> getPage(int pageNumber, {bool autoCloseAndroid = false}) =>
      _deliver(() async {
        // The viewer asks for page 1 twice, first for the document layout.
        // Reuse the same native handle for both layout and texture creation.
        final existing = _pages[pageNumber];
        if (existing != null) return existing;
        final page = await _document.getPage(
          pageNumber,
          // pdfx marks every Pigeon page returned with this flag as closed.
          // Only Android actually closes it. Darwin registers a page that
          // must stay open until the last texture update and then be closed.
          autoCloseAndroid:
              autoCloseAndroid &&
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android,
        );
        final view = _PreviewPage(this, page);
        _pages[pageNumber] = view;
        if (page.width <= 0 ||
            page.height <= 0 ||
            !page.width.isFinite ||
            !page.height.isFinite) {
          throw StateError('Invalid page dimensions');
        }
        return view;
      });

  @override
  Future<void> close() => _closing ??= _release();

  Future<void> _release() async {
    isClosed = true;
    _onFailure = null;
    if (_pending > 0) await _idle.future;
    for (final texture in _textures.toList()) {
      await texture.dispose();
    }
    for (final page in _pages.values) {
      await page.close();
    }
    _pages.clear();
    await _tryRelease(_document.close);
  }
}

// A rejected native close must not strand the other handles or display
// errors from the previous response over its replacement.
Future<void> _tryRelease(Future<void> Function() release) async {
  try {
    await release();
  } on Object {
    // Best effort. A native handle can already have been released.
  }
}

class _PreviewPage extends PdfPage {
  new(this._owner, this._page)
    : super(
        document: _owner,
        id: _page.id,
        pageNumber: _page.pageNumber,
        width: _page.width,
        height: _page.height,
        autoCloseAndroid: _page.autoCloseAndroid,
      ) {
    isClosed = _page.isClosed;
  }

  final _PreviewDocument _owner;
  final PdfPage _page;

  @override
  Future<PdfPageTexture> createTexture() => _owner._deliver(() async {
    final texture = _PreviewTexture(_owner, await _page.createTexture());
    _owner._textures.add(texture);
    return texture;
  });

  @override
  Future<PdfPageImage?> render({
    required double width,
    required double height,
    PdfPageImageFormat format = PdfPageImageFormat.jpeg,
    String? backgroundColor,
    Rect? cropRect,
    int quality = 100,
    bool forPrint = false,
    @visibleForTesting bool removeTempFile = true,
  }) => _owner._deliver(
    () => _page.render(
      width: width,
      height: height,
      format: format,
      backgroundColor: backgroundColor,
      cropRect: cropRect,
      quality: quality,
      forPrint: forPrint,
    ),
  );

  @override
  Future<void> close() async {
    if (isClosed) return;
    isClosed = true;
    await _tryRelease(_page.close);
  }
}

class _PreviewTexture extends PdfPageTexture {
  new(this._owner, this._texture)
    : super(
        id: _texture.id,
        pageId: _texture.pageId,
        pageNumber: _texture.pageNumber,
      );

  final _PreviewDocument _owner;
  final PdfPageTexture _texture;
  int _updates = 0;
  Completer<void>? _idle;
  Future<void>? _closing;

  @override
  int? get textureWidth => _texture.textureWidth;

  @override
  int? get textureHeight => _texture.textureHeight;

  @override
  bool get hasUpdatedTexture => _texture.hasUpdatedTexture;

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
  }) => _owner._deliver(() async {
    if (_closing != null) return false;
    _updates++;
    try {
      final updated = await _texture.updateRect(
        documentId: documentId,
        destinationX: destinationX,
        destinationY: destinationY,
        width: width,
        height: height,
        sourceX: sourceX,
        sourceY: sourceY,
        textureWidth: textureWidth,
        textureHeight: textureHeight,
        fullWidth: fullWidth,
        fullHeight: fullHeight,
        backgroundColor: backgroundColor,
        allowAntiAliasing: allowAntiAliasing,
      );
      if (!updated && _closing == null) throw StateError('PDF texture failed');
      return updated;
    } finally {
      _updates--;
      if (_updates == 0) _idle?.complete();
    }
  });

  // The viewer may evict a texture while it is being drawn, or request
  // disposal at the same time as the document owner.
  @override
  Future<void> dispose() => _closing ??= _release();

  Future<void> _release() async {
    if (_updates > 0) {
      _idle = Completer<void>();
      await _idle!.future;
    }
    await _tryRelease(_texture.dispose);
    _owner._textures.remove(this);
  }
}
