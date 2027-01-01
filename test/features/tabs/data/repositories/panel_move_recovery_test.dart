// Exercise real tab writes, including a failing Hive panel adapter, then
// close and reopen the temporary boxes. No network transport or user data.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/storage/background_repositories.dart';
import 'package:getman/core/storage/hive_adapters.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/features/tabs/data/datasources/tabs_local_data_source.dart';
import 'package:getman/features/tabs/data/models/panel_model.dart';
import 'package:getman/features/tabs/data/models/request_tab_model.dart';
import 'package:getman/features/tabs/data/repositories/tabs_repository_impl.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/usecases/send_request_use_case.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:hive_ce/hive.dart';
import 'package:mocktail/mocktail.dart';

class _Network extends Mock implements NetworkService;
class _Send extends Mock implements SendRequestUseCase;

class _Writes {
  String? failingName;
  bool failTrim = false;
  final writes = <String>[];
}

class _Panels extends PanelModelAdapter {
  new(this.probe);
  final _Writes probe;

  @override
  void write(BinaryWriter writer, PanelModel obj) {
    probe.writes.add(obj.name);
    if (obj.name == probe.failingName ||
        probe.failTrim && obj.id == 'a' && obj.orderedTabIds.length == 1) {
      throw const FormatException('synthetic');
    }
    super.write(writer, obj);
  }
}

const _moving = HttpRequestTabEntity(
  tabId: 'moving',
  config: HttpRequestConfigEntity(id: 'request', body: 'draft'),
  isPinned: true,
);
const _other = HttpRequestTabEntity(
  tabId: 'other',
  config: HttpRequestConfigEntity(id: 'other'),
);
const _source = PanelEntity(
  id: 'a',
  name: 'A',
  tabs: [_moving],
  activeTabId: 'moving',
);
const _target = PanelEntity(
  id: 'b',
  name: 'B',
  tabs: [_other],
  activeTabId: 'other',
);

List<String> _owners(List<PanelEntity> panels, [String tabId = 'moving']) => [
  for (final panel in panels)
    if (panel.tabs.byId(tabId) != null) panel.name,
];

void main() {
  final adapter = _Writes();
  final repository = TabsRepositoryImpl(
    localDataSource: TabsLocalDataSourceImpl(),
    networkService: _Network(),
  );
  late Directory directory;
  late TabsBloc bloc;

  Future<void> openBoxes() async {
    await Hive.openBox<PanelModel>(HiveBoxes.panels);
    await Hive.openBox<HttpRequestTabModel>(HiveBoxes.tabs);
    await Hive.openBox<dynamic>(HiveBoxes.tabsMeta);
  }

  Future<TabsBloc> load() async {
    final next = TabsBloc(repository: repository, sendRequestUseCase: _Send())
      ..add(const LoadTabs());
    await next.stream.firstWhere((state) => !state.isLoading);
    expect(next.state.saveFailed, isFalse);
    return next;
  }

  Future<List<PanelEntity>> restart() async {
    if (!bloc.isClosed) await bloc.close();
    await Hive.close();
    adapter
      ..failingName = null
      ..failTrim = false;
    await openBoxes();
    bloc = await load();
    return bloc.state.panels;
  }

  setUpAll(() {
    Hive.registerAdapter<PanelModel>(_Panels(adapter), override: true);
    registerHiveAdapters();
  });
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('getman_panel_move');
    Hive.init(directory.path);
    await openBoxes();
    await repository.putTab(_moving);
    await repository.putTab(_other);
    await repository.putPanel(_source);
    await repository.putPanel(_target);
    await repository.savePanelMeta(['a', 'b'], 'a');
    bloc = await load();
    adapter.writes.clear();
  });
  tearDown(() async {
    adapter
      ..failingName = null
      ..failTrim = false;
    if (!bloc.isClosed) await bloc.close();
    await Hive.close();
    await directory.delete(recursive: true);
  });

  Future<void> failMove(String failure, {bool create = false}) async {
    adapter.failingName = failure;
    bloc.add(
      create
          ? const MoveTabToNewPanel('moving', name: 'C')
          : const MoveTabToPanel('moving', 'b'),
    );
    await bloc.stream.firstWhere((state) => state.saveFailed);
    expect(_owners(bloc.state.panels).single, create ? 'C' : 'B');
    await expectLater(
      bloc.flushPendingSaves(),
      throwsA(isA<PersistenceFailure>()),
    );
    expect(bloc.state.saveFailed, isTrue);
  }

  for (final create in [false, true]) {
    final destination = create ? 'C' : 'B';
    for (final failure in ['A', destination]) {
      final scenario = 'create=$create, failing panel=$failure';
      test(
        'failed exit keeps the original owner and draft, $scenario',
        () async {
          await failMove(failure, create: create);
          final reopened = await restart();
          expect(_owners(reopened), ['A']);
          expect(_owners(reopened, 'other'), ['B']);
          expect(bloc.state.findTab('moving'), _moving);
          expect(reopened, [_source, _target]);
        },
      );

      test('retry commits exactly one new owner, $scenario', () async {
        await failMove(failure, create: create);
        adapter
          ..failingName = null
          ..writes.clear();
        await bloc.flushPendingSaves();
        await pumpEventQueue();
        expect(bloc.state.saveFailed, isFalse);
        expect(adapter.writes, [destination, 'A']);
        final reopened = await restart();
        expect(_owners(reopened), [destination]);
        expect(_owners(reopened, 'other'), ['B']);
        expect(bloc.state.findTab('moving'), _moving);
        expect(reopened.first.tabs, isEmpty);
        expect(reopened.first.activeTabId, '');
        expect(reopened.last.tabs.first, _moving);
        expect(reopened.last.activeTabId, create ? 'moving' : 'other');
      });
    }
  }

  test('a retry cannot revive a tab closed after a failed move', () async {
    await failMove('B');
    bloc.add(const RemoveTab('moving'));
    await bloc.stream.firstWhere((s) => s.findTab('moving') == null);
    await expectLater(
      bloc.flushPendingSaves(),
      throwsA(isA<PersistenceFailure>()),
    );
    adapter.failingName = null;
    await bloc.flushPendingSaves();
    expect(_owners(await restart()), isEmpty);
    expect(await repository.getTabs(), [_other]);
  });

  test('a failed move leaves independent panel pairs writable', () async {
    bloc.add(const AddPanel(name: 'C'));
    await bloc.stream.firstWhere((s) => s.panels.length == 3);
    bloc.add(const AddTab());
    await bloc.stream.firstWhere((s) => s.tabs.isNotEmpty);
    final side = bloc.state.tabs.single.tabId;
    await bloc.flushPendingSaves();
    await failMove('B');
    bloc.add(MoveTabToNewPanel(side, name: 'D'));
    await bloc.stream.firstWhere((s) => s.panels.length == 4);
    await expectLater(
      bloc.flushPendingSaves(),
      throwsA(isA<PersistenceFailure>()),
    );
    final reopened = await restart();
    expect(_owners(reopened, side), ['D']);
    expect(_owners(reopened), ['A']);
  });

  test('a subsequent move wins over the failed move', () async {
    await failMove('B');
    bloc.add(const MoveTabToNewPanel('moving', name: 'C'));
    await bloc.stream.firstWhere((s) => s.panels.length == 3);
    await expectLater(
      bloc.flushPendingSaves(),
      throwsA(isA<PersistenceFailure>()),
    );
    adapter.failingName = null;
    await bloc.flushPendingSaves();
    expect(_owners(await restart()), ['C']);
    expect(bloc.state.findTab('moving'), _moving);
  });

  test(
    'closing the source during a failed move keeps a durable owner',
    () async {
      await failMove('B');
      bloc.add(const RemovePanel('a'));
      await bloc.stream.firstWhere((s) => s.panels.length == 1);
      await expectLater(
        bloc.flushPendingSaves(),
        throwsA(isA<PersistenceFailure>()),
      );
      final reopened = await restart();
      expect(_owners(reopened), hasLength(1));
      expect(bloc.state.findTab('moving'), _moving);
    },
  );

  test(
    'a rename cannot split a failed move and later body edits still save',
    () async {
      await failMove('B');
      bloc.add(const RenamePanel('a', 'Renamed'));
      await bloc.stream.firstWhere((s) => s.panels.first.name == 'Renamed');
      final newer = _moving.config.copyWith(body: 'newer');
      bloc.add(UpdateTab(_moving.copyWith(config: newer)));
      await bloc.stream.firstWhere((s) => s.findTab('moving')?.config == newer);
      await expectLater(
        bloc.flushPendingSaves(),
        throwsA(isA<PersistenceFailure>()),
      );
      final reopened = await restart();
      expect(_owners(reopened), ['A']);
      expect(bloc.state.findTab('moving')?.config, newer);
    },
  );

  test(
    'a reversed transfer in the same retry keeps both drafts on a failed trim',
    () async {
      await failMove('B');
      adapter
        ..failingName = null
        ..failTrim = true;
      bloc.add(const MoveTabToPanel('other', 'a'));
      await bloc.stream.firstWhere((s) => s.panels.first.tabs.contains(_other));
      await expectLater(
        bloc.flushPendingSaves(),
        throwsA(isA<PersistenceFailure>()),
      );
      final reopened = await restart();
      expect(_owners(reopened), hasLength(1));
      expect(_owners(reopened, 'other'), hasLength(1));
      expect(bloc.state.findTab('moving'), _moving);
      expect(bloc.state.findTab('other'), _other);
    },
  );

  test(
    'successful retry follows the latest panel and excludes temporary tabs',
    () async {
      await failMove('A');
      bloc.add(const StartPlayground('other', createdTabId: 'scratch'));
      await bloc.stream.firstWhere((s) => s.findTab('scratch') != null);
      bloc.add(const MoveTabToPanel('scratch', 'b'));
      await bloc.stream.firstWhere((s) => s.panels.last.tabs.length == 3);
      await expectLater(
        bloc.flushPendingSaves(),
        throwsA(isA<PersistenceFailure>()),
      );
      adapter.failingName = null;
      await bloc.flushPendingSaves();
      final stored = Hive.box<PanelModel>(HiveBoxes.panels);
      expect(stored.get('b')!.orderedTabIds, ['moving', 'other']);
      expect(stored.get('a')!.orderedTabIds, isEmpty);
      expect(_owners(await restart()), ['B']);
      expect(bloc.state.findTab('scratch'), isNull);
    },
  );

  test(
    'worker restores a new destination missing from the order index',
    () async {
      await bloc.close();
      await Hive.close();
      final worker = await openStorageConnection(
        '${directory.path}/settings.hive',
      );
      final tabs = BackgroundTabsPersistence(worker);
      try {
        await tabs.putPanels([
          _source.copyWith(id: 'c', name: 'C'),
          _source.copyWith(tabs: const [], activeTabId: ''),
        ]);
        // No panelMeta command. A crash could leave the old order on disk.
      } finally {
        await worker.close();
      }
      final reopened = await restart();
      expect(reopened.map((p) => p.id), ['a', 'b', 'c']);
      expect(_owners(reopened), ['C']);
      expect(bloc.state.findTab('moving'), _moving);
    },
  );

  test(
    'a duplicated Playground never reaches the tab or panel store',
    () async {
      bloc.add(const StartPlayground('moving', createdTabId: 'scratch'));
      final ready = await bloc.stream.firstWhere(
        (s) => s.findTab('scratch') != null,
      );
      final scratch = ready.findTab('scratch')!;
      final edits = scratch.config.copyWith(body: 'temporary edits');
      bloc.add(UpdateTab(scratch.copyWith(config: edits)));
      await bloc.stream.firstWhere(
        (s) => s.findTab('scratch')?.config == edits,
      );
      bloc.add(const DuplicateTab('scratch'));
      final duplicated = await bloc.stream.firstWhere(
        (s) => s.tabs.length == 3,
      );
      final copy = duplicated.tabs.last;
      final id = copy.tabId;
      await bloc.flushPendingSaves();
      final stored = Hive.box<HttpRequestTabModel>(HiveBoxes.tabs);
      expect(stored.containsKey(id), isFalse);
      expect(copy.playground, scratch.playground);
      expect(copy.playground?.tabId, 'moving');
      expect(copy.config.body, 'temporary edits');
      expect(id, isNot(scratch.tabId));
      expect(copy.config.id, isNot(scratch.config.id));
      expect(copy.config.id, isNot(_moving.config.id));
      expect(copy.collectionNodeId, isNull);
      bloc.add(ToggleTabPin(id));
      await bloc.stream.firstWhere((s) => s.findTab(id)?.isPinned ?? false);
      bloc.add(MoveTabToPanel(id, 'b'));
      await bloc.stream.firstWhere((s) => s.panels.last.tabs.byId(id) != null);
      await bloc.flushPendingSaves();
      expect(stored.keys, unorderedEquals(['moving', 'other']));
      final panels = Hive.box<PanelModel>(HiveBoxes.panels);
      expect(panels.get('a')!.orderedTabIds, ['moving']);
      expect(panels.get('b')!.orderedTabIds, ['other']);
      await restart();
      expect(bloc.state.findTab('scratch'), isNull);
      expect(bloc.state.findTab(id), isNull);
      expect(bloc.state.findTab('moving'), _moving);
      expect(bloc.state.findTab('other'), _other);
    },
  );

  Future<void> seedInterruptedMove() async {
    await bloc.close();
    await repository.putPanel(
      _target.copyWith(tabs: [_moving, _other], activeTabId: 'moving'),
    );
    await repository.putPanel(
      _target.copyWith(id: 'c', name: 'C', tabs: const [], activeTabId: ''),
    );
    await repository.savePanelMeta(['a', 'b', 'c'], 'a');
    adapter.writes.clear();
  }

  test(
    'a later move survives a second exit without the close handler',
    () async {
      await seedInterruptedMove();
      expect(_owners(await restart()), ['A']);
      bloc.add(const MoveTabToPanel('moving', 'c'));
      await bloc.stream.firstWhere((s) => s.panels.last.tabs.contains(_moving));
      await bloc.flushPendingSaves();

      // Reopen the files immediately. TabsBloc.close() rewrites every panel
      // and would mask a stale reference left in B by the interrupted move.
      await Hive.close();
      await openBoxes();
      final next = await load();
      try {
        expect(_owners(next.state.panels), ['C']);
        expect(next.state.panels.byId('b'), _target);
        expect(next.state.findTab('moving'), _moving);
      } finally {
        await next.close();
      }
    },
  );

  test(
    'a failed ownership repair keeps the workspace usable and retries',
    () async {
      await seedInterruptedMove();
      adapter.failingName = 'B';
      bloc = await load();
      expect(_owners(bloc.state.panels), ['A']);
      expect(bloc.state.panels.byId('b'), _target);
      await expectLater(
        bloc.flushPendingSaves(),
        throwsA(isA<PersistenceFailure>()),
      );
      expect(bloc.state.saveFailed, isTrue);
      adapter.failingName = null;
      await bloc.flushPendingSaves();
      expect(bloc.state.saveFailed, isFalse);
      expect(adapter.writes, everyElement('B'));
      final repaired = Hive.box<PanelModel>(HiveBoxes.panels).get('b')!;
      expect(repaired.orderedTabIds, ['other']);
      expect(repaired.activeTabId, 'other');
    },
  );

  test(
    'a partial write cannot duplicate a tab or revive an unowned record',
    () async {
      await bloc.close();
      // Simulate a stopped write after its first complete destination frame.
      await repository.putPanel(
        _target.copyWith(tabs: [_moving, _other], activeTabId: 'moving'),
      );
      await repository.putTab(
        const HttpRequestTabEntity(
          tabId: 'unowned',
          config: HttpRequestConfigEntity(id: 'unowned'),
        ),
      );
      final reopened = await restart();
      expect(_owners(reopened), ['A']);
      expect(reopened.last, _target);
      expect(bloc.state.findTab('unowned'), isNull);
    },
  );
}
