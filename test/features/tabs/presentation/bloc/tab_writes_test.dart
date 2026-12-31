// A retry must use current tab contents and cannot accidentally resurrect
// deleted items. Exit and backup must wait for in-flight storage operations.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_persistence.dart';
import 'package:getman/features/tabs/presentation/bloc/tab_writes.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:mocktail/mocktail.dart';

const _tab = HttpRequestTabEntity(
  tabId: 't',
  config: HttpRequestConfigEntity(id: 'r', url: 'first'),
);
const _panel = PanelEntity(
  id: 'p',
  name: 'panel',
  tabs: [_tab],
  activeTabId: 't',
);

class _Store extends Mock implements TabsPersistence {
  final writes = <String>[];
  bool offline = false;
  Completer<void>? inFlight;
  Future<void> write(String what) async {
    writes.add(what);
    if (offline) throw const PersistenceFailure('private file name');
    await inFlight?.future;
  }

  @override
  Future<void> putTab(HttpRequestTabEntity tab) => write(tab.config.url);
  @override
  Future<void> putPanel(PanelEntity panel) => write('panel ${panel.name}');
  @override
  Future<void> deleteTabs(List<String> tabIds) =>
      write('delete ${tabIds.join()}');
  @override
  Future<void> deletePanels(List<String> panelIds) =>
      write('remove ${panelIds.join()}');
  @override
  Future<void> savePanelMeta(List<String> panelOrder, String activePanelId) =>
      write('active $activePanelId');
}

void main() {
  late _Store store;
  late TabWrites writes;
  late TabsState state;
  setUp(() {
    state = const TabsState().withPanels([_panel], _panel.id);
    store = _Store();
    writes = TabWrites(store, () => state);
  });
  tearDown(() async {
    store.offline = false;
    await writes.close();
  });

  test('explicit flush reports failure and retries the latest edit', () async {
    store.offline = true;
    writes.schedule('t');
    await expectLater(writes.flush(), throwsA(isA<PersistenceFailure>()));
    store.offline = false;
    state = state.withTab(
      _tab.copyWith(config: _tab.config.copyWith(url: 'edited')),
    );
    await writes.flush();
    expect(store.writes, ['first', 'edited']);
    await writes.flush();
    expect(store.writes, ['first', 'edited']);
  });

  test(
    'an exit flush waits for another flush and never loses a later edit',
    () async {
      store.inFlight = Completer<void>();
      writes.schedule('t');
      final first = writes.flush();
      await Future<void>.delayed(Duration.zero);
      expect(store.writes, ['first']);
      var done = false;
      final exit = writes.flush().then((_) => done = true);
      await Future<void>.delayed(Duration.zero);
      final tooEarly = done;
      state = state.withTab(
        _tab.copyWith(config: _tab.config.copyWith(url: 'later')),
      );
      writes.schedule('t');
      store.inFlight!.complete();
      await first;
      await exit;
      expect(tooEarly, isFalse);
      expect(store.writes, ['first', 'later']);
    },
  );

  test('failed structural writes are retried from the live state', () async {
    store.offline = true;
    await writes.putTab(_tab);
    await writes.putPanel(_panel);
    await writes.saveMeta();
    store.writes.clear();
    store.offline = false;
    state = state.withPanel(_panel.copyWith(name: 'renamed'));
    await writes.flush();
    expect(
      store.writes,
      unorderedEquals(['first', 'panel renamed', 'active p']),
    );
  });

  test(
    'a failed create followed by delete never restores the closed tab',
    () async {
      store.offline = true;
      await writes.putTab(_tab);
      state = state.withPanels([], '');
      await writes.deleteTabs(['t']);
      await writes.deletePanel('p');
      store.writes.clear();
      store.offline = false;
      await writes.flush();
      expect(store.writes, unorderedEquals(['delete t', 'remove p']));
    },
  );

  test('an older failure cannot displace a newer success', () async {
    final pending = store.inFlight = Completer<void>();
    final old = writes.putTab(_tab);
    store.inFlight = null;
    await writes.putTab(
      _tab.copyWith(config: _tab.config.copyWith(url: 'new')),
    );
    pending.completeError(const PersistenceFailure('old'));
    await old;
    await writes.flush();
    expect(store.writes, ['first', 'new']);
  });

  test('a late structural follow-up cannot restore a deleted panel', () async {
    state = state.withPanels([], '');
    await writes.deletePanel(_panel.id);
    await writes.putLivePanel(_panel);
    expect(store.writes, ['remove p']);
  });

  test('retry a failed delete from a live tab after it is reopened', () async {
    store.offline = true;
    state = state.withPanels([], '');
    await writes.deleteTabs(['t']);
    state = state.withPanels([_panel], 'p');
    store.offline = false;
    await writes.flush();
    expect(store.writes, ['delete t', 'first']);
  });

  test('flush waits for structural writes started before the flush', () async {
    final pending = store.inFlight = Completer<void>();
    final put = writes.putPanel(_panel);
    var done = false;
    final exit = writes.flush().then((_) => done = true);
    await Future<void>.delayed(Duration.zero);
    final tooEarly = done;
    pending.complete();
    await put;
    await exit;
    expect(tooEarly, isFalse);
  });
}
