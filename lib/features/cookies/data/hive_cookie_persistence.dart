// Hive-backed CookiePersistence for the cookie jar (box: cookies); see the
// class doc below for the domain|path|name keying scheme, legacy-key
// migration, and write failures that never identify a cookie.

import 'package:flutter/foundation.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/cookie_store.dart';
import 'package:getman/core/network/network_cookie.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/features/cookies/data/models/stored_cookie_model.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';

/// Hive-backed [CookiePersistence] for the cookie jar. Cookies are stored
/// **keyed by `domain|path|name`** so each `Set-Cookie` is a single put/delete
/// instead of rewriting the whole jar. The jar distinguishes automatic
/// best-effort writes from manual deletions that need recovery.
class HiveCookiePersistence implements CookiePersistence {
  Box<StoredCookieModel> _box() =>
      Hive.box<StoredCookieModel>(HiveBoxes.cookies);

  @override
  List<NetworkCookie> loadAll() {
    try {
      return _box().values.map((m) => m.toCookie()).toList();
    } on Object {
      debugPrint('Cookie load failed');
      return const [];
    }
  }

  Future<void> _write(Future<void> Function() operation) async {
    try {
      await operation();
    } on Object {
      throw const PersistenceFailure('Cookie storage unavailable');
    }
  }

  @override
  Future<void> upsert(NetworkCookie cookie) => _write(
    () => _box().put(cookie.key, StoredCookieModel.fromCookie(cookie)),
  );

  @override
  Future<void> remove(String key) => _write(() => _box().delete(key));

  @override
  Future<void> clearAll() => _write(() => _box().clear());

  /// One-time migration of cookies stored under legacy auto-increment int keys
  /// (pre keyed-storage) to their `domain|path|name` key, so later [upsert]s
  /// overwrite the same logical cookie instead of leaving an int-keyed dup.
  /// No-op once keys are strings. The box must already be open.
  static Future<void> migrateLegacyKeysIfNeeded() async {
    try {
      final box = Hive.box<StoredCookieModel>(HiveBoxes.cookies);
      if (box.isEmpty || !box.keys.any((k) => k is int)) return;
      final values = box.values.toList(growable: false);
      await box.clear();
      await box.putAll({for (final m in values) m.toCookie().key: m});
    } on Object {
      debugPrint('Cookie key migration failed');
    }
  }
}
