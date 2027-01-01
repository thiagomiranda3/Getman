import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/git/git_service.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:mocktail/mocktail.dart';

class _MockDataSource extends Mock implements WorkspaceCollectionsDataSource;

void main() {
  setUpAll(() => registerFallbackValue(<CollectionNodeEntity>[]));

  late _MockDataSource ds;

  setUp(() {
    ds = _MockDataSource();
    when(() => ds.write(any(), any())).thenAnswer((_) async {});
    when(() => ds.read(any())).thenAnswer((_) async => const []);
  });

  test('scheduleMirror debounces bursts into a single write', () async {
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 5),
    );
    addTearDown(service.dispose);

    service
      ..scheduleMirror('/ws', const [])
      ..scheduleMirror('/ws', const []); // second cancels the first
    await Future<void>.delayed(const Duration(milliseconds: 30));

    verify(() => ds.write('/ws', any())).called(1);
  });

  test('mirrored emits the root after a successful write', () async {
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 5),
    );
    addTearDown(service.dispose);

    final emitted = service.mirrored.first;
    service.scheduleMirror('/ws', const []);

    await expectLater(emitted, completion('/ws'));
  });

  test('mirrored stays silent when the write fails', () async {
    when(() => ds.write(any(), any())).thenThrow(Exception('disk full'));
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 5),
    );
    addTearDown(service.dispose);

    var emissions = 0;
    final sub = service.mirrored.listen((_) => emissions++);
    addTearDown(sub.cancel);

    service.scheduleMirror('/ws', const []);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(emissions, 0);
  });

  test('read delegates to the data source', () async {
    final service = WorkspaceSyncService(ds);
    addTearDown(service.dispose);

    await service.read('/ws');
    verify(() => ds.read('/ws')).called(1);
  });

  test('a write failure is swallowed (never breaks the session)', () async {
    when(() => ds.write(any(), any())).thenThrow(Exception('disk full'));
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 5),
    );
    addTearDown(service.dispose);

    service.scheduleMirror('/ws', const []);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    // No throw escapes; reaching here is the assertion.
  });

  test(
    'a mirror failure logs once per root, then quiets until recovery',
    () async {
      final failures = <String>[];
      final original = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        if (message != null && message.contains('Workspace mirror failed')) {
          failures.add(message);
        }
      };
      addTearDown(() => debugPrint = original);

      final service = WorkspaceSyncService(
        ds,
        debounce: const Duration(milliseconds: 5),
      );
      addTearDown(service.dispose);

      Future<void> flush() =>
          Future<void>.delayed(const Duration(milliseconds: 20));

      // Two consecutive failures for the same root → logged only once.
      when(() => ds.write(any(), any())).thenThrow(Exception('denied'));
      service.scheduleMirror('/ws', const []);
      await flush();
      service.scheduleMirror('/ws', const []);
      await flush();
      expect(failures.length, 1);
      expect(failures.single, isNot(contains('/ws')));
      expect(failures.single, isNot(contains('denied')));

      // A successful write re-arms logging for that root.
      when(() => ds.write(any(), any())).thenAnswer((_) async {});
      service.scheduleMirror('/ws', const []);
      await flush();

      // The next failure logs again (quieting was reset on recovery).
      when(() => ds.write(any(), any())).thenThrow(Exception('denied again'));
      service.scheduleMirror('/ws', const []);
      await flush();
      expect(failures.length, 2);
    },
  );

  group('mirror recovery', () {
    late WorkspaceSyncService service;
    const initial = [CollectionNodeEntity(id: 'old', name: 'Original')];
    const edited = [CollectionNodeEntity(id: 'new', name: 'Latest')];

    setUp(() {
      service = WorkspaceSyncService(ds, debounce: const Duration(hours: 1));
      addTearDown(service.dispose);
    });

    test('flush drains even a still-armed edit made mid-write', () async {
      final first = Completer<void>();
      when(() => ds.write('/ws', initial)).thenAnswer((_) => first.future);
      service.scheduleMirror('/ws', initial);
      final flushing = service.flushPending();
      await untilCalled(() => ds.write('/ws', initial));
      service.scheduleMirror('/ws', edited);
      first.complete();
      expect(await flushing, isTrue);

      verify(() => ds.write('/ws', edited)).called(1);
    });

    test(
      'retry publishes one failure and one recovery, and uses current data',
      () async {
        final changes = <WorkspaceMirrorIssue?>[];
        service.issue.addListener(() => changes.add(service.issue.value));
        when(() => ds.write('/ws', initial)).thenThrow(Exception('denied'));
        service.scheduleMirror('/ws', initial);
        expect(await service.flushPending(), isFalse);
        expect(await service.flushPending(), isFalse);
        verify(() => ds.write('/ws', initial)).called(1);

        service.retryMirror('/different', edited);
        expect(await service.flushPending(), isFalse);
        verifyNever(() => ds.write('/different', any()));
        service.retryMirror('/ws', edited);
        expect(await service.flushPending(), isTrue);
        verify(() => ds.write('/ws', edited)).called(1);
        expect(changes, [WorkspaceMirrorIssue.write, null]);
      },
    );

    test('retry respects suspension and the failed-read protection', () async {
      when(() => ds.write('/ws', initial)).thenThrow(Exception('denied'));
      service.scheduleMirror('/ws', initial);
      expect(await service.flushPending(), isFalse);
      await service.withMirroringSuspended(() async {
        service.retryMirror('/ws', edited);
      });
      expect(await service.flushPending(), isFalse);
      when(() => ds.read('/ws')).thenThrow(Exception('unreadable'));
      await expectLater(service.read('/ws'), throwsException);
      service.retryMirror('/ws', edited);
      expect(await service.flushPending(), isFalse);
      verifyNever(() => ds.write('/ws', edited));
    });

    test('credentials never reach the workspace through retry', () async {
      const protected = [
        CollectionNodeEntity(
          id: 'request',
          name: 'Request',
          isFolder: false,
          config: HttpRequestConfigEntity(
            id: 'request',
            headers: {'Authorization': 'literal-value'},
          ),
        ),
      ];
      service.scheduleMirror('/ws', protected);
      expect(await service.flushPending(), isFalse);
      expect(service.issue.value, WorkspaceMirrorIssue.credentials);
      service.retryMirror('/ws', protected);
      expect(await service.flushPending(), isFalse);
      verifyNever(() => ds.write(any(), any()));
    });

    test(
      'disconnect drops pending writes and stale failure completions',
      () async {
        final first = Completer<void>();
        when(() => ds.write('/ws', initial)).thenAnswer((_) => first.future);
        service.scheduleMirror('/ws', initial);
        final flushing = service.flushPending();
        await untilCalled(() => ds.write('/ws', initial));
        service
          ..scheduleMirror('/ws', edited)
          ..workspaceChanged(null);
        first.completeError(Exception('gone'));
        expect(await flushing, isTrue);
        expect(await service.flushPending(), isTrue);
        expect(service.issue.value, isNull);
        verifyNever(() => ds.write('/ws', edited));
      },
    );

    test('choosing another folder preserves its first queued export', () async {
      when(() => ds.write('/old', initial)).thenThrow(Exception('gone'));
      service.scheduleMirror('/old', initial);
      expect(await service.flushPending(), isFalse);
      service
        ..scheduleMirror('/new', edited)
        ..workspaceChanged('/new');
      expect(await service.flushPending(), isTrue);
      verify(() => ds.write('/new', edited)).called(1);
      expect(service.issue.value, isNull);
    });
  });

  test('flushPending reports failure when the mirror write throws', () async {
    when(() => ds.write(any(), any())).thenThrow(Exception('read-only fs'));
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(seconds: 30),
    );
    addTearDown(service.dispose);

    service.scheduleMirror('/ws', const []);

    // The pending forest was consumed and dropped — disk is now stale, and
    // the caller must be told (git must not run over it).
    expect(await service.flushPending(), isFalse);
  });

  test('flushPending reports failure for a write that already failed in the '
      'background, before the flush was ever called', () async {
    when(() => ds.write(any(), any())).thenThrow(Exception('read-only fs'));
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 5),
    );
    addTearDown(service.dispose);

    service.scheduleMirror('/ws', const []);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(await service.flushPending(), isFalse);
  });

  test('flushPending reports success again after the write recovers', () async {
    when(() => ds.write(any(), any())).thenThrow(Exception('read-only fs'));
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(seconds: 30),
    );
    addTearDown(service.dispose);

    service.scheduleMirror('/ws', const []);
    expect(await service.flushPending(), isFalse);

    when(() => ds.write(any(), any())).thenAnswer((_) async {});
    service.scheduleMirror('/ws', const []);

    expect(await service.flushPending(), isTrue);
  });

  test('flushPending reports success when there is nothing to write', () async {
    final service = WorkspaceSyncService(ds);
    addTearDown(service.dispose);

    expect(await service.flushPending(), isTrue);
  });

  test('flushPending writes a pending mirror immediately', () async {
    final completer = Completer<void>();
    when(() => ds.write(any(), any())).thenAnswer((_) => completer.future);
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(seconds: 30), // would not fire on its own
    );
    addTearDown(service.dispose);

    service.scheduleMirror('/ws', const []);
    verifyNever(() => ds.write('/ws', any()));

    var resolved = false;
    final flush = service.flushPending();
    unawaited(flush.then((_) => resolved = true));

    // The write has been invoked (mocktail logs the call synchronously) but
    // must not have completed yet — flushPending must actually await it,
    // not just fire it off.
    await pumpEventQueue();
    expect(resolved, isFalse);
    verify(() => ds.write('/ws', any())).called(1);

    completer.complete();
    await flush;

    // The write must have landed *before* flushPending completes — this is
    // what lets a branch switch trust `git status`.
    expect(resolved, isTrue);
  });

  test('flushPending awaits a write already in flight from the debounce '
      'timer, not just a not-yet-started pending write', () async {
    final completer = Completer<void>();
    when(() => ds.write(any(), any())).thenAnswer((_) => completer.future);
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 5),
    );
    addTearDown(service.dispose);

    service.scheduleMirror('/ws', const []);
    // Let the debounce timer fire so the write moves from "pending" to
    // "in flight" (started, not yet complete) before flushPending runs.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    verify(() => ds.write('/ws', any())).called(1);

    var resolved = false;
    final flush = service.flushPending();
    unawaited(flush.then((_) => resolved = true));

    await pumpEventQueue();
    expect(resolved, isFalse);

    completer.complete();
    await flush;

    expect(resolved, isTrue);
  });

  test('flushPending is a no-op when nothing is pending', () async {
    final service = WorkspaceSyncService(ds);
    addTearDown(service.dispose);

    await service.flushPending();

    verifyNever(() => ds.write(any(), any()));
  });

  test('flushPending does not write twice when the timer also fires', () async {
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 5),
    );
    addTearDown(service.dispose);

    service.scheduleMirror('/ws', const []);
    await service.flushPending();
    await Future<void>.delayed(const Duration(milliseconds: 30));

    verify(() => ds.write('/ws', any())).called(1);
  });

  test('flushPending awaits a write started by an overlapping debounce cycle, '
      'even after the older write has already completed', () async {
    final completerA = Completer<void>();
    final completerB = Completer<void>();
    final completers = [completerA, completerB];
    when(() => ds.write(any(), any()))
        .thenAnswer((_) => completers.removeAt(0).future);
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 5),
    );
    addTearDown(service.dispose);

    // First debounce cycle: write A starts and stays in flight (its
    // completer is not resolved yet).
    service.scheduleMirror('/ws', const []);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    verify(() => ds.write('/ws', any())).called(1);

    // Second debounce cycle fires while A is still writing — this is the
    // overlap that used to drop the reference to A, then to B.
    service.scheduleMirror('/ws', const []);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // A finishes *before* flushPending is called. In the old buggy code
    // this is exactly what wiped the reference to the still-writing B:
    // A's completion unconditionally cleared the single `_inFlight`
    // field, even though `_inFlight` had already moved on to B.
    completerA.complete();
    await pumpEventQueue();

    var resolved = false;
    final flush = service.flushPending();
    unawaited(flush.then((_) => resolved = true));
    await pumpEventQueue();

    // B must still be outstanding, and flushPending must not have
    // resolved while it is — a branch switch right here must not be
    // allowed to proceed.
    expect(resolved, isFalse);

    completerB.complete();
    await flush;

    expect(resolved, isTrue);
  });

  test('flushPending drains a write chained onto the tail DURING its own '
      'await, not just the tail captured when it started', () async {
    // The A1 race: user edit arms the debounce → PULL calls flushPending →
    // W1 starts (slow) → a second edit's debounce fires mid-flush and
    // chains W2. The old single-await flushPending resolved after W1 only,
    // certifying the tree while W2 was still queued to write the pre-pull
    // forest over whatever git checked out.
    final completerA = Completer<void>();
    final completerB = Completer<void>();
    final completers = [completerA, completerB];
    var started = 0;
    final done = <int>[];
    when(() => ds.write(any(), any())).thenAnswer((_) {
      started++;
      final id = started;
      return completers.removeAt(0).future.then((_) => done.add(id));
    });
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 5),
    );
    addTearDown(service.dispose);

    // Arm the debounce, then flush: W1 starts and stays in flight.
    service.scheduleMirror('/ws', const []);
    var resolved = false;
    final flush = service.flushPending();
    unawaited(flush.then((_) => resolved = true));
    await pumpEventQueue();
    expect(started, 1);

    // Second edit lands while flushPending awaits W1; its debounce fires
    // (W1 is slower than the debounce) and chains W2 onto the tail.
    service.scheduleMirror('/ws', const []);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(started, 1, reason: 'W2 must be chained behind W1, not started');
    expect(resolved, isFalse);

    // W1 completes. This is exactly where the buggy flushPending resolved.
    completerA.complete();
    await pumpEventQueue();
    expect(started, 2, reason: 'W2 starts once W1 lands');
    expect(
      resolved,
      isFalse,
      reason: 'flushPending must also await the write chained mid-flush',
    );

    completerB.complete();
    await flush;
    expect(resolved, isTrue);
    expect(done, [1, 2], reason: 'both writes landed, in order');
    verify(() => ds.write('/ws', any())).called(2);
  });

  test('a chained write that reaches its turn while mirroring is suspended is '
      'dropped — no disk write, and flushPending is not poisoned', () async {
    final completerA = Completer<void>();
    var writes = 0;
    when(() => ds.write(any(), any())).thenAnswer((_) {
      writes++;
      return writes == 1 ? completerA.future : Future<void>.value();
    });
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 5),
    );
    addTearDown(service.dispose);

    // W1 starts and stays in flight; W2 chains behind it.
    service.scheduleMirror('/ws', const []);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(writes, 1);
    service.scheduleMirror('/ws', const []);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(writes, 1, reason: 'W2 queued behind W1, not started');

    // The git op suspends mirroring while W2 is still queued — the window
    // the schedule-time check in scheduleMirror cannot see. When W1 lands
    // and W2's turn comes, its forest predates the git op: it must be
    // dropped at execution time, never written.
    service.suspendMirroring();
    completerA.complete();
    await pumpEventQueue();
    expect(writes, 1, reason: 'the suspended W2 must not touch disk');
    verify(() => ds.write('/ws', any())).called(1);

    // Dropping a suspended write is not a failure: the tree belongs to
    // git now, so flushPending must still certify it.
    expect(await service.flushPending(), isTrue);
    expect(writes, 1);

    service.resumeMirroring();
  });

  test('overlapping writes are serialized, never run concurrently', () async {
    final completerA = Completer<void>();
    final callOrder = <String>[];
    var callCount = 0;
    when(() => ds.write(any(), any())).thenAnswer((_) {
      callCount++;
      if (callCount == 1) {
        callOrder.add('a-start');
        return completerA.future.then((_) => callOrder.add('a-done'));
      }
      callOrder.add('b-start');
      return Future<void>.value();
    });
    final service = WorkspaceSyncService(
      ds,
      debounce: const Duration(milliseconds: 5),
    );
    addTearDown(service.dispose);

    // First debounce cycle: write A starts and stays in flight.
    service.scheduleMirror('/ws', const []);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(callCount, 1);

    // Second debounce cycle fires while A is still writing. B must not
    // start yet — its write is chained after A's, not run alongside it.
    service.scheduleMirror('/ws', const []);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(callCount, 1, reason: "B started before A's write completed");

    completerA.complete();
    await pumpEventQueue();

    expect(callCount, 2);
    expect(callOrder, ['a-start', 'a-done', 'b-start']);

    await service.flushPending();
  });

  group('mirroring suspension', () {
    WorkspaceSyncService build() {
      final service = WorkspaceSyncService(
        ds,
        debounce: const Duration(milliseconds: 5),
      );
      addTearDown(service.dispose);
      return service;
    }

    test('finishing a disconnected scan cannot release a later scan', () async {
      const root = '/ws';
      final service = build();
      final first = Completer<List<CollectionNodeEntity>>();
      final second = Completer<List<CollectionNodeEntity>>();
      Future<void> scan() => service.withAutomaticReload(() async {
        await service.readForReload(root);
      });

      when(() => ds.read(root)).thenAnswer((_) => first.future);
      final old = scan();
      expect(service.isMirroringSuspended, isTrue);
      service
        ..workspaceChanged(null)
        ..workspaceChanged(root);
      expect(service.isMirroringSuspended, isFalse);
      when(() => ds.read(root)).thenAnswer((_) => second.future);
      final current = scan();
      first.complete(const []);
      await old;
      expect(service.issue.value, isNull);
      expect(service.isMirroringSuspended, isTrue);
      var changed = false;
      await expectLater(
        service.withGitTreeChange(root, () async => changed = true),
        throwsA(isA<GitException>()),
      );
      expect(changed, isFalse);
      service.scheduleMirror(root, const []);
      expect(service.issue.value, WorkspaceMirrorIssue.reload);
      second.complete(const []);
      await current;
      expect(service.isMirroringSuspended, isFalse);
      expect(service.isPaused(root), isTrue);
      verifyNever(() => ds.write(any(), any()));
    });

    test('scheduleMirror during suspension never writes — not even after '
        'resume (the forest it carried is stale by then)', () async {
      final service = build()
        ..suspendMirroring()
        ..scheduleMirror('/ws', const []);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      verifyNever(() => ds.write(any(), any()));

      service.resumeMirroring();
      // The dropped forest must not resurface: a debounce armed before a
      // branch switch would land on the *new* branch.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      verifyNever(() => ds.write(any(), any()));
    });

    test('a mirror already armed before suspension is cancelled', () async {
      final service = build()
        ..scheduleMirror('/ws', const [])
        ..suspendMirroring();

      await Future<void>.delayed(const Duration(milliseconds: 20));
      verifyNever(() => ds.write(any(), any()));

      service.resumeMirroring();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      verifyNever(() => ds.write(any(), any()));
    });

    test('mirroring works again after resume', () async {
      build()
        ..suspendMirroring()
        ..resumeMirroring()
        ..scheduleMirror('/ws', const []);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      verify(() => ds.write('/ws', any())).called(1);
    });

    test(
      'withMirroringSuspended resumes even when the action throws',
      () async {
        final service = build();

        await expectLater(
          service.withMirroringSuspended<void>(
            () async => throw StateError('boom'),
          ),
          throwsStateError,
        );

        service.scheduleMirror('/ws', const []);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        verify(() => ds.write('/ws', any())).called(1);
      },
    );

    test(
      'withMirroringSuspended suspends for the duration of the action',
      () async {
        final service = build();

        final result = await service.withMirroringSuspended(() async {
          service.scheduleMirror('/ws', const []);
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return 42;
        });

        expect(result, 42);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        verifyNever(() => ds.write(any(), any()));
      },
    );

    test('suspension nests — the outer resume is what re-enables it', () async {
      final service = build();

      await service.withMirroringSuspended(() async {
        await service.withMirroringSuspended(() async {});
        // The inner scope resumed, but the outer one still holds the gate.
        service.scheduleMirror('/ws', const []);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        verifyNever(() => ds.write(any(), any()));
      });

      service.scheduleMirror('/ws', const []);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      verify(() => ds.write('/ws', any())).called(1);
    });
  });

  group('a failed reload blocks mirroring for that root', () {
    WorkspaceSyncService build() {
      final service = WorkspaceSyncService(
        ds,
        debounce: const Duration(milliseconds: 5),
      );
      addTearDown(service.dispose);
      return service;
    }

    test('scheduleMirror never writes after a failed read — even once the '
        'debounce elapses (disk holds state Hive could not load)', () async {
      when(() => ds.read('/ws')).thenThrow(Exception('malformed req'));
      final service = build();

      await expectLater(service.read('/ws'), throwsException);
      expect(service.isReloadBlocked('/ws'), isTrue);

      // Mirroring the stale in-memory forest here would silently revert
      // the files git just changed on disk.
      service.scheduleMirror('/ws', const []);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      verifyNever(() => ds.write(any(), any()));
    });

    test('preview does not recover or write a paused workspace', () async {
      when(() => ds.read('/ws')).thenThrow(Exception('malformed req'));
      when(() => ds.inspect('/ws')).thenAnswer(
        (_) async =>
            const (forest: <CollectionNodeEntity>[], revision: 'fixed'),
      );
      final service = build();
      await expectLater(service.read('/ws'), throwsException);
      service.pauseWorkspace('/ws');
      expect((await service.inspect('/ws')).revision, 'fixed');
      expect(service.isReloadBlocked('/ws'), isTrue);
      expect(service.issue.value, WorkspaceMirrorIssue.reload);
      service.scheduleMirror('/ws', const []);
      expect(await service.flushPending(), isFalse);
      verifyNever(() => ds.write(any(), any()));
      service.acceptReload('/ws');
      expect(service.issue.value, isNull);
      expect(service.isReloadBlocked('/ws'), isFalse);
    });

    test(
      'a later successful read clears the block and mirroring resumes',
      () async {
        when(() => ds.read('/ws')).thenThrow(Exception('malformed req'));
        final service = build();
        await expectLater(service.read('/ws'), throwsException);
        expect(service.isReloadBlocked('/ws'), isTrue);

        when(() => ds.read('/ws')).thenAnswer((_) async => const []);
        await service.read('/ws');
        expect(service.isReloadBlocked('/ws'), isFalse);

        service.scheduleMirror('/ws', const []);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        verify(() => ds.write('/ws', any())).called(1);
      },
    );

    test('the block is root-scoped: a different root still mirrors', () async {
      when(() => ds.read('/ws')).thenThrow(Exception('malformed req'));
      final service = build();
      await expectLater(service.read('/ws'), throwsException);

      expect(service.isReloadBlocked('/other'), isFalse);
      service.scheduleMirror('/other', const []);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      verify(() => ds.write('/other', any())).called(1);
      verifyNever(() => ds.write('/ws', any()));
    });
  });
}
