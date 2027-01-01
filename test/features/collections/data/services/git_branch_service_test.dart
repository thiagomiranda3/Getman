import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/git/git_service.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/services/git_branch_service.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:mocktail/mocktail.dart';

class _MockGit extends Mock implements GitService;

class _MockDataSource extends Mock implements WorkspaceCollectionsDataSource;

void main() {
  const root = '/ws';
  const selected = StashInfo(index: 2, oid: 'target', message: 'WIP');
  late _MockGit git;
  late _MockDataSource ds;
  late WorkspaceSyncService sync;
  late GitBranchService service;

  setUpAll(() => registerFallbackValue(<CollectionNodeEntity>[]));

  setUp(() {
    git = _MockGit();
    ds = _MockDataSource();
    when(() => ds.write(any(), any())).thenAnswer((_) async {});
    sync = WorkspaceSyncService(ds, debounce: const Duration(seconds: 30));
    service = GitBranchService(git, sync);

    when(() => git.isAvailable()).thenAnswer((_) async => true);
    when(() => git.isRepo(root)).thenAnswer((_) async => true);
    when(() => git.currentBranch(root)).thenAnswer((_) async => 'main');
    when(() => git.branches(root)).thenAnswer((_) async => ['main', 'feat/x']);
    when(() => git.remoteNames(root))
        .thenAnswer((_) async => ['origin', 'team']);
    when(() => git.isRebaseInProgress(root)).thenAnswer((_) async => false);
    when(() => git.aheadBehind(root))
        .thenAnswer((_) async => const AheadBehind(ahead: 2, behind: 1));
    when(() => git.stashList(root)).thenAnswer(
      (_) async => const [
        StashEntry(index: 0, oid: 'first', message: 'WIP on main'),
      ],
    );
    when(() => git.status(root)).thenAnswer((_) async => const []);
    when(() => git.switchBranch(root, any())).thenAnswer((_) async {});
    when(() => git.createBranch(root, any())).thenAnswer((_) async {});
    when(() => git.stashPush(root, any())).thenAnswer((_) async {});
    when(() => git.stashPop(root, 2, expectedOid: 'target'))
        .thenAnswer((_) async {});
    when(() => git.stashDrop(root, 2, expectedOid: 'target'))
        .thenAnswer((_) async {});
    when(
      () => git.pull(
        root,
        authorName: any(named: 'authorName'),
        authorEmail: any(named: 'authorEmail'),
      ),
    ).thenAnswer((_) async => PullOutcome.clean);
    when(() => git.push(root, setUpstream: any(named: 'setUpstream')))
        .thenAnswer((_) async {});
    when(() => git.hasUpstream(root)).thenAnswer((_) async => true);
    when(() => git.addRemote(root, any(), any())).thenAnswer((_) async {});
  });

  // NB: not `tearDown(sync.dispose)` — a tear-off would read the late `sync`
  // at registration time, before `setUp` has assigned it.
  tearDown(() => sync.dispose());

  /// Proves that [invoke] does not start its git call until the pending mirror
  /// write has actually **landed** — not merely been invoked.
  ///
  /// A plain `verifyInOrder([ds.write, git.<op>])` is vacuous here: the mirror
  /// calls `dataSource.write` synchronously up to its first suspension, so
  /// mocktail records the call even if the service never awaits the flush.
  /// Gating the write on a completer and flipping `writeLanded` only when it
  /// *finishes* is what makes the assertion real (an `unawaited(flushPending)`
  /// regression turns these red).
  Future<void> expectGitWaitsForMirror({
    required void Function(void Function() onGitOp) stubGitOp,
    required Future<void> Function() invoke,
  }) async {
    final gate = Completer<void>();
    var writeLanded = false;
    var gitOpRan = false;
    var gitOpRanWhileWriting = false;

    when(() => ds.write(any(), any())).thenAnswer((_) async {
      await gate.future;
      writeLanded = true;
    });
    stubGitOp(() {
      gitOpRan = true;
      if (!writeLanded) gitOpRanWhileWriting = true;
    });

    sync.scheduleMirror(root, const []);
    final op = invoke();

    // Give the service every chance to run ahead of the write.
    await Future<void>.delayed(Duration.zero);
    gate.complete();
    await op;

    expect(writeLanded, isTrue, reason: 'the pending mirror never landed');
    expect(gitOpRan, isTrue, reason: 'the git op never ran');
    expect(
      gitOpRanWhileWriting,
      isFalse,
      reason: 'the git op ran before the mirror write landed on disk',
    );
  }

  /// Makes the pending mirror write fail, so the flush cannot certify that
  /// what is on disk matches Hive.
  void failTheMirrorWrite() {
    when(() => ds.write(any(), any())).thenThrow(Exception('read-only fs'));
    sync.scheduleMirror(root, const []);
  }

  test('a failed automatic fetch never retries interactively', () async {
    when(() => git.fetchInBackground(root))
        .thenAnswer((_) async => throw GitException('interaction required'));
    when(() => git.fetch(root)).thenAnswer((_) async {});
    sync.scheduleMirror(root, const []);

    await expectLater(
      service.fetchInBackground(root),
      throwsA(isA<GitException>()),
    );
    verify(() => git.fetchInBackground(root)).called(1);
    verifyNoMoreInteractions(git);

    await service.fetch(root);
    verify(() => git.fetch(root)).called(1);
    verifyNoMoreInteractions(git);
    verifyZeroInteractions(ds);
    expect(await sync.flushPending(), isTrue);
    verify(() => ds.write(root, const [])).called(1);
  });

  group('preview before connecting a workspace', () {
    test('inspects metadata once and leaves a pending mirror alone', () async {
      final BranchService gateway = service;
      sync.scheduleMirror(root, const []);
      final preview = await gateway.preview(root);
      expect(
        preview,
        const BranchStatus(
          isRepo: true,
          current: 'main',
          remoteNames: ['origin', 'team'],
          hasRemote: true,
        ),
      );
      expect(preview.remoteNames.clear, throwsUnsupportedError);
      verify(() => git.isAvailable()).called(1);
      verify(() => git.isRepo(root)).called(1);
      verify(() => git.currentBranch(root)).called(1);
      verify(() => git.remoteNames(root)).called(1);
      verify(() => git.isRebaseInProgress(root)).called(1);
      verifyNoMoreInteractions(git);
      verifyZeroInteractions(ds);
      expect(await sync.flushPending(), isTrue);
      verify(() => ds.write(root, const [])).called(1);
    });

    test('skips Git altogether when it is unavailable', () async {
      when(() => git.isAvailable()).thenAnswer((_) async => false);
      expect(await service.preview(root), BranchStatus.none);
      verify(() => git.isAvailable()).called(1);
      verifyNoMoreInteractions(git);
    });

    test('stops before reading metadata for a non-root folder', () async {
      when(() => git.isRepo(root)).thenAnswer((_) async => false);
      expect(await service.preview(root), BranchStatus.none);
      verify(() => git.isAvailable()).called(1);
      verify(() => git.isRepo(root)).called(1);
      verifyNoMoreInteractions(git);
    });

    test('a paused rebase is visible even on a detached HEAD', () async {
      when(() => git.currentBranch(root)).thenAnswer((_) async => null);
      when(() => git.isRebaseInProgress(root)).thenAnswer((_) async => true);
      when(() => git.remoteNames(root)).thenAnswer((_) async => const []);
      expect(
        await service.preview(root),
        const BranchStatus(isRepo: true, rebaseInProgress: true),
      );
    });

    test(
      'inspection errors cannot imply an empty workspace or leak details',
      () async {
        when(() => git.remoteNames(root))
            .thenThrow(StateError('private-value'));
        await expectLater(
          service.preview(root),
          throwsA(
            isA<GitException>().having(
              (e) => e.message,
              'safe message',
              isNot(contains('private-value')),
            ),
          ),
        );
        verifyZeroInteractions(ds);
      },
    );
  });

  test('status maps git state into BranchStatus', () async {
    final s = await service.status(root);

    expect(s.current, 'main');
    expect(s.branches, ['main', 'feat/x']);
    expect(s.ahead, 2);
    expect(s.behind, 1);
    expect(s.hasRemote, isTrue);
    expect(s.remoteNames, ['origin', 'team']);
    verify(() => git.remoteNames(root)).called(1);
    verifyNever(() => git.hasRemote(root));
    expect(s.isRepo, isTrue);
    expect(s.stashCount, 1);
    expect(s.stashes.single.oid, 'first');
    expect(s.stashes.single.message, 'WIP on main');
    expect(s.rebaseInProgress, isFalse);
  });

  test('the remote list participates in status equality and changes', () async {
    final before = await service.status(root);
    when(() => git.remoteNames(root)).thenAnswer((_) async => ['backup']);
    final renamed = await service.status(root);
    expect(renamed.hasRemote, isTrue);
    expect(renamed, isNot(before));
    when(() => git.remoteNames(root)).thenAnswer((_) async => const []);
    final removed = await service.status(root);
    expect(removed.hasRemote, isFalse);
    expect(removed.remoteNames, isEmpty);
  });

  test(
    'status maps isRebaseInProgress into BranchStatus.rebaseInProgress — the '
    'durable rebase-paused signal the branch chip renders even with a '
    'detached HEAD (current == null)',
    () async {
      when(() => git.isRebaseInProgress(root)).thenAnswer((_) async => true);
      // A paused rebase detaches HEAD: `git branch --show-current` is empty.
      when(() => git.currentBranch(root)).thenAnswer((_) async => null);

      final s = await service.status(root);

      expect(s.rebaseInProgress, isTrue);
      expect(s.current, isNull);
      expect(s.isRepo, isTrue);
    },
  );

  test('status on a non-repo reports isRepo false and no branch', () async {
    when(() => git.isRepo(root)).thenAnswer((_) async => false);

    final s = await service.status(root);

    expect(s.isRepo, isFalse);
    expect(s.current, isNull);
  });

  test('status returns none when git is unavailable', () async {
    when(() => git.isAvailable()).thenAnswer((_) async => false);

    expect(await service.status(root), BranchStatus.none);
    verifyNever(() => git.isRepo(root));
  });

  test('isDirty waits for the pending mirror to land before asking git', () {
    // The race: a mirror scheduled moments ago has not landed, so an unflushed
    // `git status` would wrongly report a clean tree.
    return expectGitWaitsForMirror(
      stubGitOp: (onGitOp) {
        when(() => git.status(root)).thenAnswer((_) async {
          onGitOp();
          return const [];
        });
      },
      invoke: () => service.isDirty(root),
    );
  });

  test('isDirty is true when git reports a workspace entry', () async {
    when(() => git.status(root)).thenAnswer(
      (_) async => const [
        GitStatusEntry(
          indexStatus: ' ',
          worktreeStatus: 'M',
          path: 'a.req.json',
        ),
      ],
    );

    expect(await service.isDirty(root), isTrue);
  });

  test('isDirty is true for a modified request nested in a folder', () async {
    when(() => git.status(root)).thenAnswer(
      (_) async => const [
        GitStatusEntry(
          indexStatus: ' ',
          worktreeStatus: 'M',
          path: 'folder/x.req.json',
        ),
      ],
    );

    expect(await service.isDirty(root), isTrue);
  });

  test('isDirty is false when git reports a clean tree', () async {
    expect(await service.isDirty(root), isFalse);
  });

  test('isDirty ignores non-workspace files — an untracked .DS_Store must not '
      'refuse a branch switch that Review then reports as empty', () async {
    when(() => git.status(root)).thenAnswer(
      (_) async => const [
        GitStatusEntry(
          indexStatus: '?',
          worktreeStatus: '?',
          path: '.DS_Store',
        ),
      ],
    );

    expect(await service.isDirty(root), isFalse);
  });

  test('switchTo delegates to git', () async {
    await service.switchTo(root, 'feat/x');
    verify(() => git.switchBranch(root, 'feat/x')).called(1);
  });

  test('switchTo waits for the pending mirror to land first', () {
    return expectGitWaitsForMirror(
      stubGitOp: (onGitOp) {
        when(() => git.switchBranch(root, any()))
            .thenAnswer((_) async => onGitOp());
      },
      invoke: () => service.switchTo(root, 'feat/x'),
    );
  });

  test('create waits for the pending mirror to land first', () {
    return expectGitWaitsForMirror(
      stubGitOp: (onGitOp) {
        when(() => git.createBranch(root, any()))
            .thenAnswer((_) async => onGitOp());
      },
      invoke: () => service.create(root, 'feat/y'),
    );
  });

  test('pull waits for the pending mirror to land first', () {
    return expectGitWaitsForMirror(
      stubGitOp: (onGitOp) {
        when(
          () => git.pull(
            root,
            authorName: any(named: 'authorName'),
            authorEmail: any(named: 'authorEmail'),
          ),
        ).thenAnswer((_) async {
          onGitOp();
          return PullOutcome.clean;
        });
      },
      invoke: () => service.pull(root),
    );
  });

  test('push waits for the pending mirror to land first', () {
    return expectGitWaitsForMirror(
      stubGitOp: (onGitOp) {
        when(() => git.push(root, setUpstream: any(named: 'setUpstream')))
            .thenAnswer((_) async => onGitOp());
      },
      invoke: () => service.push(root),
    );
  });

  test('push sets upstream only when the branch has none', () async {
    when(() => git.hasUpstream(root)).thenAnswer((_) async => false);
    await service.push(root);
    verify(() => git.push(root, setUpstream: true)).called(1);

    when(() => git.hasUpstream(root)).thenAnswer((_) async => true);
    await service.push(root);
    verify(() => git.push(root, setUpstream: false)).called(1);
  });

  test('stash waits for the pending mirror to land first', () {
    return expectGitWaitsForMirror(
      stubGitOp: (onGitOp) {
        when(() => git.stashPush(root, any()))
            .thenAnswer((_) async => onGitOp());
      },
      invoke: () => service.stash(root, 'wip'),
    );
  });

  test('popStash waits for the pending mirror to land first', () {
    return expectGitWaitsForMirror(
      stubGitOp: (onGitOp) {
        when(() => git.stashPop(root, 2, expectedOid: 'target'))
            .thenAnswer((_) async => onGitOp());
      },
      invoke: () => service.popStash(root, selected, expectedBranch: 'main'),
    );
  });

  for (final rebase in [false, true]) {
    test('POP rechecks the branch after the mirror, rebase=$rebase', () async {
      final gate = Completer<void>();
      when(() => ds.write(any(), any())).thenAnswer((_) => gate.future);
      sync.scheduleMirror(root, const []);
      final pop = service.popStash(root, selected, expectedBranch: 'main');
      await Future<void>.delayed(Duration.zero);
      verify(() => ds.write(any(), any())).called(1);
      when(() => git.currentBranch(root))
          .thenAnswer((_) async => rebase ? 'main' : 'other');
      when(() => git.isRebaseInProgress(root)).thenAnswer((_) async => rebase);
      gate.complete();
      await expectLater(pop, throwsA(isA<StashChangedException>()));
      verifyNever(() => git.stashPop(root, 2, expectedOid: 'target'));
      expect(sync.isMirroringSuspended, isFalse);
    });
  }

  test('dropStash delegates to git', () async {
    await service.dropStash(root, selected);
    verify(() => git.stashDrop(root, 2, expectedOid: 'target')).called(1);
  });

  test('dropStash does not flush: it never touches the tree', () async {
    sync.scheduleMirror(root, const []);

    await service.dropStash(root, selected);

    verifyNever(() => ds.write(any(), any()));
    verify(() => git.stashDrop(root, 2, expectedOid: 'target')).called(1);
  });

  test('addRemote delegates to git', () async {
    await service.addRemote(root, 'origin', 'https://example.invalid/x.git');
    verify(() => git.addRemote(root, 'origin', 'https://example.invalid/x.git'))
        .called(1);
  });

  test('addRemote does not flush: it never touches the tree', () async {
    sync.scheduleMirror(root, const []);

    await service.addRemote(root, 'origin', 'https://example.invalid/x.git');

    verifyNever(() => ds.write(any(), any()));
    verify(() => git.addRemote(root, 'origin', any())).called(1);
  });

  group(
    'a failed mirror write aborts the op (never git over a stale tree)',
    () {
      test('switchTo throws and never switches the branch', () async {
        failTheMirrorWrite();

        await expectLater(
          service.switchTo(root, 'feat/x'),
          throwsA(isA<GitException>()),
        );
        verifyNever(() => git.switchBranch(root, any()));
      });

      test('pull throws and never pulls', () async {
        failTheMirrorWrite();

        await expectLater(service.pull(root), throwsA(isA<GitException>()));
        verifyNever(
          () => git.pull(
            root,
            authorName: any(named: 'authorName'),
            authorEmail: any(named: 'authorEmail'),
          ),
        );
      });

      test('isDirty throws and never asks git', () async {
        failTheMirrorWrite();

        await expectLater(service.isDirty(root), throwsA(isA<GitException>()));
        verifyNever(() => git.status(root));
      });

      test('stash throws and never stashes', () async {
        failTheMirrorWrite();

        await expectLater(
          service.stash(root, 'wip'),
          throwsA(isA<GitException>()),
        );
        verifyNever(() => git.stashPush(root, any()));
      });

      test('a later successful mirror clears the failure', () async {
        failTheMirrorWrite();
        await expectLater(
          service.switchTo(root, 'feat/x'),
          throwsA(isA<GitException>()),
        );

        when(() => ds.write(any(), any())).thenAnswer((_) async {});
        sync.scheduleMirror(root, const []);

        await service.switchTo(root, 'feat/x');
        verify(() => git.switchBranch(root, 'feat/x')).called(1);
      });
    },
  );

  test('no checkout starts during a suspended folder read', () async {
    when(() => git.switchBranch(root, any())).thenAnswer((_) async {});
    await sync.withMirroringSuspended(() async {
      await expectLater(
        service.switchTo(root, 'feat/x'),
        throwsA(isA<GitException>()),
      );
      verifyNever(() => git.switchBranch(root, any()));
      expect(sync.isMirroringSuspended, isTrue);
    });
    await service.switchTo(root, 'feat/x');
    verify(() => git.switchBranch(root, 'feat/x')).called(1);
  });

  group('mirroring is suspended while git mutates the working tree', () {
    // The flush closes the race from one side (a write armed *before* the op);
    // the suspension closes it from the other (an edit made *during* the op,
    // whose debounce would otherwise fire after the checkout and write the old
    // branch's tree onto the new one).
    final ops =
        <String, (void Function(void Function()), Future<void> Function())>{
          'switchTo': (
            (onOp) =>
                when(() => git.switchBranch(root, any()))
                    .thenAnswer((_) async => onOp()),
            () => service.switchTo(root, 'feat/x'),
          ),
          'pull': (
            (onOp) =>
                when(
                  () => git.pull(
                    root,
                    authorName: any(named: 'authorName'),
                    authorEmail: any(named: 'authorEmail'),
                  ),
                ).thenAnswer((_) async {
                  onOp();
                  return PullOutcome.clean;
                }),
            () => service.pull(root),
          ),
          'stash': (
            (onOp) =>
                when(() => git.stashPush(root, any()))
                    .thenAnswer((_) async => onOp()),
            () => service.stash(root, 'wip'),
          ),
          'popStash': (
            (onOp) =>
                when(() => git.stashPop(root, 2, expectedOid: 'target'))
                    .thenAnswer((_) async => onOp()),
            () => service.popStash(root, selected, expectedBranch: 'main'),
          ),
        };

    for (final entry in ops.entries) {
      test('${entry.key}: an edit made mid-op is never mirrored', () async {
        final (stubGitOp, invoke) = entry.value;
        // The user edits a request while git is rewriting the tree.
        stubGitOp(() => sync.scheduleMirror(root, const []));

        await invoke();

        // Neither copy is safe to overwrite until the user reviews the
        // folder. A later change must not silently overwrite the new tree.
        expect(sync.isPaused(root), isTrue);
        sync.scheduleMirror(root, const [
          CollectionNodeEntity(id: 'x', name: 'New'),
        ]);
        expect(await sync.flushPending(), isFalse);
        verifyNever(() => ds.write(any(), any()));
      });
    }

    test(
      'a previous connection cannot pause a new visit to the same path',
      () async {
        when(() => git.switchBranch(root, any())).thenAnswer((_) async {
          sync
            ..workspaceChanged(null)
            ..workspaceChanged(root)
            ..scheduleMirror(root, const []);
        });
        await service.switchTo(root, 'feat/x');
        expect(sync.isPaused(root), isFalse);
      },
    );

    test('create: an edit made mid-op IS still mirrored', () async {
      // The inverse of the cases above, and deliberately so: `git switch -c`
      // creates a branch at HEAD without rewriting the working tree, so no
      // reload follows a create. Suspending would DROP the edit from the
      // mirror — it would survive in Hive while disk silently diverged, and
      // the next switch would reload over it. So create must not suspend.
      when(() => git.createBranch(root, any())).thenAnswer((_) async {
        // The user edits a request while the branch is being created.
        sync.scheduleMirror(root, const []);
      });

      await service.create(root, 'feat/y');

      // Still armed: it survives to the next flush and reaches disk.
      await sync.flushPending();
      verify(() => ds.write(root, any())).called(1);
    });

    test(
      'the pre-op flush still writes — suspension starts after it',
      () async {
        sync.scheduleMirror(root, const []);

        await service.switchTo(root, 'feat/x');

        verify(() => ds.write(root, any())).called(1);
        verify(() => git.switchBranch(root, 'feat/x')).called(1);
      },
    );

    test('a throwing op still resumes mirroring', () async {
      when(() => git.switchBranch(root, any()))
          .thenThrow(GitException('checkout failed'));

      await expectLater(
        service.switchTo(root, 'feat/x'),
        throwsA(isA<GitException>()),
      );

      sync.scheduleMirror(root, const []);
      await sync.flushPending();
      verify(() => ds.write(root, any())).called(1);
    });
  });
}
