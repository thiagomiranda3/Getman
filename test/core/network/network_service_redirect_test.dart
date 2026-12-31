import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/cookie_interceptor.dart';
import 'package:getman/core/network/cookie_store.dart';
import 'package:getman/core/network/in_memory_cookie_store.dart';
import 'package:getman/core/network/network_config.dart';
import 'package:getman/core/network/network_cookie.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/network/request_inspection.dart';

/// One scripted response hop.
class _Hop {
  new(this.status, {this.location, this.setCookie, this.body = ''});
  final int status;
  final String? location;
  final String? setCookie;
  final String body;
}

/// Returns [hops] in order (clamping to the last for any extra request) and
/// records the [RequestOptions] each hop received so redirect behavior can be
/// asserted per hop.
class _ScriptedAdapter implements HttpClientAdapter {
  new(this.hops);
  final List<_Hop> hops;
  final List<RequestOptions> requests = [];
  final uploads = <List<Uint8List>>[];
  int _i = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    uploads.add(await requestStream?.toList() ?? []);
    final hop = hops[_i < hops.length ? _i : hops.length - 1];
    _i++;
    final headers = <String, List<String>>{
      'content-type': ['text/plain'],
      if (hop.location != null) 'location': [hop.location!],
      if (hop.setCookie != null) 'set-cookie': [hop.setCookie!],
    };
    return ResponseBody.fromString(hop.body, hop.status, headers: headers);
  }

  @override
  void close({bool force = false}) {}
}

class _NoopPersistence implements CookiePersistence {
  @override
  List<NetworkCookie> loadAll() => const [];
  @override
  Future<void> upsert(NetworkCookie cookie) async {}
  @override
  Future<void> remove(String key) async {}
  @override
  Future<void> clearAll() async {}
}

typedef _Harness = ({
  NetworkService svc,
  _ScriptedAdapter adapter,
  InMemoryCookieStore store,
});

_Harness _harness(
  List<_Hop> hops, {
  NetworkConfig config = NetworkConfig.defaults,
}) {
  final store = InMemoryCookieStore(persistence: _NoopPersistence());
  final dio = NetworkService.buildDio(config, CookieInterceptor(store));
  final adapter = _ScriptedAdapter(hops);
  dio.httpClientAdapter = adapter;
  return (svc: NetworkService(dio: dio), adapter: adapter, store: store);
}

String? _headerValue(RequestOptions options, String name) {
  for (final e in options.headers.entries) {
    if (e.key.toLowerCase() == name) return e.value?.toString();
  }
  return null;
}

void main() {
  test(
    'HTTP error payloads remain available even if they look like codes',
    () async {
      for (final status in [404, 503]) {
        final h = _harness([_Hop(status, body: 'CONNECTION_REFUSED')]);
        final result = await h.svc.request(
          url: 'https://api.dev/',
          method: 'GET',
        );
        expect(result.statusCode, status);
        expect(result.headers['content-type'], 'text/plain');
        expect(result.body, 'CONNECTION_REFUSED');
      }
    },
  );

  test(
    'exhausting redirects reports the cause without the destination',
    () async {
      final h = _harness([
        _Hop(302, location: '/private'),
      ], config: const NetworkConfig(maxRedirects: 1));
      await expectLater(
        h.svc.request(url: 'https://api.dev/', method: 'GET'),
        throwsA(
          isA<NetworkFailure>().having(
            (f) => f.message,
            'message',
            'REDIRECT_LIMIT',
          ),
        ),
      );
    },
  );

  test('large UTF-8 uploads replay on 307, then drop on 303', () async {
    final h = _harness([
      _Hop(307, location: '/repeat'),
      _Hop(303, location: '/done'),
      _Hop(200),
    ]);
    final text = 'ação🚀' * 24000;
    final trace = RequestInspection();
    await h.svc.request(
      url: 'https://api.dev/start',
      method: 'POST',
      headers: {'Content-Type': 'text/plain', 'Content-Length': '1'},
      data: text,
      cancelHandle: NetworkCancelHandle()..inspection = trace,
    );
    final bytes = utf8.encode(text);
    for (final i in [0, 1]) {
      final chunks = h.adapter.uploads[i];
      expect(chunks.length, greaterThan(1));
      expect(chunks.every((c) => c.length <= 64 * 1024), isTrue);
      expect(chunks.expand((c) => c), orderedEquals(bytes));
      final hop = h.adapter.requests[i];
      expect(_headerValue(hop, 'content-length'), '${bytes.length}');
      expect(hop.contentType, 'text/plain');
      expect(trace.hops[i].body, text.substring(0, RequestInspection.limit));
      expect(trace.hops[i].previewOnly, isTrue);
    }
    expect(h.adapter.uploads.last, isEmpty);
    expect(_headerValue(h.adapter.requests.last, 'content-length'), isNull);
    expect(trace.hops.last.body, isEmpty);
  });

  test(
    'binary upload preserves a non-zero view offset and inspector size',
    () async {
      final h = _harness([_Hop(200)]);
      final data = Uint8List(100000)..fillRange(10, 99999, 7);
      final trace = RequestInspection();
      await h.svc.request(
        url: 'https://api.dev/upload',
        method: 'PUT',
        data: Uint8List.sublistView(data, 10, 99999),
        headers: {'Content-Type': 'application/octet-stream'},
        cancelHandle: NetworkCancelHandle()..inspection = trace,
      );
      final bytes = h.adapter.uploads.single.expand((c) => c);
      expect(bytes.length, 99989);
      expect(bytes.every((v) => v == 7), isTrue);
      expect(trace.hops.single.body, '99989 bytes');
    },
  );

  test('cancellation while encoding never reaches the transport', () async {
    final h = _harness([_Hop(200)]);
    final cancel = NetworkCancelHandle();
    final pending = h.svc.request(
      url: 'https://api.dev/upload',
      method: 'POST',
      data: 'x' * 102400,
      cancelHandle: cancel,
    );
    cancel.cancel();
    await expectLater(
      pending,
      throwsA(
        isA<NetworkFailure>().having(
          (e) => e.type,
          'type',
          NetworkFailureType.cancelled,
        ),
      ),
    );
    expect(h.adapter.requests, isEmpty);
  });

  test(
    'inspector tracks POST rewrite and cookies after interceptors',
    () async {
      final h = _harness([
        _Hop(303, location: '/two', setCookie: 'sid=abc; Path=/'),
        _Hop(200, body: 'ok'),
      ]);
      final trace = RequestInspection(oauth: true);
      await h.svc.request(
        url: 'https://api.dev/one',
        method: 'POST',
        headers: {'Authorization': 'Bearer private'},
        cancelHandle: NetworkCancelHandle()..inspection = trace,
      );
      expect(trace.hops.map((h) => h.method), ['POST', 'GET']);
      expect(trace.hops.first.status, 303);
      expect(trace.hops.first.headers.values, contains('Bearer ***'));
      expect(trace.hops.last.url, 'https://api.dev/two');
      expect(trace.hops.last.headers.values, contains('sid=abc'));
      expect(
        trace.display(1, {}, reveal: false).headers.values,
        isNot(contains('sid=abc')),
      );
    },
  );

  test('waterfall records each redirect, headers and body in order', () async {
    final h = _harness([
      _Hop(302, location: '/two'),
      _Hop(301, location: '/three'),
      _Hop(200, body: 'ok'),
    ]);
    final response = await h.svc.request(
      url: 'https://api.dev/one',
      method: 'GET',
    );
    expect(response.timingUs, hasLength(4));
    expect(response.timingUs, orderedEquals([...response.timingUs]..sort()));
    expect(response.timingUs.last ~/ 1000, response.durationMs);
  });

  const credentialHeaders = {
    'aUtHoRiZaTiOn': 'Bearer secret',
    'WWW-Authenticate': 'secret challenge',
    'Cookie': 'session=secret',
    'Cookie2': 'legacy=secret',
  };
  for (final destination in [
    'http://api.dev/x',
    'http://api.dev:443/x',
    'https://api.dev:8443/x',
    'https://other.dev/x',
  ]) {
    test('redirect to $destination strips every credential header', () async {
      final h = _harness([
        _Hop(302, location: destination),
        _Hop(200, body: 'ok'),
      ]);
      await h.svc.request(
        url: 'https://api.dev/login',
        method: 'GET',
        headers: {...credentialHeaders, 'X-Trace': 'keep'},
      );

      for (final entry in credentialHeaders.entries) {
        expect(
          _headerValue(h.adapter.requests[0], entry.key.toLowerCase()),
          entry.value,
        );
        expect(
          _headerValue(h.adapter.requests[1], entry.key.toLowerCase()),
          isNull,
          reason: entry.key,
        );
      }
      expect(_headerValue(h.adapter.requests[1], 'x-trace'), 'keep');
    });
  }

  for (final origins in [
    ('https://api.dev/login', 'https://API.dev:443/x'),
    ('http://api.dev:80/login', 'http://api.dev/x'),
    ('https://api.dev:8443/login', '/x'),
  ]) {
    test('same origin preserves credentials: $origins', () async {
      final h = _harness([
        _Hop(302, location: origins.$2),
        _Hop(200, body: 'ok'),
      ]);
      await h.svc.request(
        url: origins.$1,
        method: 'GET',
        headers: credentialHeaders,
      );
      for (final entry in credentialHeaders.entries) {
        expect(
          _headerValue(h.adapter.requests[1], entry.key.toLowerCase()),
          entry.value,
        );
      }
    });
  }

  test(
    '302 captures Set-Cookie and sends it on the redirected hop (same host)',
    () async {
      final h = _harness([
        _Hop(
          302,
          location: 'https://api.dev/home',
          setCookie: 'session=xyz; Path=/',
        ),
        _Hop(200, body: 'ok'),
      ]);

      final r = await h.svc.request(
        url: 'https://api.dev/login',
        method: 'GET',
      );

      expect(r.statusCode, 200);
      expect(r.body, 'ok');
      expect(h.adapter.requests, hasLength(2));
      expect(h.adapter.requests[1].uri.toString(), 'https://api.dev/home');
      expect(
        _headerValue(h.adapter.requests[1], 'cookie'),
        contains('session=xyz'),
      );
      expect(
        h.store.cookieHeaderFor(Uri.parse('https://api.dev/home')),
        contains('session=xyz'),
      );
    },
  );

  test('303 turns the redirected request into a bodyless GET', () async {
    final h = _harness([
      _Hop(303, location: 'https://api.dev/result'),
      _Hop(200, body: 'done'),
    ]);

    final r = await h.svc.request(
      url: 'https://api.dev/submit',
      method: 'POST',
      data: 'a=1',
      headers: {'Content-Type': 'text/plain'},
    );

    expect(r.statusCode, 200);
    expect(h.adapter.requests[1].method, 'GET');
    expect(h.adapter.requests[1].data, isNull);
    expect(_headerValue(h.adapter.requests[1], 'content-type'), isNull);
  });

  test('307 preserves the method and body', () async {
    final h = _harness([
      _Hop(307, location: 'https://api.dev/retry'),
      _Hop(200, body: 'ok'),
    ]);

    await h.svc.request(
      url: 'https://api.dev/submit',
      method: 'POST',
      data: 'payload',
    );

    expect(h.adapter.requests[1].method, 'POST');
    expect(h.adapter.requests[1].data, 'payload');
  });

  test('308 preserves the method and body', () async {
    final h = _harness([
      _Hop(308, location: 'https://api.dev/retry'),
      _Hop(200, body: 'ok'),
    ]);

    await h.svc.request(
      url: 'https://api.dev/submit',
      method: 'PUT',
      data: 'payload',
    );

    expect(h.adapter.requests[1].method, 'PUT');
    expect(h.adapter.requests[1].data, 'payload');
  });

  test(
    '301 on a POST becomes a bodyless GET (browser/curl convention)',
    () async {
      final h = _harness([
        _Hop(301, location: 'https://api.dev/new'),
        _Hop(200, body: 'ok'),
      ]);

      await h.svc.request(
        url: 'https://api.dev/old',
        method: 'POST',
        data: 'x',
      );

      expect(h.adapter.requests[1].method, 'GET');
      expect(h.adapter.requests[1].data, isNull);
    },
  );

  test('302 on a non-POST keeps the method and body', () async {
    final h = _harness([
      _Hop(302, location: 'https://api.dev/new'),
      _Hop(200, body: 'ok'),
    ]);

    await h.svc.request(url: 'https://api.dev/old', method: 'PUT', data: 'x');

    expect(h.adapter.requests[1].method, 'PUT');
    expect(h.adapter.requests[1].data, 'x');
  });

  test('exceeding maxRedirects surfaces a NetworkFailure', () async {
    final h = _harness([
      _Hop(302, location: 'https://api.dev/1'),
      _Hop(302, location: 'https://api.dev/2'),
      _Hop(302, location: 'https://api.dev/3'),
    ], config: const NetworkConfig(maxRedirects: 1));

    await expectLater(
      () => h.svc.request(url: 'https://api.dev/start', method: 'GET'),
      throwsA(isA<NetworkFailure>()),
    );
  });

  test('a cross-host redirect strips the Authorization header', () async {
    final h = _harness([
      _Hop(302, location: 'https://other.dev/x'),
      _Hop(200, body: 'ok'),
    ]);

    await h.svc.request(
      url: 'https://api.dev/login',
      method: 'GET',
      headers: {'Authorization': 'Bearer secret'},
    );

    expect(h.adapter.requests[1].uri.host, 'other.dev');
    expect(_headerValue(h.adapter.requests[1], 'authorization'), isNull);
  });

  test('a cross-host redirect strips a user-typed Cookie header too '
      '(dart:io nonRedirectHeaders parity)', () async {
    final h = _harness([
      _Hop(302, location: 'https://tracker.other.dev/x'),
      _Hop(200, body: 'ok'),
    ]);

    await h.svc.request(
      url: 'https://api.dev/data',
      method: 'GET',
      headers: {'Cookie': 'session=SECRET'},
    );

    expect(h.adapter.requests[1].uri.host, 'tracker.other.dev');
    expect(_headerValue(h.adapter.requests[1], 'cookie'), isNull);
  });

  test('a same-host redirect keeps a user-typed Cookie header', () async {
    final h = _harness([
      _Hop(302, location: 'https://api.dev/x'),
      _Hop(200, body: 'ok'),
    ]);

    await h.svc.request(
      url: 'https://api.dev/data',
      method: 'GET',
      headers: {'Cookie': 'session=SECRET'},
    );

    expect(_headerValue(h.adapter.requests[1], 'cookie'), 'session=SECRET');
  });

  test('a same-host redirect keeps the Authorization header', () async {
    final h = _harness([
      _Hop(302, location: 'https://api.dev/x'),
      _Hop(200, body: 'ok'),
    ]);

    await h.svc.request(
      url: 'https://api.dev/login',
      method: 'GET',
      headers: {'Authorization': 'Bearer secret'},
    );

    expect(
      _headerValue(h.adapter.requests[1], 'authorization'),
      'Bearer secret',
    );
  });

  test('a relative Location is resolved against the current URI', () async {
    final h = _harness([_Hop(302, location: '/home'), _Hop(200, body: 'ok')]);

    await h.svc.request(url: 'https://api.dev/deep/login', method: 'GET');

    expect(h.adapter.requests[1].uri.toString(), 'https://api.dev/home');
  });

  test('followRedirects=false returns the 3xx response unfollowed', () async {
    final h = _harness([
      _Hop(302, location: 'https://api.dev/home', body: 'redirecting'),
    ], config: const NetworkConfig(followRedirects: false));

    final r = await h.svc.request(url: 'https://api.dev/login', method: 'GET');

    expect(r.statusCode, 302);
    expect(h.adapter.requests, hasLength(1));
  });

  test('307 re-sends a multipart FormData body on the next hop', () async {
    // Dio finalizes a FormData on send and a finalized instance cannot be
    // reused — the redirect loop must clone it per hop or the second hop
    // throws an opaque StateError (surfacing as NetworkFailure.unknown).
    final h = _harness([
      _Hop(307, location: 'https://api.dev/retry'),
      _Hop(200, body: 'ok'),
    ]);

    final r = await h.svc.request(
      url: 'https://api.dev/upload',
      method: 'POST',
      data: FormData.fromMap({'field': 'value'}),
    );

    expect(r.statusCode, 200);
    expect(h.adapter.requests, hasLength(2));
    expect(h.adapter.requests[1].method, 'POST');
    expect(h.adapter.requests[1].data, isA<FormData>());
  });

  test('a 3xx without a Location header is the final response', () async {
    final h = _harness([_Hop(304)]);

    final r = await h.svc.request(url: 'https://api.dev/x', method: 'GET');

    expect(r.statusCode, 304);
    expect(h.adapter.requests, hasLength(1));
  });
}
