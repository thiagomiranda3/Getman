// Applying a stash is branch-specific even if the stash itself is unchanged.
// All Git state lives in an isolated temporary repository without remotes.
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/git/git_service.dart';
import 'package:getman/features/collections/data/datasources/workspace_collections_data_source.dart';
import 'package:getman/features/collections/data/services/git_branch_service.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:mocktail/mocktail.dart';

class _UnusedSource extends Mock implements WorkspaceCollectionsDataSource;

void main() {
  test('a stale POP leaves the new branch and selected stash intact', () async {
    final parent = await Directory.systemTemp.createTemp('getman_stash_');
    addTearDown(() => parent.delete(recursive: true));
    final config = File('${parent.path}/fixture.config')
      ..writeAsStringSync(
        '[init]\n\tdefaultBranch = first\n'
        '[user]\n\tname = Test\n\temail = test@example.test\n',
      );
    final git = createGitService(
      environmentOverrides: {
        'GIT_CONFIG_GLOBAL': config.path,
        'GIT_CONFIG_NOSYSTEM': '1',
        'GIT_TERMINAL_PROMPT': '0',
        'GIT_ALLOW_PROTOCOL': '',
      },
    );
    if (!await git.isAvailable()) return;
    final sync = WorkspaceSyncService(_UnusedSource());
    addTearDown(sync.dispose);
    final service = GitBranchService(git, sync);
    final root = '${parent.path}/tree';
    await git.init(root);
    const fileName = 'sample.req.json';
    final file = File('$root/$fileName')..writeAsStringSync('{"version":1}');
    await git.stage(root, [fileName]);
    await git.commit(root, 'fixture');
    file.writeAsStringSync('{"version":2}');
    await git.stashPush(root, 'test');
    final first = await service.status(root);
    final stash = first.stashes.single;
    await git.createBranch(root, 'second');
    await expectLater(
      service.popStash(root, stash, expectedBranch: first.current),
      throwsA(isA<StashChangedException>()),
    );
    final next = await service.status(root);
    expect(next.current, 'second');
    expect(next.stashes.single, stash);
    expect(file.readAsStringSync(), '{"version":1}');
    expect(await git.status(root), isEmpty);

    await service.popStash(root, stash, expectedBranch: next.current);
    expect((await service.status(root)).stashes, isEmpty);
    expect(file.readAsStringSync(), '{"version":2}');
  });
}
