// PREVIEW viewer for a PDF response, rendered inline via pdfx (native
// pdfium). Explicit load/error state management (never an infinite spinner
// on a corrupt/truncated PDF). Each visit owns its document, including a
// second visit to the very same bytes. PdfPreviewController drains native work.
//
// Gotcha: pdfx's PdfDocument.openData calls assertHasPdfSupport() WITHOUT
// awaiting it, so on a platform with no pdfium binding (headless test VM /
// CI) that assert throws a *detached* async error no try/catch here can
// catch. hasPdfSupport() is awaited and checked FIRST, before ever calling
// openData, to avoid that unrecoverable throw.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/pdf_preview_lease.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:pdfx/pdfx.dart';

/// Native operations needed to open a PDF preview.
class PdfPreviewSource {
  const new();

  Future<bool> isSupported() => hasPdfSupport();

  Future<PdfDocument> open(Uint8List bytes) => PdfDocument.openData(bytes);
}

/// Renders a PDF response inline via pdfx (native pdfium).
///
/// Manages the document load explicitly so a corrupt/truncated PDF always
/// shows the "Cannot render PDF" fallback — never an infinite spinner —
/// regardless of whether pdfx's internal state machine auto-transitions.
class PdfResponseView extends StatefulWidget {
  const new({
    required this.bytes,
    this.source = const PdfPreviewSource(),
    super.key,
  });
  final Uint8List bytes;
  final PdfPreviewSource source;

  @override
  State<PdfResponseView> createState() => _PdfResponseViewState();
}

class _PdfResponseViewState extends State<PdfResponseView> {
  PdfPreviewController? _controller;
  int _generation = 0;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDocument());
  }

  @override
  void didUpdateWidget(PdfResponseView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A re-send reuses this element (the panel keys viewers by kind, not by
    // response) — without a reload the previous PDF stays on screen.
    if (!identical(oldWidget.bytes, widget.bytes) ||
        oldWidget.source != widget.source) {
      _release();
      _failed = false;
      unawaited(_loadDocument());
    }
  }

  void _release() {
    _controller?.dispose();
    _controller = null;
  }

  Future<void> _loadDocument() async {
    final generation = ++_generation;
    bool current() => mounted && generation == _generation;
    void fail() {
      if (!current() || _failed) return;
      _release();
      setState(() => _failed = true);
    }

    final source = widget.source;
    final bytes = widget.bytes;
    try {
      // pdfx reports PDF support on Windows, but PdfViewPinch throws
      // UnimplementedError from initState there.
      if ((!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) ||
          !await source.isSupported()) {
        fail();
        return;
      }
      if (!current()) return;
      final doc = await source.open(bytes);
      if (!current() || doc.pagesCount <= 0) {
        fail();
        await doc.close();
        return;
      }
      setState(() => _controller = PdfPreviewController(doc, fail));
    } on Object {
      fail();
    }
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const loading = Center(child: CircularProgressIndicator());
    Widget fallback() => Center(
      child: Text(
        context.l10n.renderPdf,
        style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
      ),
    );

    final controller = _controller;
    return ColoredBox(
      color: context.appPalette.codeBackground,
      child: controller == null
          ? (_failed ? fallback() : loading)
          : PdfViewPinch(
              key: ObjectKey(controller),
              controller: controller,
              onDocumentError: controller.onDocumentError,
              builders: PdfViewPinchBuilders<DefaultBuilderOptions>(
                options: const DefaultBuilderOptions(),
                documentLoaderBuilder: (_) => loading,
                errorBuilder: (_, _) => fallback(),
              ),
            ),
    );
  }
}
