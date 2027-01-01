// Prefer the received byte count over re-encoding displayed response text.
// Older snapshots only have their declared size or a UTF-8 estimate.

import 'package:getman/core/network/http_response.dart';

/// Only restored or edited bodies need a scan. Cache it per immutable response.
final Expando<int> _sizeCache = Expando<int>('responseSizeBytes');

/// Best-effort size. Keep declared lengths for text, including compressed
/// responses, then use the byte count captured before character decoding.
int responseSizeBytes(HttpResponseEntity response) =>
    _receivedBytes(response) ??
    (_sizeCache[response] ??= _utf8Length(response.body));

// Count without an encoded copy. Start with one byte per UTF-16 unit.
// An unpaired surrogate encodes as U+FFFD (three bytes), while a valid
// pair needs four bytes in total, two more than its two initial units.
int _utf8Length(String text) {
  var count = text.length;
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (c < 0x80) continue;
    if (c < 0x800) {
      count++;
      continue;
    }
    count += 2;
    if ((c & 0xFC00) == 0xD800 &&
        i + 1 < text.length &&
        (text.codeUnitAt(i + 1) & 0xFC00) == 0xDC00) {
      i++;
    }
  }
  return count;
}

int? _receivedBytes(HttpResponseEntity response) {
  final bytes = response.bodyBytes;
  if (bytes != null) return bytes.length;
  // A HEAD or 304 may echo the resource length without sending a body.
  // Decoding may also consume a byte-order mark and produce empty text.
  if (response.body.isEmpty && (response.textByteLength ?? 0) == 0) return 0;
  for (final e in response.headers.entries) {
    if (e.key.toLowerCase() == 'content-length') {
      final n = int.tryParse(e.value.trim());
      if (n != null && n >= 0) return n;
    }
  }
  return response.textByteLength;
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
