// Root dispatcher for non-textual responses: a PREVIEW/RAW toggle (keys
// media_toggle_*) over the viewer picked for the received response
// (image/csv/html/pdf/video/audio/binary). RAW is
// always BinaryResponseView; PREVIEW shows a "not stored this session"
// placeholder when the live bytes are gone (restored tab / older time-travel
// entry, since bodyBytes is never persisted to Hive). Gates its BlocBuilder
// on bodyBytes identity + body + format + content-type, because a
// re-sent response can have different bytes of the same length.
// The toolbar carries the shared ResponseBodyControls cluster (C4):
// panel-level SAVE TO FILE (bytes), SAVE AS EXAMPLE, COMPARE, and COPY gated
// to csv/html.
import 'dart:convert';
import 'dart:typed_data';

import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/core/utils/response_media.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/widgets/live_tabs_builder.dart';
import 'package:getman/features/tabs/presentation/widgets/response/media_preview_tab.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_controls.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_feedback.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/binary_response_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/csv_response_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/html_response_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/image_response_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/media_response_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/pdf_response_view.dart';
import 'package:getman/l10n/l10n.dart';

enum _MediaTab { preview, raw }

/// Renders a non-textual response: a PREVIEW/RAW toggle over the matching
/// viewer. RAW is always the binary card (size + Save); PREVIEW is the
/// kind-specific viewer, or a "not stored this session" placeholder when the
/// live bytes are gone (restored tab / older time-travel entry).
class ResponseMediaPanel extends StatefulWidget {
  const new({required this.tabId, super.key});
  final String tabId;

  @override
  State<ResponseMediaPanel> createState() => _ResponseMediaPanelState();
}

class _ResponseMediaPanelState extends State<ResponseMediaPanel> {
  _MediaTab _tab = _MediaTab.preview;

  @override
  Widget build(BuildContext context) {
    return LiveTabsBuilder(
      buildWhen: (p, n) {
        final pr = p.tabs.byId(widget.tabId)?.response;
        final nr = n.tabs.byId(widget.tabId)?.response;
        if (identical(pr, nr)) return false;
        // Identity, not length: for media, `body` is a placeholder derived
        // from content-type + size, so a re-sent response with different
        // bytes of the same length would otherwise never rebuild. Every send
        // produces a fresh Uint8List.
        return !identical(pr?.bodyBytes, nr?.bodyBytes) ||
            pr?.media != nr?.media ||
            pr?.bodyIssue != nr?.bodyIssue ||
            pr?.body != nr?.body ||
            contentTypeOf(pr?.headers ?? const {}) !=
                contentTypeOf(nr?.headers ?? const {});
      },
      builder: (context, state) {
        final tab = state.tabs.byId(widget.tabId);
        final resp = tab?.response;
        if (resp == null) return const SizedBox.shrink();
        final contentType = contentTypeOf(resp.headers);
        final media = resp.mediaForDisplay(fallbackUrl: tab?.config.url);
        final kind = media.kind;
        // The native player and RAW card use only a filename suffix. Give
        // them the same safe suggestion as the toolbar, never a live URL.
        final fileName = 'response.${media.extension}';
        final bytes = resp.bodyBytes;
        final missing = bytes == null
            ? omittedBodyNotice(context.l10n, resp) ?? context.l10n.notStored
            : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // PREVIEW/RAW toggle (left) + the shared action cluster (right).
            // Wrap mirrors the textual body view: the cluster drops onto a
            // second line instead of overflowing in a narrow pane.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _toggle(context),
                ResponseBodyControls(
                  tabId: widget.tabId,
                  getCopyableText: () => _textishText(kind, bytes),
                  copyEnabled: _isTextish(kind) && bytes != null,
                  copyDisabledTooltip: missing ?? context.l10n.copyMedia,
                  saveEnabled: bytes != null,
                  onSaveToFile: () => _saveBytesToFile(
                    context,
                    bytes,
                    fileName,
                    media.extension,
                  ),
                ),
              ],
            ),
            Expanded(
              child: _tab == _MediaTab.raw || bytes == null
                  ? (missing != null && _tab == _MediaTab.preview
                        ? _notStored(context, missing)
                        : BinaryResponseView(
                            bytes: bytes,
                            contentType: contentType,
                            url: fileName,
                            placeholderBody: missing ?? resp.body,
                          ))
                  : _Preview(
                      bytes: bytes,
                      child: _viewer(
                        context,
                        kind,
                        bytes,
                        contentType,
                        fileName,
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _viewer(
    BuildContext context,
    ResponseMediaKind kind,
    Uint8List bytes,
    String? contentType,
    String fileName,
  ) {
    switch (kind) {
      case ResponseMediaKind.image:
        return ImageResponseView(
          key: const ValueKey('media_preview_image'),
          bytes: bytes,
        );
      case ResponseMediaKind.textual:
        assert(false, 'textual responses must not reach _viewer');
        return const SizedBox.shrink();
      case ResponseMediaKind.csv:
        return CsvResponseView(
          key: const ValueKey('media_preview_csv'),
          bytes: bytes,
        );
      case ResponseMediaKind.html:
        return HtmlResponseView(
          key: const ValueKey('media_preview_html'),
          bytes: bytes,
        );
      case ResponseMediaKind.pdf:
        return PdfResponseView(
          key: const ValueKey('media_preview_pdf'),
          bytes: bytes,
        );
      case ResponseMediaKind.video:
        return MediaResponseView(
          key: const ValueKey('media_preview_video'),
          bytes: bytes,
          isVideo: true,
          contentType: contentType,
          url: fileName,
        );
      case ResponseMediaKind.audio:
        return MediaResponseView(
          key: const ValueKey('media_preview_audio'),
          bytes: bytes,
          isVideo: false,
          contentType: contentType,
          url: fileName,
        );
      case ResponseMediaKind.binary:
        return BinaryResponseView(
          bytes: bytes,
          contentType: contentType,
          url: fileName,
          placeholderBody: '',
        );
    }
  }

  Widget _notStored(BuildContext context, String message) {
    final layout = context.appLayout;
    return Center(
      key: const ValueKey('media_preview_placeholder'),
      child: Padding(
        padding: EdgeInsets.all(layout.pagePadding),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
        ),
      ),
    );
  }

  /// CSV and HTML are the only media kinds with meaningful text to copy.
  static bool _isTextish(ResponseMediaKind kind) =>
      kind == ResponseMediaKind.csv || kind == ResponseMediaKind.html;

  /// Decoded text for text-ish media (same lenient decode the CSV/HTML
  /// viewers use); empty otherwise — Copy is disabled in that case anyway.
  static String _textishText(ResponseMediaKind kind, Uint8List? bytes) {
    if (!_isTextish(kind) || bytes == null) return '';
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// Panel-level SAVE TO FILE: raw bytes with the media extension (the same
  /// pair BinaryResponseView's RAW-card button uses).
  Future<void> _saveBytesToFile(
    BuildContext context,
    Uint8List? bytes,
    String fileName,
    String extension,
  ) async {
    if (bytes == null) return;
    await saveBytesFileWithFeedback(
      context,
      bytes: bytes,
      fileName: fileName,
      dialogTitle: context.l10n.saveResponse,
      allowedExtensions: [extension],
    );
  }

  Widget _toggle(BuildContext context) {
    final layout = context.appLayout;
    Widget seg(String label, _MediaTab t) {
      final active = _tab == t;
      final bg = context.appPalette.selectorActive;
      final onActive = context.appPalette.onColor(bg);
      return GestureDetector(
        onTap: () => setState(() => _tab = t),
        child: Container(
          key: ValueKey('media_toggle_${t.name.toUpperCase()}'),
          margin: EdgeInsets.all(layout.tabSpacing),
          padding: EdgeInsets.symmetric(
            horizontal: layout.badgePaddingHorizontal + 4,
            vertical: layout.badgePaddingVertical + 2,
          ),
          decoration: BoxDecoration(
            color: active ? bg : Colors.transparent,
            border: Border.all(
              color: Theme.of(context).dividerColor,
              width: layout.borderThin,
            ),
            borderRadius: BorderRadius.circular(context.appShape.buttonRadius),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: layout.fontSizeSmall,
              fontWeight: context.appTypography.displayWeight,
              color: active
                  ? onActive
                  : Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: layout.pagePadding),
      child: Wrap(
        children: [
          seg(context.l10n.preview, _MediaTab.preview),
          seg(context.l10n.raw, _MediaTab.raw),
        ],
      ),
    );
  }
}

/// Do not start a parser, decoder or native document for an unseen reply.
/// Keep an existing viewer mounted across visits for its scroll, zoom and
/// playback position. A hidden replacement retires that viewer immediately.
class _Preview extends StatefulWidget {
  const new({required this.bytes, required this.child});

  final Uint8List bytes;
  final Widget child;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  bool _opened = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _opened = _opened || MediaPreviewTab.onStage(context);
  }

  @override
  void didUpdateWidget(_Preview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bytes, widget.bytes) ||
        !Widget.canUpdate(oldWidget.child, widget.child)) {
      _opened = MediaPreviewTab.onStage(context);
    }
  }

  @override
  Widget build(BuildContext context) =>
      _opened ? widget.child : const SizedBox.shrink();
}
