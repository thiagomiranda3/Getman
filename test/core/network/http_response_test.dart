import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/utils/response_media.dart';

void main() {
  HttpResponseEntity make({Uint8List? bytes}) => HttpResponseEntity(
    statusCode: 200,
    body: 'x',
    headers: const {},
    durationMs: 1,
    bodyBytes: bytes,
  );

  test('bodyBytes defaults to null', () {
    expect(
      const HttpResponseEntity(
        statusCode: 200,
        body: '',
        headers: {},
        durationMs: 0,
      ).bodyBytes,
      isNull,
    );
  });

  test('equality uses bodyBytes length, not identity', () {
    final a = make(bytes: Uint8List.fromList([1, 2, 3]));
    final b = make(bytes: Uint8List.fromList([9, 9, 9]));
    final c = make(bytes: Uint8List.fromList([1, 2]));
    expect(a, equals(b)); // same length → equal
    expect(a, isNot(equals(c))); // different length → not equal
  });

  test('uncaptured bytes still use the legacy URL hint', () {
    final response = make(bytes: Uint8List(1));
    expect(
      response.mediaForDisplay(fallbackUrl: 'https://example.test/a.csv'),
      (kind: ResponseMediaKind.csv, extension: 'csv'),
    );
  });

  test('a new filename suffix distinguishes otherwise identical media', () {
    HttpResponseEntity html(String extension) => HttpResponseEntity(
      statusCode: 200,
      body: 'media',
      headers: const {},
      durationMs: 1,
      bodyBytes: Uint8List(1),
      media: responseMedia(url: 'https://example.test/file.$extension'),
    );
    expect(html('html'), isNot(equals(html('htm'))));
    expect(
      html('htm').copyWithBody('marker', keepBytes: false).media?.extension,
      'htm',
    );
  });

  group('response format without a stored byte buffer', () {
    const marker =
        '[application/octet-stream · 11 B — open the PREVIEW tab to view]';

    for (final type in [
      'text/plain',
      'application/json',
      'application/problem+json',
    ]) {
      test('an explicit $type body wins over a literal media marker', () {
        final response = HttpResponseEntity(
          statusCode: 200,
          body: marker.replaceFirst('application/octet-stream', type),
          headers: {'Content-Type': '$type; charset=utf-8'},
          durationMs: 1,
        );
        expect(response.mediaForDisplay().kind, ResponseMediaKind.textual);
      });
    }

    test('a live text body wins over a literal media marker', () {
      final response = HttpResponseEntity(
        statusCode: 200,
        body: marker,
        headers: const {'content-type': 'application/octet-stream'},
        durationMs: 1,
        media: responseMedia(contentType: 'application/octet-stream'),
      );
      expect(
        response
            .mediaForDisplay(fallbackUrl: 'https://example.test/b.png')
            .kind,
        ResponseMediaKind.textual,
      );
    });

    test('a similar suffix alone is insufficient for an archived marker', () {
      final response = make().copyWithBody(
        '[a note — open the PREVIEW tab to view]',
      );
      expect(response.mediaForDisplay().kind, ResponseMediaKind.textual);
    });

    test('an older headerless media marker remains unavailable', () {
      final response = make().copyWithBody(
        '[csv · 1.2 KB — open the PREVIEW tab to view]',
      );
      expect(response.mediaForDisplay().kind, isNot(ResponseMediaKind.textual));
    });
  });

  test('an unavailable reason survives storage only for a whole marker', () {
    for (final (text, issue) in [
      ('[binary · >51.0 MB$bufferLimitSuffix', ResponseBodyIssue.bufferLimit),
      (
        '[content-encoding: zstd$encodingSuffix',
        ResponseBodyIssue.unsupportedEncoding,
      ),
    ]) {
      final stored = make().copyWithBody(text);
      expect(stored.bodyIssue, issue);
      expect(stored.hasCompleteBody, isFalse);
      expect(stored.copyWithBody('an excerpt $text').hasCompleteBody, isTrue);
      final literal = HttpResponseEntity(
        statusCode: 200,
        body: text,
        headers: const {},
        durationMs: 1,
        media: responseMedia(),
      );
      expect(literal.bodyIssue, isNull);
      final stopped = literal.copyWithBody(text, bodyIssue: issue);
      expect(stopped, isNot(literal));
      expect(stopped.hasCompleteBody, isFalse);
      expect(stopped.copyWithBody(text, keepBytes: false).bodyIssue, issue);
    }
    expect(
      make().copyWithBody('[note · 19 B$bufferLimitSuffix').bodyIssue,
      isNull,
    );
    expect(
      make().copyWithBody('[binary · text$bufferLimitSuffix').bodyIssue,
      isNull,
    );
  });

  test('copyWithBody preserves bodyBytes by default', () {
    final bytes = Uint8List.fromList([1, 2, 3]);
    final r = make(bytes: bytes).copyWithBody('placeholder');
    expect(r.body, 'placeholder');
    expect(r.bodyBytes, bytes);
  });

  test('copyWithBody(keepBytes: false) drops bodyBytes', () {
    final bytes = Uint8List.fromList([1, 2, 3]);
    final r = make(bytes: bytes).copyWithBody('placeholder', keepBytes: false);
    expect(r.body, 'placeholder');
    // The history downgrade path relies on this to release superseded media
    // buffers (S5) — status/headers/duration still ride along.
    expect(r.bodyBytes, isNull);
    expect(r.statusCode, 200);
    expect(r.durationMs, 1);
  });
}
