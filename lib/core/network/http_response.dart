// HttpResponseEntity: the response half of a request/response pair
// (statusCode/body/headers/durationMs), plus optional bodyBytes for
// non-textual responses. Hive omits the bytes and media hint. Native players
// use separate temporary files. See media_temp_file_io.dart.

import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/utils/response_media.dart';

/// Why there is no body to copy. An empty HTTP response is still complete.
enum ResponseBodyIssue {
  empty,
  storageLimit,
  historyLimit,
  missingMedia,
  bufferLimit,
  unsupportedEncoding,
}

// Old tabs and saved examples predate the in-memory reason. Match only the
// complete shape emitted by ResponseReader, never a suffix of a document.
const bufferLimitSuffix = ' — too large to buffer; open externally]';
const encodingSuffix =
    ' — unsupported; remove the Accept-Encoding header to let the '
    'server fall back]';
final _size = RegExp(r'^>?\d{1,16}(?:\.\d)? (?:[KM]B|B)$');

// bodyBytes participates in equality via bodyBytes?.length in props; a full
// multi-MB byte compare every rebuild is intentionally avoided.
// ignore: getman_lints/equatable_props_complete
class HttpResponseEntity extends Equatable {
  const new({
    required this.statusCode,
    required this.body,
    required this.headers,
    required this.durationMs,
    this.bodyBytes,
    this.textByteLength,
    this.media,
    this._bodyIssue,
    this.timingUs = const [],
  });
  final int statusCode;
  final String body;
  final Map<String, String> headers;
  final int durationMs;

  /// Cumulative microseconds at each completed redirect, final headers and
  /// end of body. Empty for responses without instrumentation.
  final List<int> timingUs;

  /// Raw bytes for a non-textual (media/binary) response. Null for text,
  /// restored tabs and history entries whose buffers have been discarded.
  final Uint8List? bodyBytes;

  /// Bytes passed to the text decoder, after any decompression. The live
  /// response can retain this count without retaining another copy of the
  /// payload. Restored, rewritten and omitted text has no such measurement.
  final int? textByteLength;

  /// The final hop's format, including a positive decision that this is
  /// plain text. No request, redirect or resolved filename is retained.
  final ResponseMedia? media;

  final ResponseBodyIssue? _bodyIssue;

  ResponseBodyIssue? get bodyIssue {
    if (statusCode == 0 || bodyBytes != null) return null;
    if (_bodyIssue != null) return _bodyIssue;
    if (body.isEmpty) return ResponseBodyIssue.empty;
    // A genuine textual response can consist of exactly the characters
    // used by a storage marker. A fresh network result knows its format.
    if (media?.kind == ResponseMediaKind.textual) return null;
    if (body == kResponseBodyTooLargePlaceholder) {
      return ResponseBodyIssue.storageLimit;
    }
    if (body == kHistoryBodyNotKeptPlaceholder) {
      return ResponseBodyIssue.historyLimit;
    }
    if (bufferLimitSize != null) return ResponseBodyIssue.bufferLimit;
    if (body.startsWith('[content-encoding: ') &&
        body.endsWith(encodingSuffix)) {
      return ResponseBodyIssue.unsupportedEncoding;
    }
    if (mediaForDisplay().kind != ResponseMediaKind.textual) {
      return ResponseBodyIssue.missingMedia;
    }
    return null;
  }

  /// The stream may have stopped at the cap before its total was known.
  /// Keep the '>' in that case. Never include arbitrary header text.
  String? get bufferLimitSize {
    if (!body.startsWith('[') || !body.endsWith(bufferLimitSuffix)) return null;
    final prefix = '[${contentTypeOf(headers) ?? 'binary'} · ';
    final end = body.length - bufferLimitSuffix.length;
    if (end <= prefix.length ||
        end - prefix.length > 22 ||
        !body.startsWith(prefix)) {
      return null;
    }
    final size = body.substring(prefix.length, end);
    return _size.hasMatch(size) ? size : null;
  }

  bool get hasCompleteBody => switch (bodyIssue) {
    null || ResponseBodyIssue.empty => true,
    _ => false,
  };

  /// Persisted responses have no bytes. A media marker can survive even
  /// when the Content-Type is generic. Never offer its text as a real body.
  ResponseMedia mediaForDisplay({String? fallbackUrl}) {
    if (media case final captured?) return captured;
    final contentType = contentTypeOf(headers);
    final inferred = responseMedia(
      contentType: contentType,
      url: bodyBytes == null && body.isNotEmpty ? null : fallbackUrl,
      sniffBytes: bodyBytes,
    );
    if (inferred.kind == ResponseMediaKind.textual &&
        bodyBytes == null &&
        storedMediaDetails(body, contentType) != null) {
      return (kind: ResponseMediaKind.binary, extension: 'bin');
    }
    return inferred;
  }

  /// Returns a copy with [body] replaced, keeping status/headers/duration —
  /// used when an over-limit text body is swapped for a placeholder before
  /// persisting. By default media [bodyBytes] ride along (the persistence
  /// callers rely on that; bytes are dropped at the model layer anyway).
  /// Pass `keepBytes: false` to null them out — the in-session history
  /// downgrade uses it so a superseded media entry releases its (up to
  /// 50 MiB) buffer instead of pinning it in RAM for the whole session.
  HttpResponseEntity copyWithBody(
    String body, {
    bool keepBytes = true,
    ResponseBodyIssue? bodyIssue,
  }) => HttpResponseEntity(
    statusCode: statusCode,
    body: body,
    headers: headers,
    durationMs: durationMs,
    timingUs: timingUs,
    bodyBytes: keepBytes ? bodyBytes : null,
    textByteLength: bodyIssue == null && identical(body, this.body)
        ? textByteLength
        : null,
    media: media,
    bodyIssue: bodyIssue ?? (identical(body, this.body) ? _bodyIssue : null),
  );

  // bodyBytes itself is excluded from props — a list compare on multi-MB
  // buffers every rebuild is unacceptable. Its length is a cheap discriminator.
  @override
  List<Object?> get props => [
    statusCode,
    body,
    headers,
    durationMs,
    timingUs,
    bodyBytes?.length,
    textByteLength,
    media,
    _bodyIssue,
  ];
}
