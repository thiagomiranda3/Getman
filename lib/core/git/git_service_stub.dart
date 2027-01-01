// Web build's GitService: git is unavailable, so every op is a no-op or
// reports false/empty/clean. Selected by git_service.dart's conditional
// export when dart:io is absent; mirrors git_service_io.dart's method
// signatures exactly (incl. the unused environmentOverrides test seam) so
// both platforms satisfy the same abstract interface.
import 'package:getman/core/git/git_service.dart';

// Signature parity with the io variant: [environmentOverrides] is the io
// implementation's test seam; the stub has no processes to apply it to.
GitService createGitService({Map<String, String>? environmentOverrides}) =>
    _StubGitService();

/// Web build: git is unavailable; every op is a no-op / reports unavailable.
class _StubGitService implements GitService {
  @override
  Future<bool> isAvailable() async => false;
  @override
  Future<bool> isRepo(String root) async => false;
  @override
  Future<void> init(String root) async {}
  @override
  Future<String?> currentBranch(String root) async => null;
  @override
  Future<List<GitStatusEntry>> status(String root) async => const [];
  @override
  Future<String?> headContent(String root, String path) async => null;
  @override
  Future<String?> workingContent(String root, String path) async => null;
  @override
  Future<void> stage(String root, List<String> paths) async {}
  @override
  Future<void> unstage(String root, List<String> paths) async {}
  @override
  Future<void> commit(
    String root,
    String message, {
    String? authorName,
    String? authorEmail,
  }) async {}
  @override
  Future<List<String>> branches(String root) async => const [];
  @override
  Future<void> createBranch(String root, String name) async {}
  @override
  Future<void> switchBranch(String root, String name) async {}
  @override
  Future<bool> hasRemote(String root) async => false;
  @override
  Future<List<String>> remoteNames(String root) async => const [];
  @override
  Future<void> addRemote(String root, String name, String url) async {}
  @override
  Future<AheadBehind> aheadBehind(String root) async => AheadBehind.none;
  @override
  Future<bool> hasUpstream(String root) async => false;
  @override
  Future<PullOutcome> pull(
    String root, {
    String? authorName,
    String? authorEmail,
  }) async => PullOutcome.clean;
  @override
  Future<void> push(String root, {required bool setUpstream}) async {}
  @override
  Future<List<StashEntry>> stashList(String root) async => const [];
  @override
  Future<void> stashPush(String root, String message) async {}
  @override
  Future<void> stashPop(
    String root,
    int index, {
    required String expectedOid,
  }) async {}
  @override
  Future<void> stashDrop(
    String root,
    int index, {
    required String expectedOid,
  }) async {}
  @override
  Future<bool> isRebaseInProgress(String root) async => false;
  @override
  Future<List<String>> conflictedPaths(String root) async => const [];
  @override
  Future<String?> showStage(String root, String path, int stage) async => null;
  @override
  Future<void> writeWorkingFile(
    String root,
    String path,
    String content,
  ) async {}
  @override
  Future<void> add(String root, String path) async {}
  @override
  Future<void> removeFile(String root, String path) async {}
  @override
  Future<void> rebaseContinue(
    String root, {
    String? authorName,
    String? authorEmail,
  }) async {}
  @override
  Future<void> rebaseAbort(String root) async {}
  @override
  Future<void> resetHard(String root) async {}
  @override
  Future<void> fetch(String root) async {}
  @override
  Future<void> fetchInBackground(String root) async {}
}
