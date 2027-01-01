import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/features/history/data/models/request_config_model.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/tabs/data/datasources/tabs_local_data_source.dart';
import 'package:getman/features/tabs/data/models/request_tab_model.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;
  late Box<HttpRequestTabModel> tabsBox;
  late Box<dynamic> metaBox;
  late TabsLocalDataSourceImpl dataSource;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('getman_tabs_ds_test');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(HttpRequestConfigAdapter());
    }
    if (!Hive.isAdapterRegistered(2)) {
      Hive.registerAdapter(HttpRequestTabModelAdapter());
    }
    tabsBox = await Hive.openBox<HttpRequestTabModel>(HiveBoxes.tabs);
    metaBox = await Hive.openBox(HiveBoxes.tabsMeta);
    dataSource = TabsLocalDataSourceImpl();
  });

  tearDown(() async {
    await Hive.deleteFromDisk();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  HttpRequestTabModel model(String id) => HttpRequestTabModel(
    config: HttpRequestConfig(id: id, url: 'https://$id.dev'),
    tabId: id,
  );

  group('legacy migration', () {
    test(
      'an old draft matching the sample stays protected after upgrade',
      () async {
        final sample = HttpRequestTabEntity.sample('original');
        await tabsBox.close();
        Hive.registerAdapter(_LegacyTabAdapter(), override: true);
        try {
          final old = await Hive.openBox<HttpRequestTabModel>(HiveBoxes.tabs);
          await old.put(sample.tabId, HttpRequestTabModel.fromEntity(sample));
          await old.close();
        } finally {
          Hive.registerAdapter(HttpRequestTabModelAdapter(), override: true);
        }
        tabsBox = await Hive.openBox<HttpRequestTabModel>(HiveBoxes.tabs);
        final draft = tabsBox.get(sample.tabId)!.toEntity();
        expect(draft.config, sample.config);
        expect(draft.isPinned, isTrue);
        expect(draft.response!.timingUs, [1200, 3000]);
        expect(draft.hasSampleBaseline, isFalse);
        expect(
          const TabDirtyChecker()(tab: draft, savedConfigs: const {}),
          isTrue,
        );
      },
    );

    test(
      'a restarted edit stays dirty until restored to the complete sample',
      () async {
        final sample = HttpRequestTabEntity.sample('sample');
        final edited = sample.copyWith(
          config: sample.config.copyWith(method: 'POST'),
        );
        await dataSource.putTab(HttpRequestTabModel.fromEntity(edited));
        await tabsBox.close();
        tabsBox = await Hive.openBox<HttpRequestTabModel>(HiveBoxes.tabs);
        final restored = (await dataSource.getTabs()).single.toEntity();
        const dirty = TabDirtyChecker();
        expect(restored, edited);
        expect(dirty(tab: restored, savedConfigs: const {}), isTrue);
        expect(
          dirty(
            tab: restored.copyWith(config: sample.config),
            savedConfigs: const {},
          ),
          isFalse,
        );
      },
    );

    test(
      're-keys an int-keyed box by tabId preserving insertion order',
      () async {
        // Legacy layout: auto-increment int keys from box.addAll.
        await tabsBox.addAll([model('a'), model('b'), model('c')]);
        expect(tabsBox.keys.every((k) => k is int), isTrue);

        final tabs = await dataSource.getTabs();

        expect(tabs.map((t) => t.tabId), ['a', 'b', 'c']);
        expect(tabsBox.keys.toSet(), {'a', 'b', 'c'});
        expect(metaBox.get(TabsLocalDataSourceImpl.orderKey), ['a', 'b', 'c']);
      },
    );

    test('does not rewrite a box already keyed by tabId', () async {
      await dataSource.putTab(model('a'));
      await dataSource.saveOrder(['a']);

      final tabs = await dataSource.getTabs();

      expect(tabs.map((t) => t.tabId), ['a']);
      expect(tabsBox.keys.toSet(), {'a'});
    });
  });

  group('order reconciliation', () {
    test(
      'drops order entries whose tab no longer exists and appends unknown tabs',
      () async {
        await tabsBox.putAll({
          'a': model('a'),
          'b': model('b'),
          'c': model('c'),
        });
        // 'ghost' has no box entry; 'b' is in the box but missing from the
        // order.
        await metaBox.put(TabsLocalDataSourceImpl.orderKey, [
          'c',
          'ghost',
          'a',
        ]);

        final tabs = await dataSource.getTabs();

        expect(tabs.map((t) => t.tabId), ['c', 'a', 'b']);
      },
    );

    test('returns all box entries when no order was ever saved', () async {
      await tabsBox.putAll({'a': model('a'), 'b': model('b')});

      final tabs = await dataSource.getTabs();

      expect(tabs.map((t) => t.tabId).toSet(), {'a', 'b'});
    });
  });

  group('incremental writes', () {
    test('putTab, saveOrder and deleteTabs round-trip', () async {
      await dataSource.putTab(model('a'));
      await dataSource.putTab(model('b'));
      await dataSource.saveOrder(['b', 'a']);

      expect((await dataSource.getTabs()).map((t) => t.tabId), ['b', 'a']);

      await dataSource.deleteTabs(['a']);

      expect(tabsBox.get('a'), isNull);
      expect((await dataSource.getTabs()).map((t) => t.tabId), ['b']);
    });

    test('putTab overwrites the existing entry for the same tabId', () async {
      await dataSource.putTab(model('a'));
      final updated = HttpRequestTabModel(
        config: HttpRequestConfig(id: 'a', url: 'https://edited.dev'),
        tabId: 'a',
      );
      await dataSource.putTab(updated);

      expect(tabsBox.length, 1);
      expect(tabsBox.get('a')!.config.url, 'https://edited.dev');
    });

    test(
      'saveTabs rewrites the whole box keyed by tabId plus the order',
      () async {
        await dataSource.putTab(model('stale'));
        await dataSource.saveTabs([model('a'), model('b')]);

        expect(tabsBox.keys.toSet(), {'a', 'b'});
        expect(metaBox.get(TabsLocalDataSourceImpl.orderKey), ['a', 'b']);
        expect((await dataSource.getTabs()).map((t) => t.tabId), ['a', 'b']);
      },
    );
  });
}

// Frozen type 2 layout from before the first-run marker.
class _LegacyTabAdapter extends HttpRequestTabModelAdapter {
  @override
  void write(BinaryWriter writer, HttpRequestTabModel obj) {
    final fields = <Object?>[
      obj.config,
      'ok',
      null,
      200,
      3,
      false,
      null,
      null,
      obj.tabId,
      null,
      true,
      [1200, 3000],
    ];
    writer.writeByte(fields.length);
    for (final (index, value) in fields.indexed) {
      writer
        ..writeByte(index)
        ..write(value);
    }
  }
}
