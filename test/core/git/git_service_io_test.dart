@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/git/git_service.dart';

void main() {
  late GitService git;
  late Directory tmp;

  Future<bool> gitPresent() async => await git.isAvailable();

  setUp(() async {
    git = createGitService();
    tmp = await Directory.systemTemp.createTemp('getman_git_test');
    // Deterministic identity for commits in this repo only.
    await Process.run('git', ['init'], workingDirectory: tmp.path);
    await Process.run('git', [
      'config',
      'user.email',
      't@t.dev',
    ], workingDirectory: tmp.path);
    await Process.run('git', [
      'config',
      'user.name',
      'T',
    ], workingDirectory: tmp.path);
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  test('isRepo true for an initialized dir', () async {
    if (!await gitPresent()) return; // skip when git missing
    expect(await git.isRepo(tmp.path), isTrue);
  });

  test('status reports an untracked file, then staged after stage()', () async {
    if (!await gitPresent()) return;
    File('${tmp.path}/a.req.json').writeAsStringSync('{"x":1}');
    var st = await git.status(tmp.path);
    final untracked = st.firstWhere((e) => e.path == 'a.req.json');
    expect(untracked.isUntracked, isTrue);
    expect(untracked.isStaged, isFalse);

    await git.stage(tmp.path, ['a.req.json']);
    st = await git.status(tmp.path);
    expect(st.firstWhere((e) => e.path == 'a.req.json').isStaged, isTrue);
  });

  test('status lists files inside a wholly untracked directory', () async {
    if (!await gitPresent()) return;
    // git collapses an untracked directory into a single `folder/` entry unless
    // -uall is passed — which would hide every request in a new collection.
    Directory('${tmp.path}/graphql_test').createSync();
    File('${tmp.path}/graphql_test/.folder.json').writeAsStringSync('{}');
    File('${tmp.path}/graphql_test/graphql_test.req.json')
        .writeAsStringSync('{}');

    final paths = (await git.status(tmp.path)).map((e) => e.path).toSet();

    expect(paths, contains('graphql_test/.folder.json'));
    expect(paths, contains('graphql_test/graphql_test.req.json'));
    expect(paths, isNot(contains('graphql_test/')));
  });

  test('headContent returns committed content; commit clears status', () async {
    if (!await gitPresent()) return;
    File('${tmp.path}/a.req.json').writeAsStringSync('v1');
    await git.stage(tmp.path, ['a.req.json']);
    await git.commit(tmp.path, 'first');
    expect(await git.status(tmp.path), isEmpty);
    expect(await git.headContent(tmp.path, 'a.req.json'), 'v1');

    File('${tmp.path}/a.req.json').writeAsStringSync('v2');
    expect(await git.workingContent(tmp.path, 'a.req.json'), 'v2');
    // HEAD still has v1 until the next commit.
    expect(await git.headContent(tmp.path, 'a.req.json'), 'v1');
  });

  test('unstage removes a file from the index', () async {
    if (!await gitPresent()) return;
    File('${tmp.path}/a.req.json').writeAsStringSync('x');
    await git.stage(tmp.path, ['a.req.json']);
    await git.unstage(tmp.path, ['a.req.json']);
    expect(await git.status(tmp.path).then((s) => s.first.isStaged), isFalse);
  });

  test('headContent returns null for a path absent at HEAD', () async {
    if (!await gitPresent()) return;
    expect(await git.headContent(tmp.path, 'nope.json'), isNull);
  });

  // Commits a file so the repo has a HEAD (a repo with no commits has no
  // branch to branch from).
  Future<void> seedCommit() async {
    File('${tmp.path}/a.req.json').writeAsStringSync('{"x":1}');
    await git.stage(tmp.path, ['a.req.json']);
    await git.commit(tmp.path, 'seed');
  }

  test('branches lists local branches; createBranch switches to it', () async {
    if (!await gitPresent()) return;
    await seedCommit();

    await git.createBranch(tmp.path, 'feat/x');

    expect(await git.currentBranch(tmp.path), 'feat/x');
    expect(await git.branches(tmp.path), contains('feat/x'));
  });

  test('switchBranch moves between existing branches', () async {
    if (!await gitPresent()) return;
    await seedCommit();
    final initial = (await git.currentBranch(tmp.path))!;
    await git.createBranch(tmp.path, 'feat/x');

    await git.switchBranch(tmp.path, initial);

    expect(await git.currentBranch(tmp.path), initial);
  });

  test('hasRemote is false without a remote', () async {
    if (!await gitPresent()) return;
    await seedCommit();
    expect(await git.hasRemote(tmp.path), isFalse);
  });

  test('addRemote adds a remote and hasRemote becomes true', () async {
    if (!await gitPresent()) return;
    await seedCommit();
    expect(await git.hasRemote(tmp.path), isFalse);

    await git.addRemote(tmp.path, 'origin', 'https://example.invalid/x/y.git');

    expect(await git.hasRemote(tmp.path), isTrue);
  });

  test('aheadBehind is (0,0) when the branch has no upstream', () async {
    if (!await gitPresent()) return;
    await seedCommit();

    final ab = await git.aheadBehind(tmp.path);

    expect(ab.ahead, 0);
    expect(ab.behind, 0);
  });

  test('stashPush clears the working tree; pop restores it', () async {
    if (!await gitPresent()) return;
    await seedCommit();
    File('${tmp.path}/a.req.json').writeAsStringSync('{"x":2}');

    await git.stashPush(tmp.path, 'wip');
    expect(await git.status(tmp.path), isEmpty);
    expect(File('${tmp.path}/a.req.json').readAsStringSync(), '{"x":1}');

    final stashes = await git.stashList(tmp.path);
    expect(stashes.single.index, 0);
    expect(stashes.single.message, contains('wip'));

    final head = await Process.run('git', [
      'rev-parse',
      'stash@{0}',
    ], workingDirectory: tmp.path);
    expect(stashes.single.oid, (head.stdout as String).trim());
    await git.stashPop(tmp.path, 0, expectedOid: stashes.single.oid);
    expect(File('${tmp.path}/a.req.json').readAsStringSync(), '{"x":2}');
    expect(await git.stashList(tmp.path), isEmpty);
  });

  test('stashPush includes untracked files', () async {
    if (!await gitPresent()) return;
    await seedCommit();
    File('${tmp.path}/new.req.json').writeAsStringSync('{"n":1}');

    await git.stashPush(tmp.path, 'wip');

    // -u: an untracked new request must be stashed too, or a "stash and switch"
    // would carry it onto the target branch.
    expect(File('${tmp.path}/new.req.json').existsSync(), isFalse);
  });

  test('stashDrop removes a stash without restoring it', () async {
    if (!await gitPresent()) return;
    await seedCommit();
    File('${tmp.path}/a.req.json').writeAsStringSync('{"x":3}');
    await git.stashPush(tmp.path, 'wip');

    final selected = (await git.stashList(tmp.path)).single;
    await git.stashDrop(tmp.path, 0, expectedOid: selected.oid);

    expect(await git.stashList(tmp.path), isEmpty);
    expect(File('${tmp.path}/a.req.json').readAsStringSync(), '{"x":1}');
  });

  for (final pop in [false, true]) {
    test('stash${pop ? 'Pop' : 'Drop'} refuses a reused index with the same '
        'message until the user picks from a fresh list', () async {
      if (!await gitPresent()) return;
      await seedCommit();
      final file = File('${tmp.path}/a.req.json')..writeAsStringSync('{"x":2}');
      await git.stashPush(tmp.path, 'same');
      final selected = (await git.stashList(tmp.path)).single;
      file.writeAsStringSync('{"x":3}');
      await git.stashPush(tmp.path, 'same');
      final before = await git.stashList(tmp.path);
      expect(before.map((s) => s.message), [
        selected.message,
        selected.message,
      ]);

      Future<void> run(StashEntry target) => pop
          ? git.stashPop(tmp.path, target.index, expectedOid: target.oid)
          : git.stashDrop(tmp.path, target.index, expectedOid: target.oid);

      expect(before.first.oid, isNot(selected.oid));
      expect(before.last.oid, selected.oid);
      await expectLater(run(selected), throwsA(isA<StashChangedException>()));
      expect(file.readAsStringSync(), '{"x":1}');
      final refreshed = await git.stashList(tmp.path);
      expect(refreshed.map((s) => s.oid), before.map((s) => s.oid));
      await run(refreshed.last);
      expect(file.readAsStringSync(), pop ? '{"x":2}' : '{"x":1}');
      expect((await git.stashList(tmp.path)).single.oid, before.first.oid);
      await expectLater(
        run(refreshed.last),
        throwsA(isA<StashChangedException>()),
      );
      expect((await git.stashList(tmp.path)).single.oid, before.first.oid);
    });
  }

  test(
    'stashDrop refuses an ambiguous OID even if the index matches',
    () async {
      if (!await gitPresent()) return;
      await seedCommit();
      final file = File('${tmp.path}/a.req.json')..writeAsStringSync('{"x":2}');
      await git.stashPush(tmp.path, 'first');
      final stale = (await git.stashList(tmp.path)).single;
      file.writeAsStringSync('{"x":3}');
      await git.stashPush(tmp.path, 'second');
      final store = await Process.run('git', [
        'stash',
        'store',
        '-m',
        'again',
        stale.oid,
      ], workingDirectory: tmp.path);
      expect(store.exitCode, 0);
      final entries = await git.stashList(tmp.path);
      expect(entries, hasLength(3));
      expect(entries.first.oid, stale.oid);
      expect(entries.last.oid, stale.oid);
      await expectLater(
        git.stashDrop(tmp.path, stale.index, expectedOid: stale.oid),
        throwsA(isA<StashChangedException>()),
      );
      expect(
        (await git.stashList(tmp.path)).map((s) => s.oid),
        entries.map((s) => s.oid),
      );
      expect(file.readAsStringSync(), '{"x":1}');
    },
  );

  test('init creates the directory and a fresh repository', () async {
    if (!await gitPresent()) return;
    final root = '${tmp.path}/nested/workspace';
    expect(Directory(root).existsSync(), isFalse);

    await git.init(root);

    expect(await git.isRepo(root), isTrue);
  });

  test('commit with nothing to commit throws the fallback message '
      '(git prints the reason on stdout, not stderr)', () async {
    if (!await gitPresent()) return;
    await seedCommit();

    await expectLater(
      git.commit(tmp.path, 'empty'),
      throwsA(
        isA<GitException>().having(
          (e) => e.message,
          'message',
          'git commit failed',
        ),
      ),
    );
  });

  test(
    'unstage falls back to rm --cached when reset cannot resolve HEAD',
    () async {
      if (!await gitPresent()) return;
      // The fallback exists for repos where `git reset -q HEAD` fails.
      // Modern git handles an unborn HEAD, so simulate the unresolvable-HEAD
      // case directly: detach HEAD onto an object that does not exist.
      await seedCommit();
      File('${tmp.path}/b.req.json').writeAsStringSync('{"y":2}');
      await git.stage(tmp.path, ['b.req.json']);
      final headFile = File('${tmp.path}/.git/HEAD');
      final originalHead = headFile.readAsStringSync();
      headFile.writeAsStringSync('a' * 40);

      await git.unstage(tmp.path, ['b.req.json']);

      headFile.writeAsStringSync(originalHead);
      final entry = (await git.status(tmp.path))
          .firstWhere((e) => e.path == 'b.req.json');
      expect(entry.isStaged, isFalse);
      expect(entry.isUntracked, isTrue);
    },
  );

  test('addRemote is idempotent: a second call re-points the URL', () async {
    if (!await gitPresent()) return;
    await seedCommit();
    await git.addRemote(tmp.path, 'origin', 'https://example.invalid/a.git');

    // Retrying with a corrected URL must not dead-end on "already exists".
    await git.addRemote(tmp.path, 'origin', 'https://example.invalid/b.git');

    expect(await git.hasRemote(tmp.path), isTrue);
    final r = await Process.run('git', [
      'remote',
      'get-url',
      'origin',
    ], workingDirectory: tmp.path);
    expect((r.stdout as String).trim(), 'https://example.invalid/b.git');
  });

  test('push throws when there is no current branch (detached HEAD)', () async {
    if (!await gitPresent()) return;
    await seedCommit();
    await Process.run('git', [
      'checkout',
      '--detach',
    ], workingDirectory: tmp.path);

    await expectLater(
      git.push(tmp.path, setUpstream: true),
      throwsA(
        isA<GitException>().having(
          (e) => e.message,
          'message',
          contains('no current branch'),
        ),
      ),
    );
  });

  test('removeFile deletes the file and stages the deletion', () async {
    if (!await gitPresent()) return;
    await seedCommit();

    await git.removeFile(tmp.path, 'a.req.json');

    expect(File('${tmp.path}/a.req.json').existsSync(), isFalse);
    final entry = (await git.status(tmp.path))
        .firstWhere((e) => e.path == 'a.req.json');
    expect(entry.indexStatus, 'D');
  });

  test('rebaseContinue throws when no rebase is in progress', () async {
    if (!await gitPresent()) return;
    await seedCommit();

    await expectLater(
      git.rebaseContinue(tmp.path),
      throwsA(isA<GitException>()),
    );
  });

  test('fetch pulls remote-tracking refs from a local remote', () async {
    if (!await gitPresent()) return;
    await seedCommit();
    final branch = (await git.currentBranch(tmp.path))!;
    final other = await Directory.systemTemp.createTemp('getman_git_remote');
    addTearDown(() async {
      if (other.existsSync()) await other.delete(recursive: true);
    });
    await Process.run('git', ['clone', '--bare', tmp.path, other.path]);
    await git.addRemote(tmp.path, 'origin', other.path);

    await git.fetch(tmp.path);

    final r = await Process.run('git', [
      'rev-parse',
      '--verify',
      'refs/remotes/origin/$branch',
    ], workingDirectory: tmp.path);
    expect(r.exitCode, 0, reason: 'fetch must create the remote-tracking ref');
  });

  test('status reports a staged rename with renamedFrom', () async {
    if (!await gitPresent()) return;
    await seedCommit();
    await Process.run('git', [
      'mv',
      'a.req.json',
      'b.req.json',
    ], workingDirectory: tmp.path);

    final entry = (await git.status(tmp.path)).single;

    expect(entry.indexStatus, 'R');
    expect(entry.path, 'b.req.json');
    expect(entry.renamedFrom, 'a.req.json');
  });
}
