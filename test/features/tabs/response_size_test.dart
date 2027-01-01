// NetworkService response-size semantics using only synthetic Dio streams.
// For first-read timings, add --dart-define=GETMAN_MEASURE_SIZE=true.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/network/content_encoding.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/features/tabs/data/models/request_tab_model.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/one_time_input.dart';
import 'package:getman/features/tabs/domain/logic/response_history.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_summary.dart';

class _Bytes implements HttpClientAdapter {
  new(this.bytes, this.headers);
  final List<int> bytes;
  final Map<String, List<String>> headers;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromBytes(bytes, 200, headers: headers);

  @override
  void close({bool force = false}) {}
}

const _latin = 'text/plain; charset=iso-8859-1';
const _tab = HttpRequestTabEntity(
  tabId: 'fixture',
  config: HttpRequestConfigEntity(id: 'fixture'),
);

Future<HttpResponseEntity> _read(
  List<int> bytes, {
  String type = 'text/plain',
  String? length,
  String? encoding,
  ContentEncodingDecoder decoder = decodeContentEncoding,
  String method = 'GET',
}) async {
  final dio = Dio()
    ..httpClientAdapter = _Bytes(bytes, {
      'content-type': [type],
      if (length != null) 'Content-Length': [length],
      if (encoding != null) 'content-encoding': [encoding],
    });
  try {
    final service = NetworkService(dio: dio, contentDecoder: decoder);
    return await service.request(
      url: 'https://fixture.invalid/body',
      method: method,
    );
  } finally {
    dio.close();
  }
}

void main() {
  for (final size in [1, 65536, 65537]) {
    test('Latin-1 measures the text bytes before decoding at $size', () async {
      final bytes = Uint8List(size)..fillRange(0, size, 0xe9);
      final response = await _read(bytes, type: _latin);
      expect(response.body.length, size);
      expect(response.bodyBytes, isNull);
      expect(knownResponseSizeBytes(response), size);
      expect(responseSizeBytes(response.copyWithBody(response.body)), size);
    });
  }

  test(
    'replacement characters and a stripped BOM do not change size',
    () async {
      final invalid = await _read([0xff, 0x61]);
      expect(invalid.body, '\uFFFDa');
      expect(knownResponseSizeBytes(invalid), 2);
      const large = 65537;
      final many = await _read(Uint8List(large)..fillRange(0, large, 0xff));
      expect(many.body.length, large);
      expect(knownResponseSizeBytes(many), large);
      final bom = await _read([0xef, 0xbb, 0xbf, 0x61]);
      expect(bom.body, 'a');
      expect(knownResponseSizeBytes(bom), 4);
      final onlyBom = await _read([0xef, 0xbb, 0xbf]);
      expect(onlyBom.body, isEmpty);
      expect(knownResponseSizeBytes(onlyBom), 3);
    },
  );

  test('declared size, empty responses and media retain precedence', () async {
    final declared = await _read([0xe9], type: _latin, length: '27');
    expect(knownResponseSizeBytes(declared), 27);
    for (final value in ['-3', 'bad']) {
      final unknown = await _read([0xe9], type: _latin, length: value);
      expect(knownResponseSizeBytes(unknown), 1);
    }
    for (final method in ['GET', 'HEAD']) {
      final empty = await _read([], method: method, length: '42');
      expect(knownResponseSizeBytes(empty), 0);
    }
    final media = await _read([1, 2, 3], type: 'image/png', length: '27');
    expect(knownResponseSizeBytes(media), 3);
  });

  test('counts decompressed bytes when no size is declared', () async {
    for (final length in [null, '1']) {
      final response = await _read(
        [0x78],
        type: _latin,
        encoding: 'gzip',
        length: length,
        decoder: (_, _, {required maxOutputBytes}) async =>
            (bytes: Uint8List.fromList([0xe9, 0xe9]), exceededLimit: false),
      );
      expect(response.body, 'éé');
      expect(knownResponseSizeBytes(response), length == null ? 2 : 1);
    }
  });

  test(
    'body rewrites and masked echoes do not inherit the original size',
    () async {
      final raw = await _read(latin1.encode('é-token'), type: _latin);
      expect(knownResponseSizeBytes(raw), 7);
      expect(knownResponseSizeBytes(raw.copyWithBody('é')), 2);
      final masked = redactInputEchoes(raw, ['token']);
      expect(masked.body, 'é-***');
      expect(knownResponseSizeBytes(masked), 6);
      expect(knownResponseSizeBytes(redactInputEchoes(raw, ['absent'])), 7);
      expect(knownResponseSizeBytes(raw), 7);
    },
  );

  test('session history keeps the count until the body is omitted', () async {
    const size = kLargeResponseViewerChars + 1;
    final bytes = Uint8List(size)..fillRange(0, size, 0xe9);
    final large = await _read(bytes, type: _latin);
    final tab = recordResponse(_tab, large, 2, saveLarge: false);
    expect(knownResponseSizeBytes(tab.responseHistory.single.response), size);
    final latest = await _read([0xe9], type: _latin);
    final kept = recordResponse(tab, latest, 2, saveLarge: true);
    expect(knownResponseSizeBytes(kept.responseHistory.last.response), size);
    final trimmed = recordResponse(tab, latest, 2, saveLarge: false);
    final missing = trimmed.responseHistory.last.response;
    expect(missing.bodyIssue, ResponseBodyIssue.historyLimit);
    expect(knownResponseSizeBytes(missing), isNull);
    expect(knownResponseSizeBytes(trimmed.response!), 1);
    // The storage schema carries text and headers, not raw payload lengths.
    final restored = HttpRequestTabModel.fromEntity(trimmed).toEntity();
    expect(knownResponseSizeBytes(restored.response!), 2);
    expect(
      knownResponseSizeBytes(restored.responseHistory.last.response),
      isNull,
    );
  });

  test('legacy sizes agree with UTF-8 for pairs and unpaired surrogates', () {
    for (final text in [
      'text',
      '\u007f\u0080\u07ff\u0800\uffff',
      '🐦a😃',
      '\ud800',
      '\udfff',
      '\ud800α\udfff',
      '\udfff\ud800',
      '\ud800🐦\udfff',
    ]) {
      final old = HttpResponseEntity(
        statusCode: 200,
        headers: const {},
        body: text,
        durationMs: 0,
      );
      expect(knownResponseSizeBytes(old), utf8.encode(text).length);
    }
  });

  testWidgets('identical decoded text still refreshes its size', (
    tester,
  ) async {
    // A malformed single byte and a literal U+FFFD both display as �.
    HttpRequestTabEntity show(int count) => _tab.copyWith(
      response: HttpResponseEntity(
        statusCode: 200,
        body: '\uFFFD',
        headers: const {},
        durationMs: 9,
        textByteLength: count,
      ),
    );
    final current = ValueNotifier(show(1));
    addTearDown(current.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: current,
            builder: (_, tab, _) => ResponseSummary(tab: tab),
          ),
        ),
      ),
    );
    expect(find.text('1 B').hitTestable(), findsOneWidget);
    current.value = show(3);
    await tester.pump();
    expect(find.text('3 B').hitTestable(), findsOneWidget);
    expect(find.text('1 B'), findsNothing);
  });

  if (const bool.fromEnvironment('GETMAN_MEASURE_SIZE')) {
    test('first read measurement', _measure);
  }
}

// Measure only the first metadata lookup on each distinct response. Reusing
// an instance here would exercise the Expando cache after the first sample.
Future<void> _measure() async {
  const size = 2 * 1024 * 1024;
  for (final sample in ['ascii', 'latin1', 'utf8']) {
    final bytes = sample == 'utf8'
        ? utf8.encode('aé🐦b' * (size ~/ 8))
        : (Uint8List(size)
            ..fillRange(0, size, sample == 'latin1' ? 0xe9 : 0x61));
    final r = await _read(
      bytes,
      type: sample == 'latin1' ? _latin : 'text/plain',
    );
    // Keep the old allocation as an opt-in reference, never as a timing
    // assertion. Flutter tests are debug builds with platform-specific clocks.
    for (final path in ['encode', 'live', 'snapshot']) {
      final timings = <int>[];
      int? count;
      for (var i = 0; i < 10; i++) {
        final response = path == 'live'
            ? r.copyWithBody(r.body)
            : HttpResponseEntity(
                statusCode: r.statusCode,
                body: r.body,
                headers: r.headers,
                durationMs: r.durationMs,
              );
        final watch = Stopwatch()..start();
        count = path == 'encode'
            ? utf8.encode(response.body).length
            : knownResponseSizeBytes(response);
        watch.stop();
        if (i > 0) timings.add(watch.elapsedMicroseconds);
      }
      timings.sort();
      expect(count, sample == 'latin1' && path != 'live' ? 2 * size : size);
      debugPrintSynchronously(
        'SIZE $sample $path input=${bytes.length} output=$count '
        'medianUs=${timings[timings.length ~/ 2]}',
      );
    }
  }
}
