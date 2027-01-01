// InMemoryCookieStore: the CookieStore implementation used at runtime — an
// in-memory list is the session source of truth, with every mutation
// flushed to a CookiePersistence. Automatic capture never blocks the request;
// manual removals keep unconfirmed keys for retry. RFC 6265 §5.4 longer paths
// come first when a server reads only the first duplicate name.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/cookie_store.dart';
import 'package:getman/core/network/network_cookie.dart';

/// In-memory cookie jar backed by a [CookiePersistence]. The in-memory list is
/// the session source of truth; mutations flush to durable storage. Expired
/// cookies are pruned on read. [now] is injectable for deterministic tests.
class InMemoryCookieStore implements CookieRemovalRecovery {
  new({required this.persistence, int Function()? now})
    : now = now ?? (() => DateTime.now().millisecondsSinceEpoch);
  final CookiePersistence persistence;
  final int Function() now;
  final List<NetworkCookie> _cookies = [];
  final _removals = <String, _Removal>{};
  final _status = ValueNotifier<CookieRemovalStatus>(CookieRemovalStatus.saved);

  @override
  ValueListenable<CookieRemovalStatus> get removalStatus => _status;

  /// Loads persisted cookies into memory (call once at boot).
  void hydrate() {
    _cookies
      ..clear()
      ..addAll(persistence.loadAll());
    _pruneExpired();
  }

  @override
  String? cookieHeaderFor(Uri uri) {
    final n = now();
    final matching =
        _cookies.where((c) => !c.isExpired(n) && c.matches(uri)).toList()
          // RFC 6265 §5.4: cookies with longer paths sort before shorter ones,
          // so a more-specific cookie wins for servers that read the first
          // value of a duplicated name.
          ..sort((a, b) => b.path.length.compareTo(a.path.length));
    if (matching.isEmpty) return null;
    return matching.map((c) => '${c.name}=${c.value}').join('; ');
  }

  @override
  void storeFromSetCookie(Uri requestUri, String setCookieHeader) {
    final parsed = NetworkCookie.parseSetCookie(
      setCookieHeader,
      requestUri: requestUri,
      nowEpochMs: now(),
    );
    if (parsed.isEmpty) return;
    for (final cookie in parsed) {
      _cookies.removeWhere((c) => c.key == cookie.key);
      // A server can delete a cookie by setting it already-expired; honor that
      // by simply not re-adding an expired one. Persist incrementally — one
      // put/delete per affected cookie, not a whole-jar rewrite. Best-effort:
      // never block the request path on a write.
      final current = cookie.isExpired(now()) ? null : cookie;
      if (current != null) _cookies.add(current);
      unawaited(_persist(cookie.key, current));
    }
  }

  @override
  List<NetworkCookie> all() {
    _pruneExpired();
    return List.unmodifiable(_cookies);
  }

  @override
  Future<void> remove(NetworkCookie cookie) {
    final key = cookie.key;
    _cookies.removeWhere((c) => c.key == key);
    return _delete({key}, () => persistence.remove(key));
  }

  @override
  Future<void> clear() {
    final keys = {..._removals.keys, for (final cookie in _cookies) cookie.key};
    _cookies.clear();
    return _delete(keys, persistence.clearAll);
  }

  // Track only identities, never deleted values. A late response from one
  // operation cannot acknowledge a later deletion of the same key.
  Future<void> _delete(Set<String> keys, Future<void> Function() write) async {
    final removal = _Removal();
    for (final key in keys) {
      _removals[key] = removal;
    }
    _updateStatus();
    try {
      await write();
      for (final key in keys) {
        if (_removals[key] == removal) _removals.remove(key);
      }
    } on Object {
      removal.failed = true;
      throw const PersistenceFailure('Cookie removal failed');
    } finally {
      _updateStatus();
    }
  }

  Future<void> _persist(String key, NetworkCookie? cookie) async {
    final prior = _removals[key];
    try {
      if (cookie == null) {
        await persistence.remove(key);
      } else {
        await persistence.upsert(cookie);
      }
    } on Object {
      // The live jar always wins. A failed automatic write cannot interrupt
      // a request or acknowledge an earlier, still unconfirmed removal.
      return;
    }
    if (prior != null && _removals[key] == prior) {
      _removals.remove(key);
      _updateStatus();
    }
  }

  void _updateStatus({bool retryComplete = false}) {
    if (!retryComplete && _status.value == CookieRemovalStatus.retrying) return;
    if (_removals.isEmpty) {
      _status.value = CookieRemovalStatus.saved;
    } else {
      _status.value = _removals.values.any((item) => item.failed)
          ? CookieRemovalStatus.failed
          : CookieRemovalStatus.saving;
    }
  }

  @override
  Future<void> retryRemovals() async {
    if (_status.value != CookieRemovalStatus.failed) return;
    _status.value = CookieRemovalStatus.retrying;
    // Submit the snapshot in one turn to the FIFO storage owner. A later
    // Set-Cookie follows these operations and is never erased by a new clear.
    final current = {for (final cookie in all()) cookie.key: cookie};
    await Future.wait([
      for (final entry in _removals.entries)
        if (entry.value.failed) _persist(entry.key, current[entry.key]),
    ]);
    _updateStatus(retryComplete: true);
  }

  /// Drops expired cookies from memory **and** durable storage. Called from
  /// [hydrate] and [all] so a cookie that lapses while stored disappears from
  /// the manager list and the Hive box, not just from outgoing requests.
  /// Best-effort persistence removal — never blocks on the write.
  void _pruneExpired() {
    final n = now();
    final expired = _cookies
        .where((c) => c.isExpired(n))
        .toList(growable: false);
    if (expired.isEmpty) return;
    _cookies.removeWhere((c) => c.isExpired(n));
    for (final c in expired) {
      unawaited(_persist(c.key, null));
    }
  }
}

class _Removal {
  bool failed = false;
}
