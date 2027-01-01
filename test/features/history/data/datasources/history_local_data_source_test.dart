import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/exceptions.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/features/history/data/datasources/history_local_data_source.dart';
import 'package:getman/features/history/data/models/request_config_model.dart';
import 'package:hive_ce/hive.dart';

class _FailingHistoryAdapter extends HttpRequestConfigAdapter {
  @override
  void write(BinaryWriter writer, HttpRequestConfig obj) {
    if (obj.id == 'rejected') throw const FormatException('synthetic');
    super.write(writer, obj);
  }
}

void main() {
  late Directory tempDir;
  late Box<HttpRequestConfig> box;
  late HistoryLocalDataSourceImpl dataSource;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('getman_history_ds_test');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter<HttpRequestConfig>(_FailingHistoryAdapter());
    }
    box = await Hive.openBox<HttpRequestConfig>(HiveBoxes.history);
    dataSource = HistoryLocalDataSourceImpl();
  });

  tearDown(() async {
    await Hive.deleteFromDisk();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  HttpRequestConfig makeConfig({
    String method = 'GET',
    String url = 'https://example.com',
    String body = '',
    Map<String, String>? headers,
  }) => HttpRequestConfig(
    method: method,
    url: url,
    body: body,
    headers: headers ?? {},
  );

  test('concurrent sends keep history signatures unique', () async {
    await dataSource.addToHistory(makeConfig(), 10);
    await Future.wait([
      dataSource.addToHistory(makeConfig(), 10),
      dataSource.addToHistory(makeConfig(), 10),
    ]);
    expect(await dataSource.getHistory(), hasLength(1));
  });

  test('clear stays ordered between concurrent sends', () async {
    await dataSource.addToHistory(makeConfig(), 10);
    await Future.wait([
      dataSource.addToHistory(makeConfig(), 10),
      dataSource.clearHistory(),
      dataSource.addToHistory(makeConfig(url: 'https://new.example'), 10),
    ]);
    expect((await dataSource.getHistory()).map((e) => e.url), [
      'https://new.example',
    ]);
  });

  test('undo and a simultaneous send cannot duplicate a signature', () async {
    await Future.wait([
      dataSource.restoreToHistory([makeConfig()]),
      dataSource.addToHistory(makeConfig(), 10),
    ]);
    expect(await dataSource.getHistory(), hasLength(1));
  });

  test('queued writes recover after a failed operation', () async {
    await box.close();
    await expectLater(
      dataSource.addToHistory(makeConfig(), 10),
      throwsA(isA<PersistenceException>()),
    );
    box = await Hive.openBox<HttpRequestConfig>(HiveBoxes.history);
    await dataSource.addToHistory(makeConfig(), 10);
    expect(await dataSource.getHistory(), hasLength(1));
  });

  test(
    'a failed repeat send cannot erase the previous history entry',
    () async {
      final original = makeConfig()..responseBody = 'earlier result';
      final rejected = makeConfig()
        ..id = 'rejected'
        ..responseBody = 'rejected result';
      await dataSource.addToHistory(original, 10);
      await expectLater(
        dataSource.addToHistory(rejected, 10),
        throwsA(isA<PersistenceException>()),
      );
      expect((await dataSource.getHistory()).single.id, original.id);
      await box.close();
      box = await Hive.openBox<HttpRequestConfig>(HiveBoxes.history);
      dataSource = HistoryLocalDataSourceImpl();
      expect(
        (await dataSource.getHistory()).single.responseBody,
        'earlier result',
      );
      final retry = makeConfig()..responseBody = 'saved result';
      await dataSource.addToHistory(retry, 10);
      expect((await dataSource.getHistory()).single.id, retry.id);
    },
  );

  for (final reopen in [false, true]) {
    test(
      'repeat keeps the newer response when trimming, reopen=$reopen',
      () async {
        HttpRequestConfig at(String url, int day) =>
            makeConfig(url: url)..sentAt = DateTime(2026, 1, day);
        await dataSource.addToHistory(at('https://first.test', 1), 2);
        await dataSource.addToHistory(at('https://second.test', 2), 2);
        final repeat = at('https://first.test', 3);
        await dataSource.addToHistory(repeat, 2);
        if (reopen) {
          await box.close();
          box = await Hive.openBox<HttpRequestConfig>(HiveBoxes.history);
          dataSource = HistoryLocalDataSourceImpl();
        }
        final last = at('https://third.test', 4);
        await dataSource.addToHistory(last, 2);
        expect((await dataSource.getHistory()).map((row) => row.id), [
          repeat.id,
          last.id,
        ]);
      },
    );
  }

  test('delete after an in-flight undo removes the restored record', () async {
    final restored = makeConfig()..id = 'restored';
    await Future.wait([
      dataSource.restoreToHistory([restored]),
      dataSource.deleteFromHistory('restored'),
    ]);
    expect(await dataSource.getHistory(), isEmpty);
  });
  for (final reopen in [false, true]) {
    test('trim after Undo keeps newer requests (reopen=$reopen)', () async {
      HttpRequestConfig dated(int day) =>
          makeConfig(url: 'https://item-$day.test')
            ..sentAt = DateTime(2026, 1, day);

      await dataSource.addToHistory(dated(3), 3);
      await dataSource.restoreToHistory([dated(2), dated(1)]);
      if (reopen) {
        await box.close();
        box = await Hive.openBox<HttpRequestConfig>(HiveBoxes.history);
        dataSource = HistoryLocalDataSourceImpl();
      }
      await dataSource.addToHistory(dated(4), 3);
      expect(
        (await dataSource.getHistory()).map((row) => row.sentAt!.day),
        unorderedEquals([2, 3, 4]),
      );
      await dataSource.addToHistory(dated(5), 2);
      expect(
        (await dataSource.getHistory()).map((row) => row.sentAt!.day),
        unorderedEquals([4, 5]),
      );
    });
  }

  test(
    'undo preserves newer duplicate signatures and trims legacy rows first',
    () async {
      final newer = makeConfig(url: 'https://sent.test')
        ..sentAt = DateTime(2026, 2, 2);
      await dataSource.addToHistory(newer, 3);
      final old = makeConfig(url: 'https://sent.test')
        ..sentAt = DateTime(2026, 2);
      final legacy = makeConfig(url: 'https://legacy.test');
      await dataSource.restoreToHistory([old, legacy, legacy]);
      expect((await dataSource.getHistory()).map((row) => row.id), [
        newer.id,
        legacy.id,
      ]);
      final latest = makeConfig(url: 'https://latest.test')
        ..sentAt = DateTime(2026, 2, 3);
      await dataSource.addToHistory(latest, 2);
      expect((await dataSource.getHistory()).map((row) => row.id), [
        newer.id,
        latest.id,
      ]);
    },
  );

  group('addToHistory – dedup', () {
    test('same method+url+body is deduplicated: only one entry remains, '
        'moved to newest position', () async {
      final first = makeConfig(url: 'https://a.com');
      final second = makeConfig(url: 'https://b.com');
      final duplicate = makeConfig(
        url: 'https://a.com',
      ); // same signature as first

      await dataSource.addToHistory(first, 10);
      await dataSource.addToHistory(second, 10);
      await dataSource.addToHistory(
        duplicate,
        10,
      ); // should evict first, re-insert at end

      final history = await dataSource.getHistory();
      expect(history, hasLength(2));
      // The deduplicated entry should be last (newest).
      expect(history.last.url, 'https://a.com');
      expect(history.first.url, 'https://b.com');
    });

    test('different headers on same method+url+body ARE deduplicated — '
        'headers are not part of the dedup key', () async {
      // Headers are intentionally excluded from the dedup signature per
      // docs/architecture/settings-history-updates.md. Two requests that
      // differ only in headers share the
      // same method+url+body signature and are therefore treated as the
      // same logical request.
      final withAccept = makeConfig(
        url: 'https://api.example.com',
        headers: {'Accept': 'application/json'},
      );
      final withBearer = makeConfig(
        url: 'https://api.example.com',
        headers: {'Authorization': 'Bearer token'},
      );

      await dataSource.addToHistory(withAccept, 10);
      await dataSource.addToHistory(withBearer, 10);

      // Both share the same signature; the second replaces the first → 1
      // entry.
      final history = await dataSource.getHistory();
      expect(history, hasLength(1));
    });

    test(
      'two different configs (different URLs) both remain in the box',
      () async {
        final configA = makeConfig(url: 'https://service-a.com/endpoint');
        final configB = makeConfig(url: 'https://service-b.com/endpoint');

        await dataSource.addToHistory(configA, 10);
        await dataSource.addToHistory(configB, 10);

        final history = await dataSource.getHistory();
        expect(history, hasLength(2));
      },
    );

    test(
      'two different configs (different methods) both remain in the box',
      () async {
        final getReq = makeConfig();
        final postReq = makeConfig(method: 'POST');

        await dataSource.addToHistory(getReq, 10);
        await dataSource.addToHistory(postReq, 10);

        final history = await dataSource.getHistory();
        expect(history, hasLength(2));
      },
    );
  });

  group('addToHistory – trim', () {
    test('respects the given limit', () async {
      for (var i = 0; i < 5; i++) {
        await dataSource.addToHistory(makeConfig(url: 'https://req-$i.com'), 3);
      }

      final history = await dataSource.getHistory();
      expect(history, hasLength(3));
    });

    test('actually shrinks below a lowered limit when called again', () async {
      // Fill to 5 entries.
      for (var i = 0; i < 5; i++) {
        await dataSource.addToHistory(
          makeConfig(url: 'https://item-$i.com'),
          10,
        );
      }
      expect(box.length, 5);

      // Adding one more entry with limit=3 should trim to 3.
      await dataSource.addToHistory(makeConfig(url: 'https://new.com'), 3);

      expect(box.length, 3);
    });

    test(
      'dedup-evict and trim in the same add still honor the limit',
      () async {
        // Fill 4 distinct entries.
        for (var i = 0; i < 4; i++) {
          await dataSource.addToHistory(
            makeConfig(url: 'https://d-$i.com'),
            10,
          );
        }
        // Re-adding d-1 evicts the old d-1 (dedup) AND limit=2 trims, in one
        // call.
        await dataSource.addToHistory(makeConfig(url: 'https://d-1.com'), 2);

        final history = await dataSource.getHistory();
        expect(history, hasLength(2));
        expect(history.last.url, 'https://d-1.com'); // re-inserted as newest
      },
    );

    test('oldest entries are trimmed, newest are kept', () async {
      for (var i = 0; i < 4; i++) {
        await dataSource.addToHistory(
          makeConfig(url: 'https://old-$i.com'),
          10,
        );
      }
      await dataSource.addToHistory(makeConfig(url: 'https://newest.com'), 3);

      final history = await dataSource.getHistory();
      expect(history.last.url, 'https://newest.com');
      // Oldest entry should be gone.
      expect(history.any((c) => c.url == 'https://old-0.com'), isFalse);
    });
  });

  group('deleteFromHistory / clearHistory / restoreToHistory (D3)', () {
    test(
      'deleteFromHistory removes only the entry with the given id',
      () async {
        final a = makeConfig(url: 'https://a.com');
        final b = makeConfig(url: 'https://b.com');
        await dataSource.addToHistory(a, 10);
        await dataSource.addToHistory(b, 10);

        await dataSource.deleteFromHistory(a.id);

        final history = await dataSource.getHistory();
        expect(history, hasLength(1));
        expect(history.single.url, 'https://b.com');
      },
    );

    test('deleteFromHistory with an unknown id is a no-op', () async {
      await dataSource.addToHistory(makeConfig(url: 'https://a.com'), 10);
      await dataSource.deleteFromHistory('no-such-id');
      expect(await dataSource.getHistory(), hasLength(1));
    });

    test(
      'dedup index stays consistent after a delete (re-add works)',
      () async {
        final a = makeConfig(url: 'https://a.com');
        await dataSource.addToHistory(a, 10);
        await dataSource.deleteFromHistory(a.id);
        // Re-adding the same signature must not trip a stale index entry.
        await dataSource.addToHistory(makeConfig(url: 'https://a.com'), 10);
        expect(await dataSource.getHistory(), hasLength(1));
      },
    );

    test('clearHistory empties the box and later adds still work', () async {
      await dataSource.addToHistory(makeConfig(url: 'https://a.com'), 10);
      await dataSource.addToHistory(makeConfig(url: 'https://b.com'), 10);

      await dataSource.clearHistory();
      expect(await dataSource.getHistory(), isEmpty);

      await dataSource.addToHistory(makeConfig(url: 'https://c.com'), 10);
      expect((await dataSource.getHistory()).single.url, 'https://c.com');
    });

    test(
      'restoreToHistory re-inserts records, skipping signature duplicates',
      () async {
        final kept = makeConfig(url: 'https://kept.com');
        await dataSource.addToHistory(kept, 10);

        final deleted = makeConfig(url: 'https://deleted.com');
        final duplicateOfKept = makeConfig(url: 'https://kept.com');

        await dataSource.restoreToHistory([deleted, duplicateOfKept]);

        final history = await dataSource.getHistory();
        expect(history, hasLength(2));
        expect(
          history.map((c) => c.url),
          containsAll(['https://kept.com', 'https://deleted.com']),
        );
      },
    );
  });
}
