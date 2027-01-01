// SseParser: incremental Server-Sent-Events parser. Feed it raw decoded
// text chunks via addChunk; it buffers partial lines/data across chunk
// boundaries and returns each event's `data` payload once a blank line
// dispatches it. Call flush() on stream end to recover a final event that
// never got its trailing blank line. Per the WHATWG spec: CRLF, lone CR,
// and LF all terminate lines (a chunk-final CR stays buffered so a CRLF
// split across chunks is one terminator, not CR + a phantom blank line);
// a colon-less line is a field with an empty value; an empty `data:`
// value still contributes a segment to the newline join. `event:`/`id:`/
// `retry:` fields and comment lines are ignored in this v1. Buffered text
// is capped at kSseMaxBufferedChars — overflow drops the buffers and
// returns a bracketed truncation marker as the event text.

import 'package:flutter/foundation.dart';
import 'package:getman/core/utils/byte_format.dart';

/// Hard cap on the text buffered while an event is still incomplete (the
/// partial line carry + the accumulated `data:` payload), in UTF-16 code
/// units. A server that never sends a line terminator — or a maliciously
/// huge event — would otherwise grow the buffers without bound. 4 MiB
/// comfortably exceeds any SSE payload this client renders.
const int kSseMaxBufferedChars = 4 * 1024 * 1024;

/// Incremental parser for Server-Sent Events. Feed it raw chunks; it returns
/// the `data` payload of each completed event (dispatched on a blank line).
/// `event:` / `id:` / `retry:` / comment lines are ignored in this v1.
class SseParser {
  /// `maxBufferedChars` shrinks the overflow cap so tests can exercise it
  /// without multi-MiB fixtures; production callers use the default.
  new({@visibleForTesting this._maxBufferedChars = kSseMaxBufferedChars});

  final int _maxBufferedChars;
  final StringBuffer _data = StringBuffer();

  /// Whether any `data` field was seen for the pending event. Tracked
  /// separately from `_data.isNotEmpty` so an empty-valued `data:` line still
  /// registers (it contributes an empty segment to the newline join, and an
  /// event whose only data line is empty dispatches an empty string).
  bool _hasData = false;

  // Only an unfinished line needs a buffer. Drop it once consumed so the
  // next event cannot retain its fragments. A trailing CR might start a CRLF.
  StringBuffer? _partial;
  bool _heldCr = false;

  static const int _cr = 0x0D; // '\r'
  static const int _lf = 0x0A; // '\n'

  /// Adds a decoded text [chunk], returning any events completed by it.
  List<String> addChunk(String chunk) {
    final events = <String>[];
    forEachEvent(chunk, events.add);
    return events;
  }

  /// Delivers complete events as the chunk is scanned, without retaining
  /// an intermediate list. [onEvent] must not re-enter this parser.
  void forEachEvent(String chunk, void Function(String) onEvent) {
    var start = 0;
    if (_heldCr && chunk.isNotEmpty) {
      _heldCr = false;
      _consumeLine('', onEvent);
      if (chunk.codeUnitAt(0) == _lf) start = 1;
    }

    // Never concatenate or rescan the prefix on each incoming fragment.
    var i = start;
    while (i < chunk.length) {
      final code = chunk.codeUnitAt(i);
      if (code == _lf || code == _cr) {
        if (code == _cr && i + 1 == chunk.length) {
          _heldCr = true;
          break;
        }
        _consumeLine(
          chunk.substring(start, i),
          onEvent,
          sourceLength: chunk.length,
        );
        if (code == _cr && chunk.codeUnitAt(i + 1) == _lf) i++;
        start = i + 1;
      }
      i++;
    }
    // Cap AFTER consuming complete lines: only text still waiting on a
    // terminator/dispatch counts, so a large chunk of small events is fine.
    final pending = (_partial?.length ?? 0) + (i - start) + (_heldCr ? 1 : 0);
    if (pending + _data.length > _maxBufferedChars) {
      _partial = null;
      _heldCr = false;
      _data.clear();
      _hasData = false;
      onEvent(
        '[SSE event exceeded ${formatBytes(_maxBufferedChars)} — '
        'stream truncated]',
      );
    } else if (start < i) {
      // A JavaScript substring can retain the whole consumed prefix. Join
      // two nonempty pieces to copy just the tail in one native Array.join,
      // without decoding UTF-16 or iterating its code units in Dart.
      final tail = kIsWeb && start > 0 && i - start > 1
          ? [chunk[start], chunk.substring(start + 1, i)].join()
          : chunk.substring(start, i);
      (_partial ??= StringBuffer()).write(tail);
    }
  }

  /// Flushes any buffered event when the stream ends without a trailing blank
  /// line. Call once on the stream's `onDone`. A server that closes right after
  /// `data:` would otherwise lose its last event.
  List<String> flush() {
    final events = <String>[];
    if (_partial != null || _heldCr) {
      _heldCr = false;
      _consumeLine('', events.add);
    }
    if (_hasData) {
      events.add(_data.toString());
      _data.clear();
      _hasData = false;
    }
    return events;
  }

  void _consumeLine(
    String suffix,
    void Function(String) onEvent, {
    int sourceLength = 0,
  }) {
    var line = suffix;
    final prefix = _partial;
    if (prefix != null) {
      _partial = null;
      if (suffix.isNotEmpty) prefix.write(suffix);
      line = prefix.toString();
    }
    if (line.isEmpty) {
      if (_hasData) {
        onEvent(_data.toString());
        _data.clear();
        _hasData = false;
      }
      return;
    }
    // Only data contributes to the payload. Bare "data" is an empty field
    // and at most one ASCII space is removed after the colon.
    const field = 'data:';
    if (line != 'data' && !line.startsWith(field)) return;
    if (_hasData) _data.write('\n');
    _hasData = true;
    if (line.length > field.length) {
      final start = line.startsWith(' ', field.length)
          ? field.length + 1
          : field.length;
      // Even a completed, single-field event can outlive its chunk in the
      // session log. As for the partial tail, detach a JS slice when doing
      // so frees a substantial prefix/suffix. Keep ordinary inputs cheap.
      final length = line.length - start;
      final detach = kIsWeb && length > 1 && sourceLength - length >= 4096;
      _data.write(
        detach
            ? [line[start], line.substring(start + 1)].join()
            : line.substring(start),
      );
    }
  }
}
