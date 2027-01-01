// Observe the real fetch process via a local reference-transaction hook.
// The two disposable repositories use only the file transport and fixture
// configuration. No login helper, commit, signing key or server is needed.
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/git/git_service.dart';
import 'package:getman/features/collections/data/services/git_branch_service.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_state.dart';
import 'package:mocktail/mocktail.dart';

class _Sync extends Mock implements WorkspaceSyncService;

// Record only the expected mode. Never copy the environment, process output,
// paths or remote URLs to the file or to a test failure.
const _hook = r'''
#!/bin/sh
test "$1" = committed || exit 0
interactive=$(git config --bool --get credential.interactive)
if test "$interactive" = false &&
   test "$GIT_TERMINAL_PROMPT" = 0 &&
   test "$GCM_INTERACTIVE" = false &&
   test "${GIT_ASKPASS-unset}" = "" &&
   test "$SSH_ASKPASS_REQUIRE" = never
then
  echo automatic > fetch-mode
elif test "$interactive" = true &&
     test "$GIT_TERMINAL_PROMPT" = 1 &&
     test "$GCM_INTERACTIVE" = true &&
     test "$GIT_ASKPASS" = fixture &&
     test "$SSH_ASKPASS_REQUIRE" = prefer
then
  echo manual > fetch-mode
else
  echo unexpected > fetch-mode
fi
''';

void main() {
  test('only automatic fetch opts out of interactive authentication', () async {
    final tmp = await Directory.systemTemp.createTemp('getman_fetch_');
    addTearDown(() => tmp.delete(recursive: true));
    final root = Directory('${tmp.path}/checkout')..createSync();
    final remote = Directory('${tmp.path}/source')..createSync();
    final config = File('${tmp.path}/isolated.gitconfig')
      ..writeAsStringSync('[credential]\n\tinteractive = true\n');
    final environment = {
      'GIT_DIR': '.git',
      'GIT_WORK_TREE': '.',
      'GIT_CEILING_DIRECTORIES': tmp.path,
      'GIT_CONFIG_GLOBAL': config.path,
      'GIT_CONFIG_NOSYSTEM': '1',
      'GIT_CONFIG_COUNT': '0',
      'GIT_CONFIG_PARAMETERS': '',
      'GIT_ALLOW_PROTOCOL': 'file',
      'GIT_TERMINAL_PROMPT': '1',
      'GCM_INTERACTIVE': 'true',
      'GIT_ASKPASS': 'fixture',
      'SSH_ASKPASS_REQUIRE': 'prefer',
    };
    final git = createGitService(environmentOverrides: environment);
    if (!await git.isAvailable()) return;
    Future<String> local(Directory dir, List<String> args) async {
      final result = await Process.run(
        'git',
        args,
        workingDirectory: dir.path,
        environment: environment,
      );
      expect(result.exitCode, 0, reason: 'fixture git ${args.first} failed');
      return (result.stdout as String).trim();
    }

    for (final dir in [root, remote]) {
      await local(dir, ['init', '--template=']);
    }
    await git.addRemote(root.path, 'origin', remote.path);
    await local(root, [
      'config',
      '--local',
      'remote.origin.fetch',
      '+refs/tags/*:refs/tags/*',
    ]);
    final hooks = Directory('${root.path}/.git/hooks')..createSync();
    final hook = File('${hooks.path}/reference-transaction')
      ..writeAsStringSync(_hook);
    if (!Platform.isWindows) {
      final chmod = await Process.run('chmod', ['+x', hook.path]);
      expect(chmod.exitCode, 0);
    }
    final mode = File('${root.path}/fetch-mode');
    final sync = _Sync();
    final bloc = GitSyncBloc(service: GitBranchService(git, sync));
    addTearDown(bloc.close);

    Future<void> check(String tag, {required bool automatic}) async {
      // A tag pointing to a blob lets the fetch update a real ref without
      // creating a commit or consulting a Git identity.
      File('${remote.path}/fixture').writeAsStringSync(tag);
      final oid = await local(remote, ['hash-object', '-w', 'fixture']);
      final ref = 'refs/tags/$tag';
      await local(remote, ['update-ref', ref, oid]);
      if (mode.existsSync()) mode.deleteSync();
      final finished = bloc.stream.firstWhere(
        (s) =>
            s.status == GitSyncStatus.ready || s.status == GitSyncStatus.error,
      );
      bloc.add(FetchRemote(root.path, silent: automatic));
      expect((await finished).status, GitSyncStatus.ready);
      expect(await local(root, ['rev-parse', '--verify', ref]), oid);
      expect(
        mode.readAsStringSync().trim(),
        automatic ? 'automatic' : 'manual',
      );
    }

    await check('first', automatic: false);
    await check('second', automatic: true);
    await check('third', automatic: false);
    expect(
      await local(root, ['config', '--bool', 'credential.interactive']),
      'true',
    );
    // A local, missing source fails without exposing its path or any raw
    // transport output. Trigger no external helper or authentication.
    await local(root, [
      'remote',
      'set-url',
      'origin',
      '${tmp.path}/missing-source',
    ]);
    await expectLater(
      git.fetchInBackground(root.path),
      throwsA(
        isA<GitException>()
            .having((e) => e.exitCode, 'exit code', isNonZero)
            .having((e) => e.message, 'diagnostic', 'Automatic fetch failed'),
      ),
    );
    verifyZeroInteractions(sync);
  });
}
