// Computes a response body's byte size (bodyBytes, else numeric
// Content-Length header, else the UTF-8 length of the body text, memoized
// per response instance via an Expando) and humanizes it as B/KB/MB for the
// response metadata row.

import 'dart:convert';

import 'package:getman/core/network/http_response.dart';

/// Memoizes the computed size per response instance so a textual body without a
/// `Content-Length` header is UTF-8 measured at most once. Entities are
/// immutable value objects (`copyWithBody` yields a new instance, which
/// correctly misses the cache), so a stale size is impossible. Avoids
/// re-encoding a multi-MB body on every metadata-row rebuild.
final Expando<int> _sizeCache = Expando<int>('responseSizeBytes');

/// Best-effort response size in bytes: prefers [HttpResponseEntity.bodyBytes]
/// if present, else a numeric `Content-Length` header, else the (memoized)
/// UTF-8 byte length of the body.
int responseSizeBytes(HttpResponseEntity response) =>
    _receivedBytes(response) ??
    (_sizeCache[response] ??= utf8.encode(response.body).length);

int? _receivedBytes(HttpResponseEntity response) {
  final bytes = response.bodyBytes;
  if (bytes != null) return bytes.length;
  // A HEAD or 304 may echo the resource length without sending a body.
  if (response.body.isEmpty) return 0;
  for (final e in response.headers.entries) {
    if (e.key.toLowerCase() == 'content-length') {
      final n = int.tryParse(e.value.trim());
      if (n != null && n >= 0) return n;
    }
  }
  return null;
}

/// Metadata-only entries can still carry a measured byte count. Without
/// one, measuring the storage marker would turn a missing sample into data.
int? knownResponseSizeBytes(HttpResponseEntity response) {
  if (response.hasCompleteBody) return responseSizeBytes(response);
  return _receivedBytes(response);
}

String formatResponseSize(HttpResponseEntity response) {
  final size = knownResponseSizeBytes(response);
  return size == null ? '—' : formatBytes(size);
}

/// Humanizes a byte count as `B` / `KB` / `MB`.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  return '${(kb / 1024).toStringAsFixed(1)} MB';
}
