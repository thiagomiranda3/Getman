import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/network/cookie_store.dart';
import 'package:getman/core/network/in_memory_cookie_store.dart';
import 'package:getman/core/network/network_cookie.dart';

class _FakePersistence implements CookiePersistence {
  new([this.stored = const []]);
  List<NetworkCookie> stored;
  final List<NetworkCookie> upserted = [];
  final List<String> removed = [];
  bool cleared = false;

  @override
  List<NetworkCookie> loadAll() => stored;
  @override
  Future<void> upsert(NetworkCookie cookie) async => upserted.add(cookie);
  @override
  Future<void> remove(String key) async => removed.add(key);
  @override
  Future<void> clearAll() async => cleared = true;
}

class _Offline extends _FakePersistence {
  @override
  Future<void> upsert(NetworkCookie cookie) =>
      throw StateError('synthetic-error');

  @override
  Future<void> remove(String key) async => throw StateError('synthetic-error');
}

void main() {
  late _FakePersistence persistence;
  var clock = 1000;
  late InMemoryCookieStore store;

  setUp(() {
    persistence = _FakePersistence();
    clock = 1000;
    store = InMemoryCookieStore(persistence: persistence, now: () => clock);
  });

  test('hydrate loads persisted cookies', () {
    persistence = _FakePersistence([
      const NetworkCookie(name: 'a', value: '1', domain: 'api.dev'),
    ]);
    store = InMemoryCookieStore(persistence: persistence, now: () => clock)
      ..hydrate();
    expect(store.all(), hasLength(1));
  });

  test(
    'automatic capture and expiry stay usable with an offline disk',
    () async {
      final jar = InMemoryCookieStore(
        persistence: _Offline(),
        now: () => clock,
      );
      final uri = Uri.parse('https://api.test');
      jar.storeFromSetCookie(uri, 'a=current; Max-Age=1');
      expect(jar.cookieHeaderFor(uri), 'a=current');
      jar.storeFromSetCookie(uri, 'b=expired; Max-Age=0');
      clock += 2000;
      expect(jar.all(), isEmpty);
      await Future<void>.delayed(Duration.zero);
    },
  );

  test(
    'storeFromSetCookie upserts incrementally, then cookieHeaderFor matches',
    () {
      store.storeFromSetCookie(
        Uri.parse('https://api.dev/x'),
        'sid=abc; Path=/',
      );
      // One incremental upsert — not a whole-jar rewrite.
      expect(persistence.upserted, hasLength(1));
      expect(persistence.upserted.single.name, 'sid');
      expect(store.cookieHeaderFor(Uri.parse('https://api.dev/x')), 'sid=abc');
      // Different host → no cookies.
      expect(store.cookieHeaderFor(Uri.parse('https://other.dev/x')), isNull);
    },
  );

  test('upsert replaces a cookie with the same domain/path/name', () {
    final uri = Uri.parse('https://api.dev/');
    store
      ..storeFromSetCookie(uri, 'sid=one')
      ..storeFromSetCookie(uri, 'sid=two');
    expect(store.all(), hasLength(1));
    expect(store.cookieHeaderFor(uri), 'sid=two');
    // Same key upserted twice (latest wins).
    expect(persistence.upserted.map((c) => c.value), ['one', 'two']);
  });

  test(
    'an already-expired Set-Cookie removes the cookie from durable storage',
    () {
      final uri = Uri.parse('https://api.dev/');
      store.storeFromSetCookie(uri, 'sid=gone; Max-Age=0');
      expect(store.all(), isEmpty);
      expect(persistence.removed, isNotEmpty);
    },
  );

  test('expired cookies are filtered out of the request header', () {
    final uri = Uri.parse('https://api.dev/');
    store.storeFromSetCookie(
      uri,
      'sid=abc; Max-Age=10',
    ); // expires at 1000 + 10000
    expect(store.cookieHeaderFor(uri), 'sid=abc');
    clock = 20000;
    expect(store.cookieHeaderFor(uri), isNull);
  });

  test('all() prunes expired cookies from memory and durable storage', () {
    final uri = Uri.parse('https://api.dev/');
    store.storeFromSetCookie(uri, 'sid=abc; Max-Age=10'); // expires at 11000
    expect(store.all(), hasLength(1));

    persistence.removed.clear();
    clock = 20000; // now past expiry
    expect(store.all(), isEmpty);
    expect(persistence.removed, contains('api.dev|/|sid'));
  });

  test('hydrate prunes an expired persisted cookie from durable storage', () {
    persistence = _FakePersistence([
      const NetworkCookie(
        name: 'old',
        value: '1',
        domain: 'api.dev',
        expiresEpochMs: 500, // already expired at clock 1000
      ),
      const NetworkCookie(name: 'live', value: '2', domain: 'api.dev'),
    ]);
    store = InMemoryCookieStore(persistence: persistence, now: () => clock)
      ..hydrate();

    expect(store.all().map((c) => c.name), ['live']);
    expect(persistence.removed, contains('api.dev|/|old'));
  });

  test('cookieHeaderFor orders longer paths first (RFC 6265 5.4)', () {
    final uri = Uri.parse('https://api.dev/v1/users');
    store
      ..storeFromSetCookie(uri, 'broad=1; Path=/')
      ..storeFromSetCookie(uri, 'narrow=2; Path=/v1/users');
    // More-specific (longer) path is sent first, regardless of insertion order.
    expect(store.cookieHeaderFor(uri), 'narrow=2; broad=1');
  });

  test('clear empties memory and durable storage', () async {
    store.storeFromSetCookie(Uri.parse('https://api.dev/'), 'sid=abc');
    await store.clear();
    expect(store.all(), isEmpty);
    expect(persistence.cleared, isTrue);
  });

  test('remove drops one cookie from memory and durable storage', () async {
    store
      ..storeFromSetCookie(Uri.parse('https://api.dev/'), 'a=1; Path=/')
      ..storeFromSetCookie(Uri.parse('https://api.dev/'), 'b=2; Path=/');
    final target = store.all().firstWhere((c) => c.name == 'a');

    await store.remove(target);

    expect(store.all().map((c) => c.name), ['b']);
    expect(persistence.removed, contains('api.dev|/|a'));
  });

  test('remove of a non-stored cookie is a no-op', () async {
    store.storeFromSetCookie(Uri.parse('https://api.dev/'), 'a=1; Path=/');
    await store.remove(
      const NetworkCookie(name: 'ghost', value: '', domain: 'other.dev'),
    );
    expect(store.all(), hasLength(1));
  });
}
