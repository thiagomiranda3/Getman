// Inspect private local fixtures without a network, user identity or commit.
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/git/git_service.dart';
import 'package:getman/core/git/git_service_stub.dart' as stub;
import 'package:getman/features/collections/data/services/git_branch_service.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:mocktail/mocktail.dart';

class _MockSync extends Mock implements WorkspaceSyncService;

// Compare content and modification times, including the Git index. Never
// include the actual contents of a config or workspace file in a test failure.
Map<String, (DateTime, int)> _snapshot(Directory root) {
  final entries = root.listSync(recursive: true, followLinks: false);
  return {
    for (final entry in entries)
      entry.path.substring(root.path.length): (
        entry.statSync().modified,
        entry is File ? Object.hashAll(entry.readAsBytesSync()) : 0,
      ),
  };
}

void main() {
  late Directory temporary;
  late String root;
  late GitService git;
  late _MockSync sync;
  late GitBranchService service;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('getman_git_preview_');
    root = '${temporary.path}/candidate';
    final config = File('${temporary.path}/local-config')
      ..writeAsStringSync('[init]\n\tdefaultBranch = preview\n');
    git = createGitService(
      environmentOverrides: {
        'GIT_CONFIG_GLOBAL': config.path,
        'GIT_CONFIG_NOSYSTEM': '1',
        'GIT_TERMINAL_PROMPT': '0',
        'GIT_ALLOW_PROTOCOL': '',
      },
    );
    sync = _MockSync();
    service = GitBranchService(git, sync);
  });

  tearDown(() async {
    await temporary.delete(recursive: true);
    verifyZeroInteractions(sync);
  });

  test('the web stub has no Git metadata', () async {
    final unavailable = stub.createGitService();
    expect(await unavailable.remoteNames(root), isEmpty);
    expect(
      await GitBranchService(unavailable, sync).preview(root),
      BranchStatus.none,
    );
  });

  test(
    'cancel after inspection leaves files, refs, remotes and index intact',
    () async {
      if (!await git.isAvailable()) return;
      await git.init(root);
      final request = File('$root/fixture.req.json')..writeAsStringSync('{}');
      await git.stage(root, ['fixture.req.json']);
      request.writeAsStringSync('{"edited":true}');
      await git.addRemote(root, 'team', '${temporary.path}/private-target');
      await git.addRemote(root, 'backup', '${temporary.path}/other-target');
      final before = _snapshot(temporary);

      final preview = await service.preview(root);
      expect(
        preview,
        const BranchStatus(
          isRepo: true,
          current: 'preview',
          hasRemote: true,
          remoteNames: ['backup', 'team'],
        ),
      );
      expect(await git.remoteNames(root), ['backup', 'team']);
      expect(await git.hasRemote(root), isTrue);
      expect(_snapshot(temporary), before);
    },
  );

  test('a plain folder and a nested folder stay local', () async {
    if (!await git.isAvailable()) return;
    final candidate = Directory(root)..createSync();
    File('$root/notes').writeAsStringSync('keep');
    final plain = _snapshot(candidate);
    expect(await service.preview(root), BranchStatus.none);
    expect(_snapshot(candidate), plain);

    await git.init(root);
    final child = Directory('$root/child')..createSync();
    final nested = _snapshot(candidate);
    expect(await service.preview(child.path), BranchStatus.none);
    expect(await git.remoteNames(root), isEmpty);
    expect(await git.hasRemote(root), isFalse);
    expect(_snapshot(candidate), nested);
  });

  for (final marker in ['rebase-merge', 'rebase-apply']) {
    test(
      'preview reads $marker through a gitfile without touching it',
      () async {
        if (!await git.isAvailable()) return;
        await git.init(root);
        // Model the separate metadata directory of a linked checkout.
        final metadata = Directory('$root/.git')
            .renameSync('${temporary.path}/metadata');
        File('$root/.git').writeAsStringSync('gitdir: ../metadata\n');
        Directory('${metadata.path}/$marker').createSync();
        final before = _snapshot(temporary);
        final preview = await service.preview(root);
        expect(preview.isRepo, isTrue);
        expect(preview.rebaseInProgress, isTrue);
        expect(preview.remoteNames, isEmpty);
        expect(preview.hasRemote, isFalse);
        expect(_snapshot(temporary), before);
      },
    );
  }

  test('a damaged nested checkout cannot fall back to its parent', () async {
    if (!await git.isAvailable()) return;
    await git.init(root);
    final child = Directory('$root/nested')..createSync();
    Directory('${child.path}/.git').createSync();
    final before = _snapshot(temporary);
    await expectLater(
      service.preview(child.path),
      throwsA(isA<GitException>()),
    );
    expect(_snapshot(temporary), before);
  });

  test('unreadable configuration cannot authorize a connection', () async {
    if (!await git.isAvailable()) return;
    await git.init(root);
    File('$root/.git/config')
        .writeAsStringSync('[invalid\n', mode: FileMode.append);
    final before = _snapshot(temporary);
    final failure = throwsA(
      isA<GitException>().having(
        (e) => e.message,
        'safe message',
        allOf(isNot(contains(root)), isNot(contains('.git/config'))),
      ),
    );
    await expectLater(git.remoteNames(root), failure);
    await expectLater(service.preview(root), failure);
    expect(_snapshot(temporary), before);
  });

  test('a broken Git marker prevents initialization', () async {
    if (!await git.isAvailable()) return;
    Directory(root).createSync();
    File('$root/.git').writeAsStringSync('gitdir: missing-private-target\n');
    await expectLater(
      git.isRepo(root),
      throwsA(
        isA<GitException>().having(
          (e) => e.message,
          'safe message',
          isNot(contains('missing-private-target')),
        ),
      ),
    );
  });
}
