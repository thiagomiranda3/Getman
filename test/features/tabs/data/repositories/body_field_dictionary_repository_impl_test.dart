import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/tabs/data/repositories/body_field_dictionary_repository_impl.dart';
import 'package:getman/features/tabs/domain/entities/body_field_entry.dart';
import 'package:hive_ce/hive.dart';
import 'package:mocktail/mocktail.dart';

class _FailingBox extends Mock implements Box<int>;

void main() {
  late Directory? directory;
  late String boxName;
  late Box<int> box;

  setUp(() async {
    boxName = 'body_dictionary_test_${DateTime.now().microsecondsSinceEpoch}';
    directory = kIsWeb
        ? null
        : await Directory.systemTemp.createTemp('body_dictionary_test');
    Hive.init(directory?.path ?? boxName);
    box = await Hive.openBox<int>(boxName);
  });

  tearDown(() async {
    await Hive.close();
    if (kIsWeb) await Hive.deleteBoxFromDisk(boxName);
    await directory?.delete(recursive: true);
  });

  test(
    'persists names and cumulative counts across closing and reopening',
    () async {
      final repository = BodyFieldDictionaryRepositoryImpl(box);
      await repository.recordUsage({'name': 2, 'email': 1});
      await repository.recordUsage({'email': 2});
      await box.close();
      box = await Hive.openBox<int>(boxName);
      final reopened = BodyFieldDictionaryRepositoryImpl(box);
      expect(reopened.entries, const [
        BodyFieldEntry(name: 'email', usageCount: 3),
        BodyFieldEntry(name: 'name', usageCount: 2),
      ]);
    },
  );

  test('rejects names beyond Hive UTF-8 key capacity before writing', () async {
    final repository = BodyFieldDictionaryRepositoryImpl(box);
    final atLimit = List.filled(85, '名').join();
    final tooLong = List.filled(86, '名').join();
    await repository.recordUsage({atLimit: 1, tooLong: 1});
    await box.close();
    box = await Hive.openBox<int>(boxName);
    expect(box.toMap(), {atLimit: 1});
  });

  test('serializes concurrent increments without losing counts', () async {
    final repository = BodyFieldDictionaryRepositoryImpl(box);
    await Future.wait([
      for (var i = 0; i < 30; i++) repository.recordUsage({'name': 1}),
    ]);
    expect(repository.entries.single.usageCount, 30);
    expect(box.get('name'), 30);
  });

  test('ranks frequency first and lexical name for equal counts', () async {
    final repository = BodyFieldDictionaryRepositoryImpl(box);
    await repository.recordUsage({'zebra': 2, 'alpha': 2, 'often': 5});
    expect(repository.entries.map((entry) => entry.name), [
      'often',
      'alpha',
      'zebra',
    ]);
  });

  test('bounds storage and ignores invalid increments', () async {
    final repository = BodyFieldDictionaryRepositoryImpl(box);
    await repository.recordUsage({
      for (var i = 0; i < 2100; i++) 'key$i': 1,
      'popular': 10,
      '': 5,
      List.filled(257, 'x').join(): 5,
      'negative': -2,
      'zero': 0,
      'huge': 2000000000,
    });
    expect(box.length, 2000);
    expect(box.get('huge'), 1000000000);
    expect(box.get('popular'), 10);
    expect(box.containsKey('negative'), isFalse);
    expect(box.containsKey('zero'), isFalse);
    expect(box.containsKey(''), isFalse);
  });

  test('a full dictionary writes only changed or evicted names', () async {
    final repository = BodyFieldDictionaryRepositoryImpl(box);
    await repository.recordUsage({for (var i = 0; i < 2000; i++) 'known$i': 2});
    final previous = repository.entries;
    final changes = <String>[];
    final subscription = box.watch().listen((event) {
      changes.add(event.key as String);
    });
    addTearDown(subscription.cancel);
    await repository.recordUsage({
      for (var i = 0; i < 8000; i++) 'ignored$i': 1,
    });
    await repository.recordUsage({'known17': 2});
    await repository.recordUsage({'new': 3});
    await Future<void>.delayed(Duration.zero);
    expect(changes.length, 3);
    expect(changes, unorderedEquals(['known17', 'new', previous.last.name]));
    expect(box.get('known17'), 4);
    expect(box.get('new'), 3);
    expect(box.length, 2000);
    expect(previous.first.usageCount, 2);
  });

  test('a large paste keeps late counts and ties after reopening', () async {
    final repository = BodyFieldDictionaryRepositoryImpl(box);
    await repository.recordUsage({'z': 7, 'a': 5, 'old': 1});
    final increments = {
      for (var i = 12000; i >= 0; i--) 'f$i': i.isEven ? 6 : 5,
      for (var i = 0; i < 2100; i++) '${'é' * 128}$i': 10,
      'z': 1000000000,
      'a': 1,
      'old': 8,
      'late': 7,
      'negative': -1,
    };
    final saved = repository.recordUsage(increments);
    increments.clear();
    final next = repository.recordUsage({'late': 1});
    await Future.wait([saved, next]);
    final tied = [for (var i = 0; i <= 12000; i += 2) 'f$i']..sort();
    final expected = [
      const BodyFieldEntry(name: 'z', usageCount: 1000000000),
      const BodyFieldEntry(name: 'old', usageCount: 9),
      const BodyFieldEntry(name: 'late', usageCount: 8),
      const BodyFieldEntry(name: 'a', usageCount: 6),
      for (final name in tied.take(1996))
        BodyFieldEntry(name: name, usageCount: 6),
    ];
    expect(repository.entries, expected);
    await box.close();
    box = await Hive.openBox<int>(boxName);
    expect(box.length, 2000);
    expect(BodyFieldDictionaryRepositoryImpl(box).entries, expected);
  });

  if (kIsWeb) {
    test(
      'large ranking yields to browser events before the first write',
      () async {
        final target = _FailingBox();
        when(() => target.keys).thenReturn(<String>[]);
        when(target.toMap).thenReturn(<dynamic, int>{});
        var turn = false;
        var wroteAfterTurn = false;
        when(() => target.putAll(any())).thenAnswer((_) async {
          wroteAfterTurn = turn;
        });
        final repository = BodyFieldDictionaryRepositoryImpl(target);
        Timer.run(() => turn = true);
        await repository.recordUsage({
          for (var i = 10000; i >= 0; i--) 'key$i': 1,
        });
        expect(wroteAfterTurn, isTrue);
        expect(repository.entries.length, 2000);
      },
    );
  }

  test(
    'a discarded batch still prunes a partially evicted box after restart',
    () async {
      await box.putAll({
        for (var i = 0; i < 2000; i++) 'known$i': 2,
        'popular': 2000000000,
      });
      await box.close();
      box = await Hive.openBox<int>(boxName);
      final repository = BodyFieldDictionaryRepositoryImpl(box);
      expect(repository.entries.length, 2000);
      await repository.recordUsage({'ignored': 1});
      expect(box.length, 2000);
      expect(box.get('popular'), 1000000000);
      expect(box.containsKey('ignored'), isFalse);
    },
  );

  test(
    'a failed eviction is reconciled on the next successful write',
    () async {
      final initial = {for (var i = 0; i < 2000; i++) 'known$i': 1};
      final stored = Map<dynamic, int>.of(initial);
      final target = _FailingBox();
      when(target.toMap).thenAnswer((_) => Map.of(stored));
      when(() => target.putAll(any())).thenAnswer((call) async {
        stored.addAll(call.positionalArguments.single as Map<dynamic, int>);
      });
      var fail = true;
      when(() => target.deleteAll(any())).thenAnswer((call) async {
        if (fail) {
          fail = false;
          throw StateError('interrupted');
        }
        (call.positionalArguments.single as Iterable<dynamic>).forEach(
          stored.remove,
        );
      });
      final repository = BodyFieldDictionaryRepositoryImpl(target);
      final original = repository.entries;
      await expectLater(
        repository.recordUsage({'known0': 2, 'new': 3}),
        throwsA(isA<PersistenceFailure>()),
      );
      expect(repository.entries, original);
      expect(stored['new'], 3);
      // The next batch may itself have no winners. It still needs to
      // reconcile the interrupted eviction before the box is reopened.
      await repository.recordUsage({'zzz': 1});
      expect(stored['new'], isNull);
      expect(stored['known0'], 1);
      await repository.recordUsage({'known1': 1});
      expect(stored, {...initial, 'known1': 2});
    },
  );

  test(
    'failed write surfaces a domain failure and next write recovers',
    () async {
      final failingBox = _FailingBox();
      when(() => failingBox.keys).thenReturn(<String>[]);
      when(failingBox.toMap).thenReturn(<dynamic, int>{});
      var fail = true;
      when(() => failingBox.putAll(any())).thenAnswer((_) async {
        if (fail) {
          fail = false;
          throw const FileSystemException('disk full');
        }
      });
      final repository = BodyFieldDictionaryRepositoryImpl(failingBox);
      await expectLater(
        repository.recordUsage({'name': 1}),
        throwsA(isA<PersistenceFailure>()),
      );
      expect(repository.entries, isEmpty);
      await repository.recordUsage({'name': 2});
      expect(repository.entries, const [
        BodyFieldEntry(name: 'name', usageCount: 2),
      ]);
    },
  );
}
