// Abstract cookie-jar contracts: CookieStore is what the request
// interceptor reads/writes (matching + expiry are the implementation's
// job, see InMemoryCookieStore); CookiePersistence is the durable backing
// it delegates to, kept Hive-free here so the store stays unit-testable
// (the data-layer impl lives in features/cookies).

import 'package:flutter/foundation.dart';
import 'package:getman/core/network/network_cookie.dart';

/// The cookie jar as seen by the request interceptor. Implementations decide
/// matching/expiry; persistence is delegated to [CookiePersistence].
abstract class CookieStore {
  /// `name=value; name2=value2` for cookies that match [uri], or null if none.
  String? cookieHeaderFor(Uri uri);

  /// Stores cookies parsed from a response's `Set-Cookie` header.
  void storeFromSetCookie(Uri requestUri, String setCookieHeader);

  /// Snapshot of all stored cookies (for a manager UI).
  List<NetworkCookie> all();

  /// Removes a single [cookie] (matched by its `domain|path|name` key) from
  /// memory and durable storage. A storage failure leaves it removed locally.
  Future<void> remove(NetworkCookie cookie);

  /// Clears the session immediately and awaits confirmation from storage.
  Future<void> clear();
}

/// Storage confirmation for a manual cookie removal.
enum CookieRemovalStatus { saved, saving, failed, retrying }

/// Manual deletion failures live with the jar across dialog visits.
/// Interceptors and stores without durable storage need no recovery UI.
abstract interface class CookieRemovalRecovery implements CookieStore {
  ValueListenable<CookieRemovalStatus> get removalStatus;

  /// Reconcile just the affected keys with the latest session contents.
  Future<void> retryRemovals();
}

/// Durable backing for the cookie jar. Implemented over Hive in the data layer;
/// kept abstract here so the store stays testable without Hive.
abstract class CookiePersistence {
  List<NetworkCookie> loadAll();

  /// Inserts or overwrites a single cookie (keyed by [NetworkCookie.key]).
  Future<void> upsert(NetworkCookie cookie);

  /// Removes a single cookie by its [NetworkCookie.key].
  Future<void> remove(String key);

  Future<void> clearAll();
}
