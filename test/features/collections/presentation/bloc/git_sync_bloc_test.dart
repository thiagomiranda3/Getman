import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/git/git_service.dart';
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_state.dart';
import 'package:mocktail/mocktail.dart';

class _MockService extends Mock implements BranchService;

void main() {
  const root = '/ws';
  late _MockService service;
  late Completer<PullOutcome> pullGate;
  late Completer<void> fetchGate;
  late Completer<BranchStatus> statusGate;

  const selected = StashInfo(index: 0, oid: 'a', message: 'wip');
  const status = BranchStatus(
    isRepo: true,
    current: 'main',
    branches: ['main', 'feat/x'],
    ahead: 2,
    hasRemote: true,
    stashes: [selected],
  );

  // The workspace mirror could not be flushed to disk: every working-tree op
  // on BranchService throws this instead of running git over a stale tree.
  GitException flushFailure() => GitException(
    'Could not write the workspace to disk — aborting so git does not run '
    'over a stale tree. Check the workspace folder is writable.',
  );

  setUpAll(() => registerFallbackValue(selected));

  setUp(() {
    service = _MockService();
    when(() => service.status(root)).thenAnswer((_) async => status);
    when(() => service.isDirty(root)).thenAnswer((_) async => false);
    when(() => service.switchTo(root, any())).thenAnswer((_) async {});
    when(() => service.create(root, any())).thenAnswer((_) async {});
    when(
      () => service.pull(
        root,
        authorName: any(named: 'authorName'),
        authorEmail: any(named: 'authorEmail'),
      ),
    ).thenAnswer((_) async => PullOutcome.clean);
    when(() => service.push(root)).thenAnswer((_) async {});
    when(() => service.stash(root, any())).thenAnswer((_) async {});
    when(
      () => service.popStash(
        root,
        any(),
        expectedBranch: any(named: 'expectedBranch'),
      ),
    ).thenAnswer((_) async {});
    when(() => service.dropStash(root, any())).thenAnswer((_) async {});
    when(() => service.fetch(root)).thenAnswer((_) async {});
    when(() => service.fetchInBackground(root)).thenAnswer((_) async {});
    when(() => service.addRemote(root, any(), any())).thenAnswer((_) async {});
  });

  blocTest<GitSyncBloc, GitSyncState>(
    'LoadBranchStatus → ready with the branch status',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const LoadBranchStatus(root)),
    verify: (b) {
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.branch.current, 'main');
      expect(b.state.branch.ahead, 2);
      expect(b.state.branch.stashCount, 1);
      expect(b.state.reloadToken, 0);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'LoadBranchStatus surfaces a status failure as error',
    build: () {
      when(() => service.status(root)).thenThrow(GitException('git missing'));
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const LoadBranchStatus(root)),
    verify: (b) {
      expect(b.state.status, GitSyncStatus.error);
      expect(b.state.errorMessage, contains('git missing'));
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'SwitchBranch on a clean tree switches and bumps reloadToken',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const SwitchBranch(root, 'feat/x')),
    verify: (b) {
      verify(() => service.switchTo(root, 'feat/x')).called(1);
      expect(b.state.reloadToken, 1);
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.errorMessage, isNull);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'SwitchBranch on a dirty tree is refused without touching git',
    build: () {
      when(() => service.isDirty(root)).thenAnswer((_) async => true);
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const SwitchBranch(root, 'feat/x')),
    verify: (b) {
      verifyNever(() => service.switchTo(root, any()));
      expect(b.state.status, GitSyncStatus.error);
      expect(b.state.errorMessage, contains('uncommitted changes'));
      expect(b.state.reloadToken, 0); // nothing changed on disk
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'SwitchBranch surfaces a failed mirror flush from isDirty',
    build: () {
      when(() => service.isDirty(root)).thenThrow(flushFailure());
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const SwitchBranch(root, 'feat/x')),
    verify: (b) {
      verifyNever(() => service.switchTo(root, any()));
      expect(b.state.status, GitSyncStatus.error);
      expect(b.state.errorMessage, contains('writable'));
      expect(b.state.reloadToken, 0);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'SwitchBranch surfaces a failed mirror flush from switchTo',
    build: () {
      when(() => service.switchTo(root, any())).thenThrow(flushFailure());
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const SwitchBranch(root, 'feat/x')),
    verify: (b) {
      expect(b.state.status, GitSyncStatus.error);
      expect(b.state.errorMessage, contains('writable'));
      expect(b.state.reloadToken, 0);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'PullChanges surfaces the git error and does not bump reloadToken',
    build: () {
      when(
        () => service.pull(
          root,
          authorName: any(named: 'authorName'),
          authorEmail: any(named: 'authorEmail'),
        ),
      ).thenThrow(Exception('CONFLICT in a.json'));
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const PullChanges(root)),
    verify: (b) {
      expect(b.state.status, GitSyncStatus.error);
      expect(b.state.errorMessage, contains('CONFLICT'));
      expect(b.state.reloadToken, 0);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'PullChanges surfaces a failed mirror flush',
    build: () {
      when(
        () => service.pull(
          root,
          authorName: any(named: 'authorName'),
          authorEmail: any(named: 'authorEmail'),
        ),
      ).thenThrow(flushFailure());
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const PullChanges(root)),
    verify: (b) {
      expect(b.state.status, GitSyncStatus.error);
      expect(b.state.errorMessage, contains('writable'));
      expect(b.state.reloadToken, 0);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'PullChanges success bumps reloadToken',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const PullChanges(root)),
    verify: (b) => expect(b.state.reloadToken, 1),
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'PullChanges with a conflicted autostash reloads AND surfaces where the '
    'local edits went (the stash)',
    build: () {
      when(
        () => service.pull(
          root,
          authorName: any(named: 'authorName'),
          authorEmail: any(named: 'authorEmail'),
        ),
      ).thenAnswer((_) async => PullOutcome.cleanEditsStashed);
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const PullChanges(root)),
    verify: (b) {
      expect(
        b.state.reloadToken,
        1,
        reason: 'the tree IS the clean pulled state — it must reload',
      );
      expect(b.state.conflictToken, 0);
      expect(b.state.errorMessage, contains('stash'));
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'PullChanges conflicted bumps conflictToken, not reloadToken, and still '
    'lands on a terminal ready state',
    build: () {
      when(
        () => service.pull(
          root,
          authorName: any(named: 'authorName'),
          authorEmail: any(named: 'authorEmail'),
        ),
      ).thenAnswer((_) async => PullOutcome.conflicted);
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const PullChanges(root)),
    verify: (b) {
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.conflictToken, 1);
      expect(b.state.reloadToken, 0);
      expect(b.state.errorMessage, isNull);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'FetchRemote(silent: true) swallows a failure — no error state',
    build: () {
      when(() => service.fetchInBackground(root))
          .thenThrow(Exception('offline'));
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const FetchRemote(root, silent: true)),
    verify: (b) {
      verify(() => service.fetchInBackground(root)).called(1);
      verifyNever(() => service.fetch(any()));
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.errorMessage, isNull);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'FetchRemote(silent: false) surfaces a failure as error',
    build: () {
      when(() => service.fetch(root)).thenThrow(Exception('auth required'));
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const FetchRemote(root)),
    verify: (b) {
      expect(b.state.status, GitSyncStatus.error);
      expect(b.state.errorMessage, contains('auth required'));
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'FetchRemote success refreshes the branch status',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const FetchRemote(root)),
    verify: (b) {
      verify(() => service.fetch(root)).called(1);
      verifyNever(() => service.fetchInBackground(any()));
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.branch.current, 'main');
    },
  );

  // FIX C2: a conflicted pull only bumps conflictToken, never reloadToken —
  // BranchSyncListener reloads solely on reloadToken, so without this event
  // the resolved files sit on disk while the app's Hive tree stays pre-pull.
  blocTest<GitSyncBloc, GitSyncState>(
    'ConflictsResolved bumps reloadToken and reaches a terminal ready state',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const ConflictsResolved(root)),
    verify: (b) {
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.reloadToken, 1);
      expect(b.state.branch.current, 'main');
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'ConflictsResolved dispatched while busy is NOT dropped — it is the '
    'only signal to reload the merged tree, and a busy auto-fetch must not '
    'swallow it (the next mirror would revert the merge on disk)',
    build: () {
      pullGate = Completer<PullOutcome>();
      when(
        () => service.pull(
          root,
          authorName: any(named: 'authorName'),
          authorEmail: any(named: 'authorEmail'),
        ),
      ).thenAnswer((_) => pullGate.future);
      return GitSyncBloc(service: service);
    },
    act: (b) async {
      b.add(const PullChanges(root));
      await Future<void>.delayed(Duration.zero);
      b.add(const ConflictsResolved(root)); // bloc is busy — must still land
      pullGate.complete(PullOutcome.conflicted);
      await Future<void>.delayed(Duration.zero);
    },
    verify: (b) {
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.conflictToken, 1);
      expect(b.state.reloadToken, 1, reason: 'the resolve reload must land');
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'ConflictsResolved landing while a fetch is in flight bumps reloadToken '
    'but keeps `busy` — a terminal ready here would re-enable the UI while '
    "the fetch's git subprocess is still running, defeating _dropWhileBusy",
    build: () {
      fetchGate = Completer<void>();
      when(() => service.fetchInBackground(root))
          .thenAnswer((_) => fetchGate.future);
      return GitSyncBloc(service: service);
    },
    act: (b) async {
      b.add(const FetchRemote(root, silent: true));
      await Future<void>.delayed(Duration.zero);
      b.add(const ConflictsResolved(root)); // fetch is mid-flight
      await Future<void>.delayed(Duration.zero);
      // The reload signal landed, but the busy guard must still hold: a
      // `ready` now would let a third op (e.g. a branch switch) run git
      // concurrently with the in-flight fetch (.git lock contention).
      expect(b.state.reloadToken, 1);
      expect(b.state.status, GitSyncStatus.busy);
      fetchGate.complete();
      await Future<void>.delayed(Duration.zero);
    },
    verify: (b) {
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.reloadToken, 1);
    },
    // The full emission trace proves no intermediate `ready` slipped in
    // between the resolve and the fetch's own terminal state.
    expect: () => [
      const GitSyncState(
        root: root,
        background: true,
        status: GitSyncStatus.busy,
      ),
      const GitSyncState(
        root: root,
        background: true,
        status: GitSyncStatus.busy,
        reloadToken: 1,
      ),
      const GitSyncState(
        root: root,
        status: GitSyncStatus.ready,
        branch: status,
        reloadToken: 1,
      ),
    ],
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'ConflictsResolved landing while a status load is in flight bumps '
    'reloadToken but keeps `loading` — same guard as busy',
    build: () {
      statusGate = Completer<BranchStatus>();
      when(() => service.status(root)).thenAnswer((_) => statusGate.future);
      return GitSyncBloc(service: service);
    },
    act: (b) async {
      b.add(const LoadBranchStatus(root));
      await Future<void>.delayed(Duration.zero);
      b.add(const ConflictsResolved(root)); // load is mid-flight
      await Future<void>.delayed(Duration.zero);
      expect(b.state.reloadToken, 1);
      expect(b.state.status, GitSyncStatus.loading);
      statusGate.complete(status);
      await Future<void>.delayed(Duration.zero);
    },
    verify: (b) {
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.reloadToken, 1);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'PushChanges does not bump reloadToken (disk is unchanged)',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const PushChanges(root)),
    verify: (b) {
      verify(() => service.push(root)).called(1);
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.reloadToken, 0);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'PushChanges with addRemoteUrl adds origin before pushing',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const PushChanges(root, addRemoteUrl: 'u')),
    verify: (b) {
      verifyInOrder([
        () => service.addRemote(root, 'origin', 'u'),
        () => service.push(root),
      ]);
      expect(b.state.status, GitSyncStatus.ready);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'PushChanges without addRemoteUrl never calls addRemote',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const PushChanges(root)),
    verify: (b) {
      verifyNever(() => service.addRemote(root, any(), any()));
      verify(() => service.push(root)).called(1);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'PullChanges with addRemoteUrl adds origin before pulling',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const PullChanges(root, addRemoteUrl: 'u')),
    verify: (b) {
      verifyInOrder([
        () => service.addRemote(root, 'origin', 'u'),
        () => service.pull(
          root,
          authorName: any(named: 'authorName'),
          authorEmail: any(named: 'authorEmail'),
        ),
      ]);
      expect(b.state.status, GitSyncStatus.ready);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'PullChanges without addRemoteUrl never calls addRemote',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const PullChanges(root)),
    verify: (b) {
      verifyNever(() => service.addRemote(root, any(), any()));
      verify(
        () => service.pull(
          root,
          authorName: any(named: 'authorName'),
          authorEmail: any(named: 'authorEmail'),
        ),
      ).called(1);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'FetchRemote with addRemoteUrl adds origin before fetching',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const FetchRemote(root, addRemoteUrl: 'u')),
    verify: (b) {
      verifyInOrder([
        () => service.addRemote(root, 'origin', 'u'),
        () => service.fetch(root),
      ]);
      expect(b.state.status, GitSyncStatus.ready);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'PushChanges surfaces a failed mirror flush',
    build: () {
      when(() => service.push(root)).thenThrow(flushFailure());
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const PushChanges(root)),
    verify: (b) {
      expect(b.state.status, GitSyncStatus.error);
      expect(b.state.errorMessage, contains('writable'));
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'StashChanges stashes and bumps reloadToken',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const StashChanges(root, 'wip')),
    verify: (b) {
      verify(() => service.stash(root, 'wip')).called(1);
      expect(b.state.reloadToken, 1);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'StashChanges surfaces a failed mirror flush',
    build: () {
      when(() => service.stash(root, any())).thenThrow(flushFailure());
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const StashChanges(root, 'wip')),
    verify: (b) {
      expect(b.state.status, GitSyncStatus.error);
      expect(b.state.errorMessage, contains('writable'));
      expect(b.state.reloadToken, 0);
    },
  );

  _testStashSelection(root, status);

  blocTest<GitSyncBloc, GitSyncState>(
    'a POP from a previous branch does not apply to a fresh view of the stash',
    build: () => GitSyncBloc(service: service),
    seed: () => const GitSyncState(status: GitSyncStatus.ready, branch: status),
    act: (b) => b.add(const PopStash(root, selected, expectedBranch: 'old')),
    verify: (b) {
      verifyNever(
        () => service.popStash(
          root,
          any(),
          expectedBranch: any(named: 'expectedBranch'),
        ),
      );
      expect(b.state.status, GitSyncStatus.stashChanged);
      expect(b.state.reloadToken, 0);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'PopStash pops and bumps reloadToken',
    build: () => GitSyncBloc(service: service),
    seed: () => const GitSyncState(status: GitSyncStatus.ready, branch: status),
    act: (b) => b.add(const PopStash(root, selected, expectedBranch: 'main')),
    verify: (b) {
      verify(() => service.popStash(root, selected, expectedBranch: 'main'))
          .called(1);
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.reloadToken, 1);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'PopStash surfaces a failed mirror flush',
    build: () {
      when(
        () => service.popStash(
          root,
          any(),
          expectedBranch: any(named: 'expectedBranch'),
        ),
      ).thenThrow(flushFailure());
      return GitSyncBloc(service: service);
    },
    seed: () => const GitSyncState(status: GitSyncStatus.ready, branch: status),
    act: (b) => b.add(const PopStash(root, selected, expectedBranch: 'main')),
    verify: (b) {
      expect(b.state.status, GitSyncStatus.error);
      expect(b.state.errorMessage, contains('writable'));
      expect(b.state.reloadToken, 0);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'DropStash drops without bumping reloadToken',
    build: () => GitSyncBloc(service: service),
    seed: () => const GitSyncState(status: GitSyncStatus.ready, branch: status),
    act: (b) => b.add(const DropStash(root, selected)),
    verify: (b) {
      verify(() => service.dropStash(root, selected)).called(1);
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.reloadToken, 0);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'DropStash surfaces the git error',
    build: () {
      when(() => service.dropStash(root, any()))
          .thenThrow(GitException('no stash entries'));
      return GitSyncBloc(service: service);
    },
    seed: () => const GitSyncState(status: GitSyncStatus.ready, branch: status),
    act: (b) => b.add(const DropStash(root, selected)),
    verify: (b) {
      expect(b.state.status, GitSyncStatus.error);
      expect(b.state.errorMessage, contains('no stash entries'));
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'CreateBranch creates and reloads status',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const CreateBranch(root, 'feat/y')),
    verify: (b) {
      verify(() => service.create(root, 'feat/y')).called(1);
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.reloadToken, 0);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'CreateBranch surfaces a failed mirror flush',
    build: () {
      when(() => service.create(root, any())).thenThrow(flushFailure());
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const CreateBranch(root, 'feat/y')),
    verify: (b) {
      expect(b.state.status, GitSyncStatus.error);
      expect(b.state.errorMessage, contains('writable'));
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'a later success clears the stale error message',
    build: () {
      when(
        () => service.pull(
          root,
          authorName: any(named: 'authorName'),
          authorEmail: any(named: 'authorEmail'),
        ),
      ).thenThrow(GitException('boom'));
      return GitSyncBloc(service: service);
    },
    act: (b) async {
      b.add(const PullChanges(root));
      await Future<void>.delayed(Duration.zero);
      b.add(const LoadBranchStatus(root));
    },
    verify: (b) {
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.errorMessage, isNull);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'an operation goes through a busy state',
    build: () => GitSyncBloc(service: service),
    act: (b) => b.add(const PullChanges(root)),
    verify: (b) => expect(b.state.isBusy, isFalse),
    expect: () => [
      const GitSyncState(root: root, status: GitSyncStatus.busy),
      // The disk changed: the token is bumped before the status() read, so a
      // failing read cannot swallow the reload.
      const GitSyncState(
        root: root,
        status: GitSyncStatus.busy,
        reloadToken: 1,
      ),
      const GitSyncState(
        root: root,
        status: GitSyncStatus.ready,
        branch: status,
        reloadToken: 1,
      ),
    ],
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'a successful switch whose status() read fails still bumps reloadToken',
    build: () {
      when(() => service.status(root)).thenThrow(GitException('index.lock'));
      return GitSyncBloc(service: service);
    },
    act: (b) => b.add(const SwitchBranch(root, 'feat/x')),
    verify: (b) {
      verify(() => service.switchTo(root, 'feat/x')).called(1);
      // The branch really did change on disk — the tree must still reload.
      expect(b.state.status, GitSyncStatus.error);
      expect(b.state.errorMessage, contains('index.lock'));
      expect(b.state.reloadToken, 1);
    },
  );

  blocTest<GitSyncBloc, GitSyncState>(
    'an event dispatched while an op is in flight is dropped',
    build: () {
      pullGate = Completer<PullOutcome>();
      when(
        () => service.pull(
          root,
          authorName: any(named: 'authorName'),
          authorEmail: any(named: 'authorEmail'),
        ),
      ).thenAnswer((_) => pullGate.future);
      return GitSyncBloc(service: service);
    },
    act: (b) async {
      b.add(const PullChanges(root));
      await Future<void>.delayed(Duration.zero);
      b.add(const SwitchBranch(root, 'feat/x')); // dropped: bloc is busy
      await Future<void>.delayed(Duration.zero);
      pullGate.complete(PullOutcome.clean);
      await Future<void>.delayed(Duration.zero);
    },
    verify: (b) {
      verifyNever(() => service.isDirty(root));
      verifyNever(() => service.switchTo(root, any()));
      expect(b.state.status, GitSyncStatus.ready);
      expect(b.state.reloadToken, 1); // only the pull bumped
    },
    expect: () => [
      const GitSyncState(root: root, status: GitSyncStatus.busy),
      const GitSyncState(
        root: root,
        status: GitSyncStatus.busy,
        reloadToken: 1,
      ),
      const GitSyncState(
        root: root,
        status: GitSyncStatus.ready,
        branch: status,
        reloadToken: 1,
      ),
    ],
  );

  group('workspace changes', () {
    const other = '/other';
    const otherStatus = BranchStatus(isRepo: true, current: 'new');
    late GitSyncBloc git;
    Future<void> flush() => Future<void>.delayed(Duration.zero);

    setUp(() {
      when(() => service.status(other)).thenAnswer((_) async => otherStatus);
      git = GitSyncBloc(service: service)..add(const GitWorkspaceChanged(root));
      addTearDown(git.close);
    });

    test(
      'a late failure cannot clear the next busy guard or show an error',
      () async {
        final old = Completer<void>();
        final current = Completer<void>();
        when(() => service.push(root)).thenAnswer((_) => old.future);
        when(() => service.push(other)).thenAnswer((_) => current.future);
        git.add(const PushChanges(root));
        await flush();
        git
          ..add(const GitWorkspaceChanged(other))
          ..add(const PushChanges(other));
        await flush();
        old.completeError(GitException('offline'));
        await flush();
        expect(git.state.root, other);
        expect(git.state.isBusy, isTrue);
        expect(git.state.errorMessage, isNull);
        current.complete();
        await flush();
        expect(git.state.branch, otherStatus);
        expect(git.state.isBusy, isFalse);
        verifyNever(() => service.status(root));
      },
    );

    test('a folder change during isDirty suppresses the checkout', () async {
      final gate = Completer<bool>();
      when(() => service.isDirty(root)).thenAnswer((_) => gate.future);
      git.add(const SwitchBranch(root, 'next'));
      await flush();
      git.add(const GitWorkspaceChanged(other));
      await flush();
      gate.complete(false);
      await flush();
      verifyNever(() => service.switchTo(any(), any()));
      expect(git.state.reloadToken, 0);
    });

    test('a disconnect while adding origin stops a subsequent push', () async {
      final gate = Completer<void>();
      when(() => service.addRemote(root, 'origin', 'url'))
          .thenAnswer((_) => gate.future);
      git.add(const PushChanges(root, addRemoteUrl: 'url'));
      await flush();
      verify(() => service.addRemote(root, 'origin', 'url')).called(1);
      git.add(const GitWorkspaceChanged(null));
      await flush();
      gate.complete();
      await flush();
      git
        ..add(const PushChanges(root))
        ..add(const LoadBranchStatus(root))
        ..add(const ConflictsResolved(root));
      await flush();
      verifyNever(() => service.push(any()));
      verifyNever(() => service.status(any()));
      expect(git.state.reloadToken, 0);
      expect(git.state.root, isNull);
    });

    test('reconnect waits for the old command and forgets the queue', () async {
      final gate = Completer<void>();
      when(() => service.fetchInBackground(root))
          .thenAnswer((_) => gate.future);
      git.add(const FetchRemote(root, silent: true));
      await flush();
      git.add(const PushChanges(root));
      await flush();
      expect(git.state.isBusy, isTrue);
      final session = git.state.connection;
      git
        ..add(const GitWorkspaceChanged(null))
        ..add(const GitWorkspaceChanged(root))
        ..add(const LoadBranchStatus(root));
      await flush();
      expect(git.state.connection, greaterThan(session));
      verifyNever(() => service.status(any()));
      gate.complete();
      await flush();
      verifyNever(() => service.push(any()));
      verify(() => service.status(root)).called(1);
      expect(git.state.branch, status);
    });

    test('a new connection still accepts an explicit action', () async {
      final gate = Completer<void>();
      when(() => service.fetchInBackground(root))
          .thenAnswer((_) => gate.future);
      git.add(const FetchRemote(root, silent: true));
      await flush();
      git
        ..add(const GitWorkspaceChanged(null))
        ..add(const GitWorkspaceChanged(root))
        ..add(const BranchPollingChanged(root, owner: 'test', enabled: true));
      await flush();
      git.add(const PushChanges(root));
      await flush();
      verifyNever(() => service.push(any()));
      gate.complete();
      await flush();
      verify(() => service.push(root)).called(1);
    });

    test('one manual action can wait behind a quiet read', () async {
      final gate = Completer<BranchStatus>();
      when(() => service.status(root)).thenAnswer((_) => gate.future);
      git.add(const BranchPollingChanged(root, owner: 'test', enabled: true));
      await flush();
      expect(git.state.status, GitSyncStatus.loading);
      git
        ..add(const PushChanges(root))
        ..add(const PushChanges(root));
      await flush();
      expect(git.state.isBusy, isTrue);
      verifyNever(() => service.push(any()));
      gate.complete(status);
      await flush();
      verify(() => service.push(root)).called(1);
      expect(git.state.isBusy, isFalse);
    });

    Future<void> queueDuringRead(GitOperation action, BranchStatus next) async {
      git.add(const BranchPollingChanged(root, owner: 'test', enabled: true));
      await flush();
      expect(git.state.branch, status);
      final gate = Completer<BranchStatus>();
      when(() => service.status(root)).thenAnswer((_) => gate.future);
      git.add(const LoadBranchStatus(root, silent: true));
      await flush();
      git.add(action);
      await flush();
      expect(git.state.isBusy, isTrue);
      gate.complete(next);
      await flush();
      expect(git.state.isBusy, isFalse);
      expect(git.state.branch, next);
    }

    test('new ahead and behind counts do not cancel a queued push', () async {
      await queueDuringRead(
        const PushChanges(root),
        const BranchStatus(
          isRepo: true,
          current: 'main',
          behind: 1,
          hasRemote: true,
        ),
      );
      verify(() => service.push(root)).called(1);
    });

    test('a queued push stops when the remote names change', () async {
      await queueDuringRead(
        const PushChanges(root),
        const BranchStatus(
          isRepo: true,
          current: 'main',
          hasRemote: true,
          remoteNames: ['upstream'],
        ),
      );
      verifyNever(() => service.push(any()));
    });

    test('a queued pull stops if a rebase was paused meanwhile', () async {
      await queueDuringRead(
        const PullChanges(root),
        const BranchStatus(
          isRepo: true,
          hasRemote: true,
          rebaseInProgress: true,
        ),
      );
      verifyNever(() => service.pull(root));
      expect(git.state.conflictToken, 0);
      expect(git.state.reloadToken, 0);
    });

    for (final action in [
      const PopStash(root, selected, expectedBranch: 'main'),
      const DropStash(root, selected),
    ]) {
      test(
        'a queued ${action.runtimeType} checks the ID for equal names',
        () async {
          await queueDuringRead(
            action,
            const BranchStatus(
              isRepo: true,
              current: 'main',
              hasRemote: true,
              stashes: [StashInfo(index: 0, oid: 'b', message: 'wip')],
            ),
          );
          expect(git.state.status, GitSyncStatus.stashChanged);
          expect(git.state.reloadToken, 0);
          verifyNever(() => service.dropStash(root, any()));
          verifyNever(
            () => service.popStash(
              root,
              any(),
              expectedBranch: any(named: 'expectedBranch'),
            ),
          );
        },
      );
    }

    test('only explicit fetch failures surface errors', () async {
      when(() => service.fetchInBackground(root))
          .thenThrow(GitException('offline'));
      when(() => service.fetch(root)).thenThrow(GitException('offline'));
      when(() => service.status(root)).thenThrow(GitException('read failed'));
      git.add(const FetchRemote(root, silent: true));
      await flush();
      expect(git.state.errorMessage, isNull);
      expect(git.state.isBusy, isFalse);
      git.add(const FetchRemote(root));
      await flush();
      expect(git.state.errorMessage, contains('offline'));
    });

    test(
      'a due poll waits for an explicit status load and uses that snapshot',
      () async {
        final gate = Completer<BranchStatus>();
        when(() => service.status(root)).thenAnswer((_) => gate.future);
        git.add(const LoadBranchStatus(root));
        await flush();
        git.add(const BranchPollingChanged(root, owner: 'test', enabled: true));
        await flush();
        verifyNever(() => service.fetchInBackground(any()));
        gate.complete(status);
        await flush();
        verify(() => service.fetchInBackground(root)).called(1);
        verify(() => service.status(root)).called(2);
      },
    );

    test('reconnect keeps counters and ignores old completions', () async {
      git.add(const ConflictsResolved(root));
      await flush();
      expect(git.state.reloadToken, 1);
      final gate = Completer<PullOutcome>();
      when(() => service.pull(root)).thenAnswer((_) => gate.future);
      git.add(const PullChanges(root));
      await flush();
      git
        ..add(const GitWorkspaceChanged(other))
        ..add(const GitWorkspaceChanged(root));
      await flush();
      gate.complete(PullOutcome.conflicted);
      await flush();
      expect(git.state.reloadToken, 1);
      expect(git.state.conflictToken, 0);
      expect(git.state.branch, BranchStatus.none);
    });
  });

  group('GitSyncState.copyWith', () {
    const errorState = GitSyncState(
      status: GitSyncStatus.error,
      errorMessage: 'boom',
    );

    test('an error state copied without a status keeps status + message', () {
      final next = errorState.copyWith(reloadToken: 3);
      expect(next.status, GitSyncStatus.error);
      expect(next.errorMessage, 'boom');
      expect(next.reloadToken, 3);
    });

    test('a non-error status clears the message', () {
      expect(
        errorState.copyWith(status: GitSyncStatus.ready).errorMessage,
        isNull,
      );
      expect(
        errorState.copyWith(status: GitSyncStatus.busy).errorMessage,
        isNull,
      );
    });
  });
}

void _testStashSelection(String root, BranchStatus status) {
  final selected = status.stashes.single;
  const replacement = StashInfo(index: 0, oid: 'b', message: 'wip');
  const replaced = BranchStatus(
    isRepo: true,
    current: 'main',
    stashes: [replacement],
  );

  for (final action in [
    PopStash(root, selected, expectedBranch: 'main'),
    DropStash(root, selected),
  ]) {
    late _MockService service;
    blocTest<GitSyncBloc, GitSyncState>(
      '${action.runtimeType} declines a replacement with the same subject',
      build: () {
        service = _MockService();
        return GitSyncBloc(service: service);
      },
      seed: () =>
          const GitSyncState(status: GitSyncStatus.ready, branch: replaced),
      act: (b) => b.add(action),
      verify: (b) {
        verifyNever(
          () => service.popStash(
            root,
            any(),
            expectedBranch: any(named: 'expectedBranch'),
          ),
        );
        verifyNever(() => service.dropStash(root, any()));
        expect(b.state.reloadToken, 0);
        expect(b.state.status, GitSyncStatus.stashChanged);
        expect(b.state.branch.stashes, [replacement]);
      },
    );

    blocTest<GitSyncBloc, GitSyncState>(
      '${action.runtimeType} refreshes after a late mismatch without a reload',
      build: () {
        service = _MockService();
        when(() => service.status(root)).thenAnswer((_) async => replaced);
        when(() => service.popStash(root, selected, expectedBranch: 'main'))
            .thenThrow(StashChangedException());
        when(() => service.dropStash(root, selected))
            .thenThrow(StashChangedException());
        return GitSyncBloc(service: service);
      },
      seed: () => GitSyncState(status: GitSyncStatus.ready, branch: status),
      act: (b) => b.add(action),
      verify: (b) {
        expect(b.state.status, GitSyncStatus.stashChanged);
        expect(b.state.branch, replaced);
        expect(b.state.reloadToken, 0);
        expect(b.state.errorMessage, isNull);
      },
    );
  }
}
