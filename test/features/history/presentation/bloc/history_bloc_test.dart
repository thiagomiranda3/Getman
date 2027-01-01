import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/features/history/domain/repositories/history_repository.dart';
import 'package:getman/features/history/domain/usecases/history_usecases.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_event.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:mocktail/mocktail.dart';

class MockHistoryRepository extends Mock implements HistoryRepository;

void main() {
  late MockHistoryRepository repo;
  late StreamController<List<HttpRequestConfigEntity>> controller;

  HttpRequestConfigEntity req(String url) =>
      HttpRequestConfigEntity(id: url, url: url);

  setUpAll(() {
    registerFallbackValue(<HttpRequestConfigEntity>[]);
    registerFallbackValue(<String>{});
  });

  setUp(() {
    repo = MockHistoryRepository();
    controller = StreamController<List<HttpRequestConfigEntity>>();
    when(() => repo.watchHistory()).thenAnswer((_) => controller.stream);
    when(() => repo.deleteHistoryEntry(any())).thenAnswer((_) async {});
    when(() => repo.clearHistory(ids: any(named: 'ids')))
        .thenAnswer((_) async {});
    when(() => repo.restoreHistoryEntries(any())).thenAnswer((_) async {});
  });

  tearDown(() => controller.close());

  HistoryBloc build() => HistoryBloc(
    watchHistoryUseCase: WatchHistoryUseCase(repo),
    deleteHistoryEntryUseCase: DeleteHistoryEntryUseCase(repo),
    clearHistoryUseCase: ClearHistoryUseCase(repo),
    restoreHistoryEntriesUseCase: RestoreHistoryEntriesUseCase(repo),
  );

  test('starts loading, then mirrors the watched history', () async {
    final bloc = build();
    addTearDown(bloc.close);
    expect(bloc.state.isLoading, isTrue);

    controller.add([req('https://a.com')]);
    await bloc.stream.firstWhere((s) => !s.isLoading);

    expect(bloc.state.isLoading, isFalse);
    expect(bloc.state.history.map((e) => e.url), ['https://a.com']);
  });

  test('updates on each subsequent emission', () async {
    final bloc = build();
    addTearDown(bloc.close);

    controller.add([req('https://a.com')]);
    await bloc.stream.firstWhere((s) => s.history.length == 1);
    controller.add([req('https://a.com'), req('https://b.com')]);
    await bloc.stream.firstWhere((s) => s.history.length == 2);

    expect(bloc.state.history.map((e) => e.url), [
      'https://a.com',
      'https://b.com',
    ]);
  });

  test(
    'close() cancels the subscription so later emissions are ignored',
    () async {
      final bloc = build();
      controller.add([req('https://a.com')]);
      await bloc.stream.firstWhere((s) => !s.isLoading);

      await bloc.close();

      // Emitting after close must not throw (the subscription is cancelled and
      // the listener also guards on isClosed).
      expect(() => controller.add([req('https://c.com')]), returnsNormally);
      expect(bloc.state.history.map((e) => e.url), ['https://a.com']);
    },
  );

  blocTest<HistoryBloc, HistoryState>(
    'DeleteHistoryEntry optimistically drops the entry and calls the use case',
    build: build,
    seed: () =>
        HistoryState(history: [req('https://a.com'), req('https://b.com')]),
    act: (bloc) => bloc.add(const DeleteHistoryEntry('https://a.com')),
    expect: () => [
      HistoryState(history: [req('https://b.com')]),
    ],
    verify: (_) =>
        verify(() => repo.deleteHistoryEntry('https://a.com')).called(1),
  );

  blocTest<HistoryBloc, HistoryState>(
    'ClearHistory optimistically empties the list and calls the use case',
    build: build,
    seed: () => HistoryState(history: [req('https://a.com')]),
    act: (bloc) => bloc.add(const ClearHistory()),
    expect: () => [const HistoryState()],
    verify: (_) =>
        verify(() => repo.clearHistory(ids: {'https://a.com'})).called(1),
  );

  blocTest<HistoryBloc, HistoryState>(
    'RestoreHistoryEntries calls the use case and emits nothing itself '
    '(the watch stream pushes the merged list)',
    build: build,
    act: (bloc) => bloc.add(RestoreHistoryEntries([req('https://a.com')])),
    expect: () => <HistoryState>[],
    verify: (_) => verify(
      () =>
          repo.restoreHistoryEntries(any(that: equals([req('https://a.com')]))),
    ).called(1),
  );

  test('a failed delete restores its row without losing newer sends', () async {
    final deleted = req('first');
    final newer = req('newer');
    final pending = Completer<void>();
    when(() => repo.deleteHistoryEntry(deleted.id))
        .thenAnswer((_) => pending.future);
    final bloc = build();
    addTearDown(bloc.close);
    controller.add([deleted]);
    await bloc.stream.firstWhere((state) => !state.isLoading);
    bloc.add(DeleteHistoryEntry(deleted.id));
    await bloc.stream.firstWhere((state) => state.history.isEmpty);
    controller.add([newer, deleted]);
    await Future<void>.delayed(Duration.zero);
    expect(bloc.state.history, [newer]);
    pending.completeError(StateError('private contents'));
    await Future<void>.delayed(Duration.zero);
    expect(bloc.state.history, [newer, deleted]);
  });

  test('failed clear rolls back without reviving a replaced row', () async {
    final removed = req('old');
    final replaced = req('previous');
    final current = replaced.withId('replacement');
    final pending = Completer<void>();
    when(() => repo.clearHistory(ids: any(named: 'ids')))
        .thenAnswer((_) => pending.future);
    final bloc = build();
    addTearDown(bloc.close);
    controller.add([removed, replaced]);
    await bloc.stream.firstWhere((state) => !state.isLoading);
    bloc.add(const ClearHistory());
    await bloc.stream.firstWhere((state) => state.history.isEmpty);
    controller.add([current, removed]);
    await Future<void>.delayed(Duration.zero);
    expect(bloc.state.history.map((entry) => entry.id), [current.id]);
    pending.completeError(StateError('private contents'));
    await Future<void>.delayed(Duration.zero);
    expect(bloc.state.history.map((entry) => entry.id), [
      current.id,
      removed.id,
    ]);
  });

  test('watch errors preserve the last list until a fresh snapshot', () async {
    final bloc = build();
    addTearDown(bloc.close);
    final previous = req('last-good');
    controller.add([previous]);
    await bloc.stream.firstWhere((state) => !state.isLoading);
    controller.addError(StateError('private contents'));
    await Future<void>.delayed(Duration.zero);
    expect(bloc.state.history, [previous]);
    expect(bloc.state.watchFailed, isTrue);
    controller.add([]);
    await Future<void>.delayed(Duration.zero);
    expect(bloc.state.history, isEmpty);
  });

  test(
    'retry resubscribes after an initial read failure or closed stream',
    () async {
      final second = StreamController<List<HttpRequestConfigEntity>>();
      addTearDown(second.close);
      final bloc = build();
      addTearDown(bloc.close);
      controller.addError(StateError('private contents'));
      await bloc.stream.firstWhere((state) => state.watchFailed);
      expect(bloc.state.isLoading, isFalse);
      when(() => repo.watchHistory()).thenAnswer((_) => second.stream);
      bloc
        ..add(const RetryHistory())
        ..add(const RetryHistory());
      await Future<void>.delayed(Duration.zero);
      expect(controller.hasListener, isFalse);
      expect(second.hasListener, isTrue);
      second.add([req('recovered')]);
      await bloc.stream.firstWhere((state) => !state.isLoading);
      expect(bloc.state.watchFailed, isFalse);
      expect(bloc.state.history.single.id, 'recovered');
      await second.close();
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.watchFailed, isTrue);
      expect(bloc.state.history.single.id, 'recovered');
      verify(() => repo.watchHistory()).called(2);
    },
  );

  test('sync watch failure can be retried without a stuck spinner', () async {
    when(() => repo.watchHistory()).thenThrow(StateError('private path'));
    final bloc = build();
    addTearDown(bloc.close);
    await bloc.stream.firstWhere((state) => state.watchFailed);
    when(() => repo.watchHistory()).thenAnswer((_) => controller.stream);
    bloc.add(const RetryHistory());
    controller.add([req('recovered')]);
    await bloc.stream.firstWhere((state) => state.history.isNotEmpty);
    expect(bloc.state, HistoryState(history: [req('recovered')]));
  });

  test(
    'independent deletions settle out of order without reviving a success',
    () async {
      final bloc = build();
      addTearDown(bloc.close);
      final a = req('a');
      final b = req('b');
      final c = req('c');
      final saving = Completer<void>();
      when(() => repo.deleteHistoryEntry(a.id))
          .thenAnswer((_) => saving.future);
      controller.add([a, b]);
      await bloc.stream.firstWhere((state) => !state.isLoading);
      final first = Completer<HistoryResult>();
      final second = Completer<HistoryResult>();
      bloc
        ..add(DeleteHistoryEntry(a.id, completion: first))
        ..add(DeleteHistoryEntry(b.id, completion: second));
      expect(await second.future, HistoryResult.saved);
      expect(first.isCompleted, isFalse);
      controller.add([c, a]);
      await bloc.stream.firstWhere((state) => state.history.isNotEmpty);
      expect(bloc.state.history, [c]);
      saving.completeError(StateError('private path'));
      expect(await first.future, HistoryResult.failed);
      expect(bloc.state.history, [c, a]);
    },
  );

  test(
    'a scoped clear keeps later entries in view during and after the write',
    () async {
      final bloc = build();
      addTearDown(bloc.close);
      final a = req('confirmed');
      final b = req('later');
      controller.add([b, a]);
      await bloc.stream.firstWhere((state) => !state.isLoading);
      final done = Completer<HistoryResult>();
      bloc.add(ClearHistory(ids: {a.id}, completion: done));
      expect(await done.future, HistoryResult.saved);
      expect(bloc.state.history, [b]);
      verify(() => repo.clearHistory(ids: {a.id})).called(1);
    },
  );

  test(
    'a failed restore can be retried without replacing concurrent sends',
    () async {
      final bloc = build();
      addTearDown(bloc.close);
      final a = req('deleted');
      final b = req('later');
      final saving = Completer<void>();
      when(() => repo.restoreHistoryEntries([a]))
          .thenAnswer((_) => saving.future);
      final first = Completer<HistoryResult>();
      bloc.add(RestoreHistoryEntries([a], completion: first));
      controller.add([b]);
      await bloc.stream.firstWhere((state) => !state.isLoading);
      saving.completeError(StateError('private path'));
      expect(await first.future, HistoryResult.failed);
      expect(bloc.state.history, [b]);
      when(() => repo.restoreHistoryEntries([a])).thenAnswer((_) async {});
      final retry = Completer<HistoryResult>();
      bloc.add(RestoreHistoryEntries([a], completion: retry));
      expect(await retry.future, HistoryResult.saved);
      expect(bloc.state.history, [b]);
      controller.add([b, a]);
      await bloc.stream.firstWhere((state) => state.history.length == 2);
      expect(bloc.state.history, [b, a]);
    },
  );
  test('retry does not wait for a broken subscription to clean up', () async {
    final cleanup = Completer<void>();
    final broken = StreamController<List<HttpRequestConfigEntity>>(
      onCancel: () => cleanup.future,
    );
    when(repo.watchHistory).thenAnswer((_) => broken.stream);
    final bloc = build();
    addTearDown(bloc.close);
    broken.addError(StateError('private contents'));
    await bloc.stream.firstWhere((state) => state.watchFailed);
    when(repo.watchHistory).thenAnswer((_) => controller.stream);
    bloc.add(const RetryHistory());
    await Future<void>.delayed(Duration.zero);
    final subscribed = controller.hasListener;
    cleanup.complete();
    await broken.close();
    expect(subscribed, isTrue);
    controller.add([req('recovered')]);
    await bloc.stream.firstWhere((state) => state.history.isNotEmpty);
    expect(bloc.state.watchFailed, isFalse);
  });
}
