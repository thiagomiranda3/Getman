// dart:io implementation of GitService: shells out to the system `git` CLI
// via Process.run. Notable gotchas per method: isRepo() rejects a workspace
// merely INSIDE a repo — it must be the toplevel, since porcelain paths are
// repo-root-relative; status() passes `-uall` so a wholly-untracked folder
// is listed file-by-file, not collapsed to one entry; pull() runs
// `--rebase --autostash` and distinguishes a paused rebase
// (PullOutcome.conflicted) from a conflicted autostash re-apply
// (PullOutcome.cleanEditsStashed, tree restored, edits left in the stash);
// addRemote() falls back to `remote set-url` so a retry is idempotent;
// rebaseContinue() sets GIT_EDITOR=true so it never blocks on an editor.
// commit()/pull()/rebaseContinue() accept optional authorName/authorEmail,
// applied by _identityArgs as inline `-c user.name=… -c user.email=…` —
// never written to the user's global git config; the identity comes from
// Settings HiveFields 28/29 and is suffixed " via Getman" at commit time
// only.
import 'dart:convert';
import 'dart:io';

import 'package:getman/core/git/git_service.dart';

/// [environmentOverrides] is a test seam: extra environment entries merged
/// over the inherited environment of every spawned git process (e.g.
/// `GIT_CONFIG_GLOBAL`/`GIT_CONFIG_NOSYSTEM` so identity tests are isolated
/// from the developer machine's real git config). Production passes none.
GitService createGitService({Map<String, String>? environmentOverrides}) =>
    _IoGitService(environmentOverrides);

class _IoGitService implements GitService {
  new(this._environmentOverrides);

  final Map<String, String>? _environmentOverrides;

  Future<ProcessResult> _run(
    String root,
    List<String> args, {
    bool allowFailure = false,
  }) async {
    final result = await Process.run(
      'git',
      args,
      workingDirectory: root,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
      environment: _environmentOverrides,
    );
    if (!allowFailure && result.exitCode != 0) {
      throw GitException(
        (result.stderr as String).trim().isEmpty
            ? 'git ${args.first} failed'
            : (result.stderr as String).trim(),
        exitCode: result.exitCode,
      );
    }
    return result;
  }

  /// `-c user.name=… -c user.email=…`, prepended to the git args of any
  /// commit-creating command — never written to the user's global git
  /// config. Empty when either half is missing/blank so git falls back to
  /// its own resolution (and a genuinely missing identity still surfaces as
  /// [GitException.isMissingIdentity]).
  ///
  /// The stored name is suffixed with [_viaGetman] only at commit time (the
  /// setting stays clean), so history reads `name via Getman` while GitHub —
  /// which attributes by email — still credits the user normally.
  List<String> _identityArgs(String? name, String? email) {
    final trimmedName = name?.trim();
    final trimmedEmail = email?.trim();
    if (trimmedName == null ||
        trimmedName.isEmpty ||
        trimmedEmail == null ||
        trimmedEmail.isEmpty) {
      return const [];
    }
    return [
      '-c',
      'user.name=$trimmedName$_viaGetman',
      '-c',
      'user.email=$trimmedEmail',
    ];
  }

  static const String _viaGetman = ' via Getman';

  @override
  Future<bool> isAvailable() async {
    try {
      final r = await Process.run('git', ['--version']);
      return r.exitCode == 0;
    } on Object {
      return false;
    }
  }

  // A local probe may encounter a malformed config or a broken linked
  // worktree. Keep git's diagnostic (which can include private data) local.
  Future<String> _metadata(String root, List<String> args) async {
    try {
      return (await _run(root, args)).stdout as String;
    } on Object {
      throw GitException('Could not read Git metadata.');
    }
  }

  @override
  Future<bool> isRepo(String root) async {
    try {
      // An ordinary subfolder has no .git directory or gitfile of its own.
      // Keep the check asynchronous for workspaces on remote volumes.
      // ignore: avoid_slow_async_io
      final marker = await FileSystemEntity.type(
        '$root/.git',
        followLinks: false,
      );
      if (marker == FileSystemEntityType.notFound) return false;
      // A damaged .git directory can cause Git to find a parent repository.
      // Porcelain paths belong to that parent. Block inspection in this case
      // instead of offering initialization or touching the wrong checkout.
      final path = await _metadata(root, ['rev-parse', '--show-toplevel']);
      final toplevel = const LineSplitter().convert(path).single;
      final selected = await Directory(root).resolveSymbolicLinks();
      if (!await FileSystemEntity.identical(toplevel, selected)) {
        throw GitException('Could not verify the Git workspace root.');
      }
      return true;
    } on FileSystemException {
      throw GitException('Could not read the Git workspace folder.');
    }
  }

  @override
  Future<void> init(String root) async {
    await Directory(root).create(recursive: true);
    await _run(root, ['init']);
  }

  @override
  Future<String?> currentBranch(String root) async {
    final name = (await _metadata(root, ['branch', '--show-current'])).trim();
    return name.isEmpty ? null : name;
  }

  @override
  Future<List<GitStatusEntry>> status(String root) async {
    // `-uall` lists every untracked *file*. Without it git collapses a wholly
    // untracked directory into one `folder/` entry, so a brand-new collection
    // folder would hide its .folder.json and every request inside it.
    final r = await _run(root, ['status', '--porcelain=v1', '-z', '-uall']);
    return _parseStatusZ(r.stdout as String);
  }

  @override
  Future<String?> headContent(String root, String path) async {
    final r = await _run(root, ['show', 'HEAD:$path'], allowFailure: true);
    return r.exitCode == 0 ? r.stdout as String : null;
  }

  @override
  Future<String?> workingContent(String root, String path) async {
    final file = File('$root/$path');
    // Keep filesystem latency off the UI isolate, including remote volumes.
    // ignore: avoid_slow_async_io
    if (!await file.exists()) return null;
    return await file.readAsString();
  }

  @override
  Future<void> stage(String root, List<String> paths) async {
    if (paths.isEmpty) return;
    await _run(root, ['add', '--', ...paths]);
  }

  @override
  Future<void> unstage(String root, List<String> paths) async {
    if (paths.isEmpty) return;
    // `git reset` fails on a repo with no commits yet; fall back to
    // rm --cached.
    final r = await _run(root, [
      'reset',
      '-q',
      'HEAD',
      '--',
      ...paths,
    ], allowFailure: true);
    if (r.exitCode != 0) {
      await _run(root, [
        'rm',
        '--cached',
        '-q',
        '--',
        ...paths,
      ], allowFailure: true);
    }
  }

  @override
  Future<void> commit(
    String root,
    String message, {
    String? authorName,
    String? authorEmail,
  }) async {
    await _run(root, [
      ..._identityArgs(authorName, authorEmail),
      'commit',
      '-m',
      message,
    ]);
  }

  @override
  Future<List<String>> branches(String root) async {
    final r = await _run(root, ['branch', '--format=%(refname:short)']);
    return (r.stdout as String)
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
  }

  @override
  Future<void> createBranch(String root, String name) async {
    await _run(root, ['switch', '-c', name]);
  }

  @override
  Future<void> switchBranch(String root, String name) async {
    await _run(root, ['switch', name]);
  }

  @override
  Future<bool> hasRemote(String root) async {
    final r = await _run(root, ['remote'], allowFailure: true);
    return (r.stdout as String).trim().isNotEmpty;
  }

  @override
  Future<List<String>> remoteNames(String root) async {
    final names = await _metadata(root, ['remote']);
    return const LineSplitter()
        .convert(names)
        .where((name) => name.isNotEmpty)
        .toList(growable: false);
  }

  @override
  Future<void> addRemote(String root, String name, String url) async {
    // Idempotent: a retry after a failed paired push/pull/fetch (bad
    // URL/auth/host) must not dead-end on `fatal: remote <name> already
    // exists` — there is no remove-remote UI. `remote add` fails when the
    // remote is already there; fall back to `remote set-url` so a retry
    // with the same or corrected URL always re-points it and proceeds.
    final added = await _run(root, [
      'remote',
      'add',
      name,
      url,
    ], allowFailure: true);
    if (added.exitCode == 0) return;
    await _run(root, ['remote', 'set-url', name, url]);
  }

  @override
  Future<AheadBehind> aheadBehind(String root) async {
    // `@{u}...HEAD` prints "<behind>\t<ahead>". Exits non-zero when the
    // branch has no upstream — that is a normal state, so report (0, 0).
    final r = await _run(root, [
      'rev-list',
      '--left-right',
      '--count',
      '@{u}...HEAD',
    ], allowFailure: true);
    if (r.exitCode != 0) return AheadBehind.none;
    final parts = (r.stdout as String).trim().split(RegExp(r'\s+'));
    if (parts.length != 2) return AheadBehind.none;
    return AheadBehind(
      behind: int.tryParse(parts[0]) ?? 0,
      ahead: int.tryParse(parts[1]) ?? 0,
    );
  }

  @override
  Future<bool> hasUpstream(String root) async {
    final r = await _run(root, [
      'rev-parse',
      '--abbrev-ref',
      '--symbolic-full-name',
      '@{u}',
    ], allowFailure: true);
    return r.exitCode == 0;
  }

  @override
  Future<PullOutcome> pull(
    String root, {
    String? authorName,
    String? authorEmail,
  }) async {
    final r = await _run(root, [
      ..._identityArgs(authorName, authorEmail),
      'pull',
      '--rebase',
      // Getman mirrors in-app edits to disk as uncommitted changes, so the
      // tree is routinely dirty at pull time. --autostash stashes those edits,
      // rebases, then reapplies them on top (the manual "stash, pull, pop"
      // done for you) instead of git refusing with "you have unstaged
      // changes". A rebase conflict still surfaces to the resolver as usual;
      // the autostash pops when the rebase finishes (incl. via --continue).
      '--autostash',
    ], allowFailure: true);
    if (r.exitCode == 0) {
      // `--autostash` exits 0 even when the rebase succeeded but re-applying
      // the stashed local edits conflicted ("Applying autostash resulted in
      // conflicts") — the tree is left with conflict markers, an unmerged
      // index, and the edits kept in stash@{0}. Reporting that as a clean
      // pull would let the marker-riddled files masquerade as the pulled
      // state. Restore the clean rebased tree (the edits stay safely in the
      // stash — git keeps the entry on a conflicted pop) and tell the caller.
      if ((await conflictedPaths(root)).isNotEmpty) {
        await _run(root, ['reset', '--hard', 'HEAD'], allowFailure: true);
        return PullOutcome.cleanEditsStashed;
      }
      return PullOutcome.clean;
    }
    if (await isRebaseInProgress(root) &&
        (await conflictedPaths(root)).isNotEmpty) {
      return PullOutcome.conflicted; // leave paused for the resolver
    }
    // Not a resolvable conflict (auth/network/local changes) — restore + throw.
    await _run(root, ['rebase', '--abort'], allowFailure: true);
    final err = (r.stderr as String).trim();
    throw GitException(
      err.isEmpty ? 'git pull failed' : err,
      exitCode: r.exitCode,
    );
  }

  @override
  Future<void> push(String root, {required bool setUpstream}) async {
    final branch = await currentBranch(root);
    if (branch == null) throw GitException('no current branch to push');
    await _run(root, [
      'push',
      if (setUpstream) '-u',
      if (setUpstream) 'origin',
      if (setUpstream) branch,
    ]);
  }

  @override
  Future<List<StashEntry>> stashList(String root) async {
    final r = await _run(root, ['stash', 'list', '--format=%H%x09%gs']);
    final entries = <StashEntry>[];
    for (final line in const LineSplitter().convert(r.stdout as String)) {
      // Even a blank subject occupies an index. Never skip a malformed row
      // and silently renumber all the entries that follow it.
      final separator = line.indexOf('\t');
      if (separator <= 0) throw GitException('Unreadable stash list.');
      entries.add(
        StashEntry(
          index: entries.length,
          oid: line.substring(0, separator),
          message: line.substring(separator + 1).trim(),
        ),
      );
    }
    return entries;
  }

  @override
  Future<void> stashPush(String root, String message) async {
    await _run(root, ['stash', 'push', '-u', '-m', message]);
  }

  @override
  Future<void> stashPop(
    String root,
    int index, {
    required String expectedOid,
  }) => _mutateStash(root, 'pop', index, expectedOid);

  @override
  Future<void> stashDrop(
    String root,
    int index, {
    required String expectedOid,
  }) => _mutateStash(root, 'drop', index, expectedOid);

  // Run after all queueing and mirror writes. Git's pop/drop only take a
  // position, so keep this last check adjacent to the mutation. A separate
  // process could still write between the two CLI commands.
  Future<void> _mutateStash(
    String root,
    String operation,
    int index,
    String expectedOid,
  ) async {
    final entries = await stashList(root);
    final selected = entries.where((s) => s.oid == expectedOid).singleOrNull;
    if (selected?.index != index) {
      throw StashChangedException();
    }
    await _run(root, ['stash', operation, 'stash@{$index}']);
  }

  @override
  Future<bool> isRebaseInProgress(String root) async {
    final paths = await _metadata(root, [
      'rev-parse',
      '--git-path',
      'rebase-merge',
      '--git-path',
      'rebase-apply',
    ]);
    for (final path in const LineSplitter().convert(paths)) {
      if (await _gitPathExists(root, path)) return true;
    }
    return false;
  }

  /// `git rev-parse --git-path` answers relative to the CWD in a normal
  /// checkout (`.git/rebase-merge`) but ABSOLUTE in a linked `git worktree`
  /// (`…/main/.git/worktrees/<name>/rebase-merge`) — unconditionally
  /// prefixing `$root/` there produced a nonexistent path, so a genuinely
  /// paused rebase read as "not in progress" and a conflicted pull
  /// auto-aborted instead of opening the resolver.
  static Future<bool> _gitPathExists(String root, String gitPath) async {
    if (gitPath.isEmpty) return false;
    final dir = Directory(gitPath);
    // Keep filesystem latency off the UI isolate, including remote volumes.
    // ignore: avoid_slow_async_io
    return await (dir.isAbsolute ? dir : Directory('$root/$gitPath')).exists();
  }

  @override
  Future<List<String>> conflictedPaths(String root) async {
    final r = await _run(root, ['diff', '--name-only', '--diff-filter=U']);
    return (r.stdout as String)
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
  }

  @override
  Future<String?> showStage(String root, String path, int stage) async {
    final r = await _run(root, ['show', ':$stage:$path'], allowFailure: true);
    return r.exitCode == 0 ? r.stdout as String : null;
  }

  @override
  Future<void> writeWorkingFile(
    String root,
    String path,
    String content,
  ) async {
    final file = File('$root/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
  }

  @override
  Future<void> add(String root, String path) => _run(root, ['add', path]);

  @override
  Future<void> removeFile(String root, String path) =>
      _run(root, ['rm', '--', path]);

  @override
  Future<void> rebaseContinue(
    String root, {
    String? authorName,
    String? authorEmail,
  }) async {
    // GIT_EDITOR=true so a commit-message step never blocks on an editor.
    final r = await Process.run(
      'git',
      [..._identityArgs(authorName, authorEmail), 'rebase', '--continue'],
      workingDirectory: root,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
      environment: {'GIT_EDITOR': 'true', ...?_environmentOverrides},
    );
    if (r.exitCode != 0) {
      final err = (r.stderr as String).trim();
      throw GitException(
        err.isEmpty ? 'git rebase --continue failed' : err,
        exitCode: r.exitCode,
      );
    }
  }

  @override
  Future<void> rebaseAbort(String root) => _run(root, ['rebase', '--abort']);

  @override
  Future<void> resetHard(String root) =>
      _run(root, ['reset', '--hard', 'HEAD']);

  @override
  Future<void> fetch(String root) => _run(root, ['fetch']);

  @override
  Future<void> fetchInBackground(String root) async {
    // Git 2.47+ honours credential.interactive. Older versions look for
    // askpass before the terminal. An explicitly empty GIT_ASKPASS skips
    // the executable and its fallbacks. GCM and OpenSSH have their own
    // controls. Keep the user's SSH transport and credential helpers.
    final result = await Process.run(
      'git',
      const ['-c', 'credential.interactive=false', 'fetch'],
      workingDirectory: root,
      environment: {
        ...?_environmentOverrides,
        'GIT_TERMINAL_PROMPT': '0',
        'GIT_ASKPASS': '',
        'GCM_INTERACTIVE': 'false',
        'SSH_ASKPASS_REQUIRE': 'never',
      },
      // Unattended diagnostics may contain a remote URL. Only the exit
      // code is useful here. The explicit FETCH still has normal errors.
      stdoutEncoding: null,
      stderrEncoding: null,
    );
    if (result.exitCode != 0) {
      throw GitException('Automatic fetch failed', exitCode: result.exitCode);
    }
  }

  /// Parses `git status --porcelain=v1 -z`. Records are NUL-terminated; a
  /// rename record (`R`/`C`) is followed by a second NUL-token holding the
  /// source path.
  static List<GitStatusEntry> _parseStatusZ(String raw) {
    final tokens = raw.split('\x00')..removeWhere((t) => t.isEmpty);
    final out = <GitStatusEntry>[];
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      if (token.length < 4) continue;
      final index = token[0];
      final worktree = token[1];
      final path = token.substring(3);
      String? renamedFrom;
      if (index == 'R' || index == 'C') {
        if (i + 1 < tokens.length) renamedFrom = tokens[++i];
      }
      out.add(
        GitStatusEntry(
          indexStatus: index,
          worktreeStatus: worktree,
          path: path,
          renamedFrom: renamedFrom,
        ),
      );
    }
    return out;
  }
}
