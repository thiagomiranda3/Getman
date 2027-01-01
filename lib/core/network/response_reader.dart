// Bound the stream and decoded body before rendering media or text.
part of 'package:getman/core/network/network_service.dart';

class _ResponseReader {
  new(
    this._maxResponseBytes,
    this._contentDecoder,
    this.response,
    this.url,
    this.stopwatch,
    this.timingUs,
    this.cancelToken,
  );
  final int _maxResponseBytes;
  final ContentEncodingDecoder _contentDecoder;
  final Response<ResponseBody> response;
  final String url;
  final Stopwatch stopwatch;
  final List<int> timingUs;
  final CancelToken cancelToken;
  late final Map<String, String> headersMap = response.headers.map.map(
    (k, v) => MapEntry(k, v.join(', ')),
  );
  int get status => response.statusCode ?? 0;

  HttpResponseEntity _result(
    String body, {
    Uint8List? bytes,
    int? textByteLength,
    ResponseMedia? media,
    ResponseBodyIssue? issue,
  }) => HttpResponseEntity(
    statusCode: status,
    body: body,
    headers: headersMap,
    durationMs: stopwatch.elapsedMilliseconds,
    timingUs: [...timingUs, stopwatch.elapsedMicroseconds],
    bodyBytes: bytes,
    textByteLength: textByteLength,
    bodyIssue: issue,
    // Overflow and unsupported encodings can finish before _render. The
    // final hop is still authoritative even without a buffer to inspect.
    media:
        media ??
        responseMedia(contentType: contentTypeOf(headersMap), url: url),
  );

  HttpResponseEntity _overflow(int size, {bool lowerBound = false}) => _result(
    _tooLargePlaceholder(headersMap, size, sizeIsLowerBound: lowerBound),
    issue: ResponseBodyIssue.bufferLimit,
  );

  Future<HttpResponseEntity> read(String method) async {
    // A HEAD response, and any 1xx/204/304, carries NO body by definition
    // (RFC 7230 §3.3.3) — yet its Content-Length may legally echo the
    // representation's size (HEAD of a 6 GB mirror declares 6 GB with zero
    // body bytes; a 304 may echo the entity length per RFC 7232). The
    // declared-length early-out below must not fire for these: it would
    // render the "too large" placeholder and pointlessly cancel the
    // connection. Read the (empty) body normally instead. The mid-stream
    // overflow guard stays active regardless — it measures bytes actually
    // received, so it never fires on a conforming bodyless response but
    // still protects memory against a server that sends one anyway.
    final bodyless =
        method.toUpperCase() == 'HEAD' ||
        status == 204 ||
        status == 304 ||
        (status >= 100 && status < 200);

    // Early-out: declared length already over the cap → don't read at all.
    final declared = int.tryParse(
      response.headers.value('content-length') ?? '',
    );
    if (!bodyless && declared != null && declared > _maxResponseBytes) {
      cancelToken.cancel();
      stopwatch.stop();
      return _overflow(declared);
    }
    final stream = response.data?.stream;
    final builder = BytesBuilder(copy: false);
    var overflow = false;
    if (stream != null) {
      await for (final chunk in stream) {
        builder.add(chunk);
        if (builder.length > _maxResponseBytes) {
          overflow = true;
          cancelToken.cancel();
          break;
        }
      }
    }
    stopwatch.stop();

    if (overflow) return _overflow(_maxResponseBytes, lowerBound: true);
    return await _decode(builder.takeBytes());
  }

  Future<HttpResponseEntity> _decode(Uint8List raw) async {
    var bytes = raw;
    // Content-Encoding: dart:io auto-decompresses ONLY an exactly-lowercase
    // 'gzip' header value. 'GZIP'/'x-gzip'/'deflate' arrive as raw compressed
    // bytes (which the textual classifier would utf8-decode into mojibake),
    // and 'br'/'zstd' — negotiated by a pasted Chrome-cURL Accept-Encoding —
    // have no Dart decoder at all. Empty bodies skip all of this: a HEAD/304
    // may echo the representation's Content-Encoding with zero body bytes.
    final encoding = _residualContentEncoding(headersMap);
    if (bytes.isNotEmpty && encoding != null) {
      // A gzip-typed PAYLOAD (.tar.gz served as application/gzip with
      // Content-Encoding: gzip) must not be attempt-decoded a second time:
      // the transfer layer already removed the transfer encoding, and a
      // second successful decode would silently hand the user the inner
      // archive instead of the .gz file they requested.
      final gzipTypedPayload = (contentTypeOf(headersMap)?.toLowerCase() ?? '')
          .contains('gzip');
      if (encoding == 'gzip' || encoding == 'x-gzip' || encoding == 'deflate') {
        // Attempt-decode: when the platform already decompressed (dart:io on
        // lowercase 'gzip'), null decoded bytes keep the input as-is.
        // The web stub also keeps the input (the browser already decoded).
        if (!gzipTypedPayload) {
          final decoded = await _contentDecoder(
            bytes,
            encoding,
            maxOutputBytes: _maxResponseBytes,
          );
          // Cancellation can arrive while the worker decodes, after Dio has
          // finished streaming. Never turn that cancelled send into a result.
          if (cancelToken.isCancelled) throw cancelToken.cancelError!;
          if (decoded.exceededLimit) {
            // The bounded decoder stopped at the cap; the full expanded
            // size is deliberately unknown. Show a lower bound, not a total.
            return _overflow(_maxResponseBytes, lowerBound: true);
          }
          bytes = decoded.bytes ?? bytes;
        }
      } else if (!platformDecompressesTransparently) {
        // br / zstd / unknown (or a multi-token chain): surface a clear
        // placeholder instead of feeding compressed bytes to the textual
        // decoder — mirrors the too-large placeholder shape (no bodyBytes),
        // so nothing downstream tries to parse or preview it. On web this
        // branch is SKIPPED: the browser transparently decompresses every
        // encoding it negotiated (incl. br/zstd), so the bytes here are
        // already plain despite the residual header.
        return _result(
          '[content-encoding: $encoding$encodingSuffix',
          issue: ResponseBodyIssue.unsupportedEncoding,
        );
      }
    }

    return await _render(bytes);
  }

  Future<HttpResponseEntity> _render(Uint8List bytes) async {
    final contentType = contentTypeOf(headersMap);
    final media = responseMedia(
      contentType: contentType,
      url: url,
      sniffBytes: bytes,
    );

    if (bytes.isEmpty || media.kind == ResponseMediaKind.textual) {
      final length = bytes.length;
      // Decoding up to 50 MiB is CPU work even though the preceding I/O was
      // async. Pass only bytes/headers, never this service or its Dio sockets.
      if (kIsWeb && length > 64 * 1024) {
        final result = await processDocument<String>(
          DocumentTask.decodeBytes,
          _latin1(headersMap) ? 'latin1' : 'utf8',
          '',
          null,
          bytes,
        );
        if (cancelToken.isCancelled) throw cancelToken.cancelError!;
        if (result != null) {
          return _result(result, media: media, textByteLength: length);
        }
      }
      final body = length <= 64 * 1024
          ? _decodeTextual((bytes, headersMap))
          : await compute(_decodeTextual, (
              bytes,
              headersMap,
            ), debugLabel: 'response.decodeText');
      if (cancelToken.isCancelled) throw cancelToken.cancelError!;
      return _result(body, media: media, textByteLength: length);
    }
    return _result(
      _mediaPlaceholder(contentType, media.kind, bytes.length),
      bytes: bytes,
      media: media,
    );
  }

  /// The lowercased Content-Encoding token still applying to the received
  /// bytes, or null when none does. `identity` tokens are dropped; a
  /// multi-token chain (rare, e.g. `gzip, br`) is returned joined so it lands
  /// in the unsupported-placeholder branch instead of being half-decoded.
  String? _residualContentEncoding(Map<String, String> headers) {
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == 'content-encoding') {
        // Encoding names are case-insensitive tokens (RFC 9110 §8.4) — some
        // servers do send 'GZIP', which dart:io's exact-match auto-decompress
        // ignores; lowercasing here is what routes it to our own decoder.
        final tokens = e.value
            .toLowerCase()
            .split(',')
            .map((t) => t.trim())
            .where((t) => t.isNotEmpty && t != 'identity')
            .toList();
        if (tokens.isEmpty) return null;
        return tokens.length == 1 ? tokens.first : tokens.join(', ');
      }
    }
    return null;
  }

  /// Decodes a textual body honoring the declared `charset` (read from the raw
  /// Content-Type header — [contentTypeOf] strips the parameters). The single-
  /// byte Latin family decodes as latin1; everything else falls back to UTF-8
  /// with malformed sequences replaced (the safe default for unlabeled bodies).
  ///
  /// windows-1252/cp1252 and every iso-8859-* label route to latin1 even
  /// though Dart has no exact codec for them: latin1 maps all 256 bytes
  /// one-to-one, so only the 0x80–0x9F block (curly quotes, €, — in cp1252)
  /// and the few ISO-8859-15 revisions come out as C1 controls — a strictly
  /// better approximation than the UTF-8 branch, which mojibakes EVERY
  /// 0x80–0xFF byte into U+FFFD.
  static String _decodeTextual((Uint8List, Map<String, String>) input) {
    final (bytes, headers) = input;
    return _latin1(headers)
        ? latin1.decode(bytes, allowInvalid: true)
        : utf8.decode(bytes, allowMalformed: true);
  }

  static bool _latin1(Map<String, String> headers) {
    final charset = _charsetOf(headers);
    return charset != null &&
        (charset == 'windows-1252' ||
            charset == 'cp1252' ||
            charset == 'latin1' ||
            charset == 'us-ascii' ||
            charset.startsWith('iso-8859-'));
  }

  static final RegExp _charsetPattern = RegExp(
    r'charset\s*=\s*"?([^";]+)"?',
    caseSensitive: false,
  );

  /// Extracts the lowercased `charset` token from the (case-insensitive)
  /// Content-Type header, or null when absent.
  static String? _charsetOf(Map<String, String> headers) {
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == 'content-type') {
        final match = _charsetPattern.firstMatch(e.value);
        return match?.group(1)?.trim().toLowerCase();
      }
    }
    return null;
  }

  String _mediaPlaceholder(String? contentType, ResponseMediaKind kind, int n) {
    final label = contentType ?? kind.name;
    return '[$label · ${formatBytes(n)}$mediaPreviewSuffix';
  }

  String _tooLargePlaceholder(
    Map<String, String> headers,
    int size, {
    bool sizeIsLowerBound = false,
  }) {
    final ct = contentTypeOf(headers) ?? 'binary';
    final sz = '${sizeIsLowerBound ? '>' : ''}${formatBytes(size)}';
    return '[$ct · $sz$bufferLimitSuffix';
  }
}
